// Professional recurring payment flow: Creates Razorpay Subscription UPFRONT.
// When user clicks "Proceed to Pay", this creates a subscription with Razorpay's
// hosted page URL. User opens the link, subscribes (with mandate collection),
// completes payment, and the card/UPI is automatically saved for future renewals.
//
// Flow: Click Pay → Open Razorpay page → Subscribe → Pay + Save mandate → Done
// Razorpay handles all future renewals automatically.
//
// Required secrets (set via `supabase secrets set`):
//   RAZORPAY_KEY_ID       – e.g. "rzp_live_xxx" (or rzp_test_xxx for sandbox)
//   RAZORPAY_KEY_SECRET   – matching secret
//
// Request body:
//   {
//     "amount": 1499.00,         // base amount in INR (without GST)
//     "gst_amount": 269.82,      // GST in INR
//     "total_amount": 1768.82,   // total in INR (amount Razorpay will charge)
//     "currency": "INR",
//     "billing_cycle": "monthly" | "yearly",
//     "subscription_id": "<uuid of subscription row>",
//     "description": "Avdok Pro – Yearly",
//     "receipt": "inv-2024-001",   // optional
//     "email": "owner@example.com",
//     "contact": "+919999999999",
//     "auto_renew": true,           // optional, default false
//     "create_payment_link": true   // optional, default true
//   }

import { createClient } from "@supabase/supabase-js";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function basicAuth(keyId: string, keySecret: string): string {
  return "Basic " + btoa(`${keyId}:${keySecret}`);
}

async function findExistingPlan(
  razorpayKeyId: string,
  razorpayKeySecret: string,
  planId: string,
): Promise<string | null> {
  const url = `https://api.razorpay.com/v1/plans?count=100`;
  const res = await fetch(url, {
    headers: {
      "Authorization": basicAuth(razorpayKeyId, razorpayKeySecret),
    },
  });
  if (!res.ok) return null;
  const json = await res.json().catch(() => ({}));
  const items = (json?.items ?? []) as Array<Record<string, unknown>>;
  for (const p of items) {
    const notes = (p.notes ?? {}) as Record<string, string>;
    if (notes.plan_id === planId) {
      return (p.id as string) ?? null;
    }
  }
  return null;
}

async function createPlan(
  razorpayKeyId: string,
  razorpayKeySecret: string,
  period: string,
  amountPaise: number,
  currency: string,
  description: string,
  planId: string,
  firmId: string,
): Promise<string | null> {
  const res = await fetch("https://api.razorpay.com/v1/plans", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "Authorization": basicAuth(razorpayKeyId, razorpayKeySecret),
    },
    body: JSON.stringify({
      period,
      interval: 1,
      item: {
        name: description,
        amount: amountPaise,
        currency,
      },
      notes: {
        firm_id: firmId,
        plan_id: planId,
      },
    }),
  });
  const json = await res.json().catch(() => ({}));
  if (!res.ok) {
    console.error("plan create failed", json);
    return null;
  }
  return (json?.id as string) ?? null;
}

// ─── Server-side price check ────────────────────────────────────────────────
// The app works the price out and sends total_amount; it must never be
// trusted on its own (a direct call could ask for ₹0 or apply a coupon to a
// plan it isn't for). This repeats the app's calculation in
// selected_sub_summery.dart from the database:
//   base     = plan's yearly or monthly price (ex-GST)
//   coupon   = active coupon_codes row valid for this plan (and, when
//              one_time_per_firm, not already paid with by this firm):
//              'net' -> min(net, base), else base * percentage / 100
//   credit   = upgrade mid-period (firm paid ahead on a different plan):
//              current plan price for this cycle / (365 or 30) * whole days
//              left, capped at the discounted price
//   total    = (base - coupon - credit) * 1.18   (18% GST)
// Days are counted on the IST calendar, as the app does on Indian devices.
const GST_RATE = 0.18;
const PRICE_TOLERANCE = 1; // rupees, for rounding differences only

type Priced = {
  base: number;
  discount: number;
  credit: number;
  amount: number; // ex-GST, after coupon and credit
  gst: number;
  total: number;
};

// deno-lint-ignore no-explicit-any
type DbRow = Record<string, any>;

function round2(n: number): number {
  return Math.round(n * 100) / 100;
}

async function priceOrder(
  // deno-lint-ignore no-explicit-any
  supabase: any,
  firmId: string,
  body: Body,
  authUid: string | null = null,
): Promise<Priced | { error: string }> {
  if (!body.subscription_id) return { error: "subscription_id required" };
  const yearly = body.billing_cycle === "yearly";
  if (!yearly && body.billing_cycle !== "monthly") {
    return { error: "billing_cycle must be monthly or yearly" };
  }

  const { data: planData } = await supabase
    .from("subscriptions")
    .select("id, monthly_price_without_gst, yearly_price_without_gst")
    .eq("id", body.subscription_id)
    .maybeSingle();
  const plan = planData as DbRow | null;
  if (!plan) return { error: "unknown plan" };
  const monthly = Number(plan.monthly_price_without_gst ?? 0);
  const yearlyPrice = Number(plan.yearly_price_without_gst ?? 0);
  // Same fallback as the app: yearly only when the plan has a yearly price.
  const base = yearly && yearlyPrice > 0 ? yearlyPrice : monthly;
  if (!(base > 0)) return { error: "plan has no price for this billing cycle" };

  let discount = 0;
  if (body.coupon_id != null) {
    // Coupon ids are sequential numbers, so the id alone proves nothing: the
    // typed code must come with it. Wrong tries count toward the same hourly
    // limit as check_coupon (20261207180000_coupon_and_account_guards.sql).
    const code = String(body.coupon_code ?? "").trim().toUpperCase();
    if (authUid) {
      const { data: failures } = await supabase.rpc("coupon_failures_last_hour", {
        p_user: authUid,
        p_firm: firmId,
      });
      if (Number(failures ?? 0) >= 10) {
        return { error: "Too many wrong coupon codes. Please try again in an hour." };
      }
    }
    const { data: couponData } = await supabase
      .from("coupon_codes")
      .select("id, coupon_id, active, percentage_or_net, percentage, net, for_subs, one_time_per_firm")
      .eq("id", body.coupon_id)
      .maybeSingle();
    const coupon = couponData as DbRow | null;
    const forSubs = (coupon?.for_subs as string[] | null) ?? [];
    if (
      !coupon || coupon.active !== true || !code ||
      String(coupon.coupon_id ?? "").trim().toUpperCase() !== code ||
      (forSubs.length > 0 && !forSubs.includes(plan.id as string))
    ) {
      if (authUid) {
        await supabase.from("coupon_attempts").insert({
          user_id: authUid,
          firm_id: firmId,
          code: code.slice(0, 64) || `#${body.coupon_id}`,
          ok: false,
        });
      }
      return { error: "coupon is not valid for this plan" };
    }
    if (coupon.one_time_per_firm === true) {
      // One use per firm: a captured payment with it means it was used.
      const { count } = await supabase
        .from("payment_history")
        .select("id", { count: "exact", head: true })
        .eq("firm_id", firmId)
        .eq("applied_coupon", coupon.id)
        .eq("status", "captured");
      if ((count ?? 0) > 0) {
        return { error: "Your firm has already used this coupon." };
      }
    }
    discount = coupon.percentage_or_net === "net"
      ? Math.min(Math.max(Number(coupon.net ?? 0), 0), base)
      : base * Math.min(Math.max(Number(coupon.percentage ?? 0), 0), 100) / 100;
  }
  const discounted = base - discount;

  let credit = 0;
  const { data: firmData } = await supabase
    .from("firms")
    .select("subscription_id, paid_upto_date")
    .eq("id", firmId)
    .maybeSingle();
  const firm = firmData as DbRow | null;
  if (
    firm?.paid_upto_date && firm.subscription_id &&
    firm.subscription_id !== plan.id
  ) {
    // IST wall clock as a UTC-flagged instant, against the paid date's
    // midnight: the app's paidUpto.difference(now).inDays on an IST device.
    const nowIst = Date.now() + 5.5 * 3600 * 1000;
    const paidMidnight = Date.parse(String(firm.paid_upto_date).slice(0, 10) + "T00:00:00Z");
    if (paidMidnight > nowIst) {
      const { data: currentData } = await supabase
        .from("subscriptions")
        .select("monthly_price_without_gst, yearly_price_without_gst")
        .eq("id", firm.subscription_id)
        .maybeSingle();
      const current = currentData as DbRow | null;
      if (current) {
        const currentPrice = Number(
          yearly ? current.yearly_price_without_gst : current.monthly_price_without_gst,
        ) || 0;
        const totalDays = yearly ? 365 : 30;
        const daysLeft = Math.min(
          Math.max(Math.floor((paidMidnight - nowIst) / 86400000), 0),
          totalDays,
        );
        credit = Math.min(Math.max(currentPrice / totalDays * daysLeft, 0), discounted);
      }
    }
  }

  const amount = discounted - credit;
  const gst = amount * GST_RATE;
  return {
    base: round2(base),
    discount: round2(discount),
    credit: round2(credit),
    amount: round2(amount),
    gst: round2(gst),
    total: round2(amount + gst),
  };
}

interface Body {
  amount?: number;
  gst_amount?: number;
  total_amount?: number;
  currency?: string;
  billing_cycle?: string;
  subscription_id?: string;
  description?: string;
  receipt?: string;
  email?: string;
  contact?: string;
  auto_renew?: boolean;
  create_payment_link?: boolean;
  coupon_id?: number;       // bigint FK to coupon_codes(id)
  coupon_code?: string;     // the code the user typed; must match coupon_id
  original_amount?: number; // base price before coupon discount
  /// ISO date string (YYYY-MM-DD). When present the billing window starts
  /// from this date + 1 day (the day after the current paid_upto_date),
  /// enabling proper renewal without overlap.
  renew_from?: string;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const razorpayKeyId = Deno.env.get("RAZORPAY_KEY_ID");
    const razorpayKeySecret = Deno.env.get("RAZORPAY_KEY_SECRET");
    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");

    if (!razorpayKeyId || !razorpayKeySecret) {
      return Response.json(
        { error: "RAZORPAY_KEY_ID / RAZORPAY_KEY_SECRET not configured" },
        { status: 500, headers: corsHeaders },
      );
    }
    if (!supabaseUrl || !serviceKey) {
      return Response.json(
        { error: "server misconfigured" },
        { status: 500, headers: corsHeaders },
      );
    }

    // Verify JWT + fetch caller's user row.
    const authHeader = req.headers.get("authorization") ?? "";
    const token = authHeader.replace(/^Bearer\s+/i, "");
    if (!token) {
      return Response.json({ error: "missing bearer" }, {
        status: 401,
        headers: corsHeaders,
      });
    }

    const authClient = createClient(supabaseUrl, serviceKey);
    const { data: userData, error: userErr } = await authClient.auth.getUser(
      token,
    );
    if (userErr || !userData?.user) {
      return Response.json({ error: "invalid token" }, {
        status: 401,
        headers: corsHeaders,
      });
    }
    const authUid = userData.user.id;

    const body = (await req.json().catch(() => ({}))) as Body;
    const clientTotal = Number(body.total_amount ?? 0);
    if (!Number.isFinite(clientTotal) || clientTotal < 0) {
      return Response.json({ error: "invalid total_amount" }, {
        status: 400,
        headers: corsHeaders,
      });
    }

    const supabase = createClient(supabaseUrl, serviceKey);

    // Resolve the caller's firm + identity. We pull email + name from
    // the users table (not the auth.users table directly) because that's
    // the canonical user-profile row maintained by the Flutter client.
    // Razorpay will email the receipt to userRow.email server-side, so
    // the client cannot spoof the recipient.
    const { data: userRow, error: userRowErr } = await supabase
      .from("users")
      .select("id, firm_id, email, name")
      .eq("user_id", authUid)
      .maybeSingle();
    if (userRowErr || !userRow) {
      return Response.json({ error: "user not linked to a firm" }, {
        status: 400,
        headers: corsHeaders,
      });
    }
    const firmId = userRow.firm_id as string;
    if (!firmId) {
      return Response.json({ error: "user not linked to a firm" }, {
        status: 400,
        headers: corsHeaders,
      });
    }

    // Charge the server's price, never the app's. A mismatch beyond rounding
    // means a stale screen (plan price or coupon changed) or a tampered call.
    const priced = await priceOrder(supabase, firmId, body, authUid);
    if ("error" in priced) {
      return Response.json({ error: priced.error }, {
        status: 400,
        headers: corsHeaders,
      });
    }
    if (Math.abs(priced.total - clientTotal) > PRICE_TOLERANCE) {
      console.warn(
        `[razorpay-create-order] price mismatch firm=${firmId} client=${clientTotal} server=${priced.total}`,
      );
      return Response.json({
        error: "The price has changed. Please close checkout and try again.",
        expected_total: priced.total,
      }, { status: 409, headers: corsHeaders });
    }
    const totalAmount = priced.total;
    // Recorded on payment_history / Razorpay notes from the server's figures.
    body.amount = priced.amount;
    body.gst_amount = priced.gst;
    body.original_amount = body.coupon_id != null ? priced.base : undefined;
    // ₹0 only when a 100% coupon (or credit) covers it: skip Razorpay.
    const isFreePlan = totalAmount === 0;
    const paidBy = userRow.id as string;
    const customerEmail = (userRow.email as string | null) ??
      (userData.user.email ?? null);
    const customerName = (userRow.name as string | null) ??
      (userData.user.email ?? "Avdok Customer");

    // Razorpay expects amount in smallest currency unit (paise for INR).
    const amountPaise = Math.round(totalAmount * 100);
    const currency = body.currency ?? "INR";
    const shouldCreatePaymentLink = body.create_payment_link !== false;

    // Compute billing window for both paths.
    const billingCycle = body.billing_cycle ?? null;
    const today = new Date();
    // If renew_from is provided (renewal of same plan), start billing the day
    // after the current paid_upto_date so there's no overlap/gap.
    let billingStartDate: Date;
    if (body.renew_from) {
      billingStartDate = new Date(body.renew_from);
      billingStartDate.setDate(billingStartDate.getDate() + 1);
    } else {
      billingStartDate = today;
    }
    const billingStart = billingStartDate.toISOString().slice(0, 10);
    let billingEnd: string | null = null;
    if (billingCycle === "monthly") {
      const end = new Date(billingStartDate);
      end.setMonth(end.getMonth() + 1);
      billingEnd = end.toISOString().slice(0, 10);
    } else if (billingCycle === "yearly") {
      const end = new Date(billingStartDate);
      end.setFullYear(end.getFullYear() + 1);
      billingEnd = end.toISOString().slice(0, 10);
    }

    // ─── Free-plan short-circuit ─────────────────────────────────────────
    // No Razorpay call at all. Insert the payment_history row directly as
    // "captured" (there's no money to capture) and activate the firm.
    if (isFreePlan) {
      const { data: freePhRow, error: freePhErr } = await supabase
        .from("payment_history")
        .insert({
          firm_id: firmId,
          paid_by: paidBy,
          subscription_id: body.subscription_id ?? null,
          razorpay_order_id: null,
          razorpay_payment_id: null,
          amount: 0,
          currency,
          status: "captured",
          billing_cycle: billingCycle,
          billing_start: billingStart,
          billing_end: billingEnd,
          description: body.description ?? null,
          receipt: body.receipt ?? null,
          tax: body.gst_amount ?? null,
          email: body.email ?? null,
          contact: body.contact ?? null,
          applied_coupon: body.coupon_id ?? null,
          original_amount: body.original_amount ?? null,
        })
        .select("id")
        .single();

      if (freePhErr || !freePhRow) {
        return Response.json({
          error: "failed to record free payment_history",
          detail: freePhErr?.message,
        }, { status: 500, headers: corsHeaders });
      }

      // Activate the firm directly.
      await supabase.from("firms").update({
        subscription_id: body.subscription_id ?? null,
        paid_upto_date: billingEnd ?? null,
      }).eq("id", firmId);

      // Refresh allocated_storage from the subscription row, matching the
      // behaviour of razorpay-verify-payment.
      if (body.subscription_id) {
        const { data: sub } = await supabase
          .from("subscriptions")
          .select("storage_size")
          .eq("id", body.subscription_id)
          .maybeSingle();
        if (sub?.storage_size != null) {
          await supabase.from("firms").update({
            allocated_storage: Number(sub.storage_size),
          }).eq("id", firmId);
        }
      }

      return Response.json({
        razorpay_key_id: razorpayKeyId,
        order_id: null,
        order: null,
        payment_history_id: freePhRow.id,
        razorpay_subscription_id: null,
        amount_paise: 0,
        currency,
        billing_start: billingStart,
        billing_end: billingEnd,
        payment_link_id: null,
        payment_link_short_url: null,
        payment_link_error: null,
        free_plan: true,
      }, { headers: corsHeaders });
    }

    // ─── Paid-plan path ──────────────────────────────────────────────────
    // auto_renew=true  →  Create a Razorpay Subscription upfront (Plan +
    //   Subscription via /v1/subscriptions). The checkout page detects the
    //   sub_ prefix on order_id and passes it as subscription_id to
    //   Checkout.js, which collects the mandate + first charge together.
    //
    // auto_renew=false  →  Regular Order + Payment Link (one-shot payment,
    //   no mandate collection needed).

    // ─── Auto-renew (Subscription) path ───────────────────────────────────
    // Creates Razorpay Subscription upfront. The subscription's short_url
    // opens Razorpay's hosted page where user can subscribe (with mandate
    // collection) and pay. Card/UPI is saved automatically for renewals.
    if (body.auto_renew) {
      // Fetch the subscription row's name for plan naming.
      const { data: subRow } = await supabase
        .from("subscriptions")
        .select("subscription_name")
        .eq("id", body.subscription_id ?? "")
        .maybeSingle();
      const subscriptionName = subRow?.subscription_name
        ? (subRow.subscription_name as string).toLowerCase().replace(/\s+/g, "_")
        : (body.subscription_id ?? "plan").replace(/-/g, "").slice(0, 12);

      const planPeriod = billingCycle === "yearly" ? "yearly" : "monthly";
      const planId = `${subscriptionName}_${planPeriod}`;

      // Find or create the Razorpay Plan.
      let razorpayPlanId = await findExistingPlan(
        razorpayKeyId,
        razorpayKeySecret,
        planId,
      );
      if (!razorpayPlanId) {
        razorpayPlanId = await createPlan(
          razorpayKeyId,
          razorpayKeySecret,
          planPeriod,
          amountPaise,
          currency,
          body.description ?? `Avdok ${subscriptionName} ${planPeriod}`,
          planId,
          firmId,
        );
      }
      if (!razorpayPlanId) {
        return Response.json({
          error: "plan creation failed",
        }, { status: 502, headers: corsHeaders });
      }

      // Create the Razorpay Subscription.
      const subRes = await fetch(
        "https://api.razorpay.com/v1/subscriptions",
        {
          method: "POST",
          headers: {
            "Content-Type": "application/json",
            "Authorization": basicAuth(razorpayKeyId, razorpayKeySecret),
          },
          body: JSON.stringify({
            plan_id: razorpayPlanId,
            total_count: 12,
            quantity: 1,
            customer_notify: 0,
            notes: {
              firm_id: firmId,
              paid_by: paidBy,
              subscription_id: body.subscription_id ?? "",
              billing_cycle: body.billing_cycle ?? "",
            },
          }),
        },
      );
      const subJson = await subRes.json();
      if (!subRes.ok || !subJson?.id) {
        return Response.json({
          error: "razorpay subscription failed",
          detail: subJson,
        }, { status: 502, headers: corsHeaders });
      }
      const razorpaySubscriptionId = subJson.id as string;

      // Use Razorpay's own hosted subscription page (short_url) — avoids
      // the Supabase edge function content-type issue entirely.
      const checkoutUrl = (subJson.short_url as string | null) ?? null;

      // Insert payment_history row.
      const { data: phRow, error: phErr } = await supabase
        .from("payment_history")
        .insert({
          firm_id: firmId,
          paid_by: paidBy,
          subscription_id: body.subscription_id ?? null,
          razorpay_order_id: razorpaySubscriptionId,
          amount: totalAmount,
          currency,
          status: "created",
          billing_cycle: billingCycle,
          billing_start: billingStart,
          billing_end: billingEnd,
          description: body.description ?? null,
          receipt: body.receipt ?? null,
          tax: body.gst_amount ?? null,
          email: body.email ?? null,
          contact: body.contact ?? null,
          applied_coupon: body.coupon_id ?? null,
          original_amount: body.original_amount ?? null,
          payment_link: checkoutUrl,
        })
        .select("id")
        .single();

      if (phErr || !phRow) {
        return Response.json({
          error: "failed to record payment_history",
          detail: phErr?.message,
        }, { status: 500, headers: corsHeaders });
      }

      // Update firm with subscription info.
      await supabase.from("firms").update({
        razorpay_subscription_id: razorpaySubscriptionId,
        subscription_id: body.subscription_id ?? null,
        paid_upto_date: billingEnd ?? null,
      }).eq("id", firmId);

      // Refresh allocated_storage.
      if (body.subscription_id) {
        const { data: sub } = await supabase
          .from("subscriptions")
          .select("storage_size")
          .eq("id", body.subscription_id)
          .maybeSingle();
        if (sub?.storage_size != null) {
          await supabase.from("firms").update({
            allocated_storage: Number(sub.storage_size),
          }).eq("id", firmId);
        }
      }

      return Response.json({
        razorpay_key_id: razorpayKeyId,
        order_id: razorpaySubscriptionId,
        order: subJson,
        payment_history_id: phRow.id,
        razorpay_subscription_id: razorpaySubscriptionId,
        amount_paise: amountPaise,
        currency,
        billing_start: billingStart,
        billing_end: billingEnd,
        payment_link_id: null,
        payment_link_short_url: checkoutUrl,
        payment_link_error: null,
      }, { headers: corsHeaders });
    }

    // ─── One-time (no auto-renew) path ──────────────────────────────────
    {
      // Create order on Razorpay.
      const orderRes = await fetch("https://api.razorpay.com/v1/orders", {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "Authorization":
            "Basic " + btoa(`${razorpayKeyId}:${razorpayKeySecret}`),
        },
        body: JSON.stringify({
          amount: amountPaise,
          currency,
          receipt: body.receipt ?? `avdok-${firmId.slice(0, 8)}-${Date.now()}`,
          notes: {
            firm_id: firmId,
            paid_by: paidBy,
            subscription_id: body.subscription_id ?? "",
            billing_cycle: body.billing_cycle ?? "",
            base_amount: String(body.amount ?? 0),
            gst_amount: String(body.gst_amount ?? 0),
            auto_renew: body.auto_renew ? "true" : "false",
          },
        }),
      });
      const orderJson = await orderRes.json();
      if (!orderRes.ok || !orderJson?.id) {
        return Response.json({
          error: "razorpay order failed",
          detail: orderJson,
        }, { status: 502, headers: corsHeaders });
      }

      // Insert payment_history row with status = 'created'.
      const { data: phRow, error: phErr } = await supabase
        .from("payment_history")
        .insert({
          firm_id: firmId,
          paid_by: paidBy,
          subscription_id: body.subscription_id ?? null,
          razorpay_order_id: orderJson.id,
          amount: totalAmount,
          currency,
          status: "created",
          billing_cycle: billingCycle,
          billing_start: billingStart,
          billing_end: billingEnd,
          description: body.description ?? null,
          receipt: body.receipt ?? orderJson.receipt ?? null,
          tax: body.gst_amount ?? null,
          email: body.email ?? null,
          contact: body.contact ?? null,
          applied_coupon: body.coupon_id ?? null,
          original_amount: body.original_amount ?? null,
          gst_number: body.gst_number ?? null,
          billed_to: body.billed_to ?? null,
        })
        .select("id")
        .single();

      if (phErr || !phRow) {
        return Response.json({
          error: "failed to record payment_history",
          detail: phErr?.message,
        }, { status: 500, headers: corsHeaders });
      }

      // Build the checkout URL. Two paths:
      //
      // 1. auto_renew=true  →  Use our Supabase-hosted checkout page
      //    (razorpay-checkout-page) which embeds Razorpay Checkout.js with
      //    `recurring: true`. This is the ONLY reliable way to collect an
      //    e-mandate (card vault + UPI autopay) during checkout. The hosted
      //    Payment Link API silently ignores `options.recurring` on many
      //    merchant accounts, resulting in no mandate UI.
      //
      // 2. auto_renew=false  →  Create a standard Razorpay Payment Link.
      //    The hosted page works fine for one-shot payments and supports
      //    all payment methods (netbanking, wallet, etc.).
      let paymentLink: {
        id: string;
        short_url: string;
      } | null = null;
      let paymentLinkError: string | null = null;
      const isAutoRenew = body.auto_renew === true;

      if (isAutoRenew) {
        // Build URL to our checkout page with auto_renew=1 so Checkout.js
        // opens with recurring:true and shows the mandate collection UI.
        const checkoutBase =
          `${supabaseUrl}/functions/v1/razorpay-checkout-page`;
        const checkoutParams = new URLSearchParams({
          key_id: razorpayKeyId,
          order_id: orderJson.id,
          amount: String(amountPaise),
          currency,
          auto_renew: "1",
          description: body.description ?? "Avdok Subscription",
          firm_name: customerName,
          email: customerEmail ?? "",
        });
        paymentLink = {
          id: `checkout_${orderJson.id}`,
          short_url: `${checkoutBase}?${checkoutParams.toString()}`,
        };
        // Persist the payment_link for the auto-renew checkout page
        const { error: linkErr } = await supabase
          .from("payment_history")
          .update({ payment_link: paymentLink.short_url })
          .eq("id", phRow.id);
        if (linkErr) {
          console.error(
            "failed to persist payment_link for auto_renew checkout",
            linkErr.message,
          );
        }
      } else if (shouldCreatePaymentLink) {
        // Standard Payment Link for one-shot (non-recurring) payments.
        try {
          const linkRes = await fetch(
            "https://api.razorpay.com/v1/payment_links",
            {
              method: "POST",
              headers: {
                "Content-Type": "application/json",
                "Authorization":
                  "Basic " + btoa(`${razorpayKeyId}:${razorpayKeySecret}`),
              },
              body: JSON.stringify({
                amount: amountPaise,
                currency,
                description: body.description ?? "Avdok Subscription",
                customer: {
                  name: customerName,
                  email: customerEmail ?? undefined,
                  contact: body.contact ?? undefined,
                },
                notify: { sms: true, email: true },
                reminder_enable: false,
                expire_by: Math.floor((Date.now() + 16 * 60 * 1000) / 1000),
                reference_id: phRow?.id ?? "",
                notes: {
                  firm_id: firmId,
                  paid_by: paidBy,
                  subscription_id: body.subscription_id ?? "",
                  billing_cycle: body.billing_cycle ?? "",
                  base_amount: String(body.amount ?? 0),
                  gst_amount: String(body.gst_amount ?? 0),
                  auto_renew: "false",
                  payment_history_id: phRow?.id ?? "",
                  razorpay_order_id: orderJson.id,
                },
              }),
            },
          );
          const linkJson = await linkRes.json().catch(() => ({}));
          if (linkRes.ok && linkJson?.id && linkJson?.short_url) {
            paymentLink = {
              id: linkJson.id as string,
              short_url: linkJson.short_url as string,
            };
            // Persist the plink_ id so razorpay-cancel-payment can cancel
            // the hosted link server-side. Without this the cancel function
            // only sees razorpay_order_id (order_...) and cannot expire the
            // link, leaving it payable after the user cancels.
            const { error: linkIdErr } = await supabase
              .from("payment_history")
              .update({ 
                razorpay_payment_link_id: linkJson.id as string,
                payment_link: linkJson.short_url as string,
              })
              .eq("id", phRow.id);
            if (linkIdErr) {
              console.error(
                "failed to persist razorpay_payment_link_id",
                linkIdErr.message,
              );
            }
          } else {
            console.error("razorpay payment_link failed", JSON.stringify(linkJson));
            return Response.json({
              error: "payment link creation failed",
              detail: linkJson,
            }, { status: 502, headers: corsHeaders });
          }
        } catch (e) {
          paymentLinkError = String(e);
          console.error("razorpay payment_link threw", e);
        }
      }

      return Response.json({
        razorpay_key_id: razorpayKeyId,
        order_id: orderJson.id,
        order: orderJson,
        payment_history_id: phRow.id,
        razorpay_subscription_id: null,
        amount_paise: amountPaise,
        currency,
        billing_start: billingStart,
        billing_end: billingEnd,
        payment_link_id: paymentLink?.id ?? null,
        payment_link_short_url: paymentLink?.short_url ?? null,
        payment_link_error: paymentLinkError,
      }, { headers: corsHeaders });
    }
  } catch (e) {
    return Response.json({ error: String(e) }, {
      status: 500,
      headers: corsHeaders,
    });
  }
});
