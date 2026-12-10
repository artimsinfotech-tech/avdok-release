// Activate auto-renew for a firm by creating (or reusing) a Razorpay
// Subscription tied to a Plan for the firm's current billing cycle.
//
// Called by razorpay-webhook on payment.captured when the original order's
// `notes.auto_renew` was "true". NOT called directly by the client — the
// webhook is the only legitimate caller.
//
// Behaviour:
//   - Auth: relies on the Razorpay-webhook service role to insert callers.
//     The webhook invokes this function with the service role key, not the
//     end-user JWT, so we accept requests that carry either:
//       * Authorization: Bearer <user-jwt>  (manual / admin trigger)
//       * X-Internal-Secret matching RAZORPAY_WEBHOOK_SECRET            (webhook)
//     This avoids needing to mint a user JWT from server-side code.
//   - Cancels any existing razorpay_subscription_id on the firm first so a
//     plan upgrade doesn't leave the old subscription auto-charging.
//   - Reuses an existing Razorpay Plan if one already exists for this
//     (subscription_id, billing_cycle) pair (matched via notes.plan_id).
//   - Idempotent: re-running with the same inputs is a no-op once a
//     subscription has been created.
//
// Required secrets:
//   RAZORPAY_KEY_ID
//   RAZORPAY_KEY_SECRET
//   RAZORPAY_WEBHOOK_SECRET  – used as the internal shared secret
//
// Request body:
//   {
//     "payment_history_id": "<uuid>"   // optional, for audit logging only
//   }

import { createClient } from "@supabase/supabase-js";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type, x-internal-secret",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

interface Body {
  payment_history_id?: string;
}

function basicAuth(keyId: string, keySecret: string): string {
  return "Basic " + btoa(`${keyId}:${keySecret}`);
}

/**
 * Find an existing Razorpay Plan that we previously created for this
 * (subscription_id, billing_cycle) pair. We don't rely on the deterministic
 * id (Razorpay rejects duplicates on plan.id), so we list plans and filter
 * by notes.plan_id. Returns the plan id, or null if none exists.
 */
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

async function createSubscription(
  razorpayKeyId: string,
  razorpayKeySecret: string,
  planId: string,
  firmId: string,
  paymentToken: string | null,
  mandateId: string | null,
): Promise<string | null> {
  // Start with the bare subscription body. If we have a saved payment
  // instrument from the first checkout (collected via
  // options.recurring=true on the Payment Link), forward it so Razorpay
  // can auto-debit renewals. For UPI we pass mandate_id; for cards we
  // pass payment_token. When neither is available we fall back to the
  // legacy call (Razorpay will attempt to collect the mandate again at
  // the subscription's first charge, which may fail).
  const body: Record<string, unknown> = {
    plan_id: planId,
    total_count: 12,
    quantity: 1,
    customer_notify: 0,
    notes: { firm_id: firmId },
  };
  if (mandateId) body.mandate_id = mandateId;
  if (paymentToken) body.payment_token = paymentToken;
  // source is required when reusing a payment_token so Razorpay knows
  // which instrument to auto-debit.
  if (paymentToken && !mandateId) body.source = "token";

  const res = await fetch("https://api.razorpay.com/v1/subscriptions", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "Authorization": basicAuth(razorpayKeyId, razorpayKeySecret),
    },
    body: JSON.stringify(body),
  });
  const json = await res.json().catch(() => ({}));
  if (!res.ok) {
    console.error("subscription create failed", json);
    return null;
  }
  return (json?.id as string) ?? null;
}

async function cancelRazorpaySubscription(
  razorpayKeyId: string,
  razorpayKeySecret: string,
  subscriptionId: string,
): Promise<void> {
  try {
    await fetch(
      `https://api.razorpay.com/v1/subscriptions/${subscriptionId}/cancel`,
      {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "Authorization": basicAuth(razorpayKeyId, razorpayKeySecret),
        },
      },
    );
  } catch (e) {
    // Best-effort — the subscription may already be in a terminal state.
    console.error("subscription cancel error (ignored)", e);
  }
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const razorpayKeyId = Deno.env.get("RAZORPAY_KEY_ID");
    const razorpayKeySecret = Deno.env.get("RAZORPAY_KEY_SECRET");
    const internalSecret = Deno.env.get("RAZORPAY_WEBHOOK_SECRET");
    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");

    if (!razorpayKeyId || !razorpayKeySecret) {
      return Response.json(
        { error: "RAZORPAY_KEY_ID / RAZORPAY_KEY_SECRET not configured" },
        { status: 500, headers: corsHeaders },
      );
    }
    if (!supabaseUrl || !serviceKey) {
      return Response.json({ error: "server misconfigured" }, {
        status: 500,
        headers: corsHeaders,
      });
    }

    // Authorise: either the internal secret (webhook calling us) or a user
    // JWT (admin / manual trigger).
    const internalHeader = req.headers.get("x-internal-secret") ?? "";
    const authHeader = req.headers.get("authorization") ?? "";
    const isInternal = internalHeader !== "" &&
      internalSecret !== undefined &&
      internalHeader === internalSecret;
    if (!isInternal && !authHeader) {
      return Response.json({ error: "unauthorized" }, {
        status: 401,
        headers: corsHeaders,
      });
    }

    const body = (await req.json().catch(() => ({}))) as Body;
    const paymentHistoryId = body.payment_history_id;

    const supabase = createClient(supabaseUrl, serviceKey);

    // Resolve the firm that just paid. We accept the payment_history row's
    // firm as the source of truth.
    let firmId: string | null = null;
    let subscriptionId: string | null = null;
    let billingCycle: string | null = null;
    let totalAmount: number | null = null;
    let currency: string | null = null;
    let description: string | null = null;
    let subscriptionName: string | null = null;
    // Saved payment instrument from the first checkout — used to enable
    // auto-debit on the newly-created Razorpay Subscription.
    let paymentToken: string | null = null;
    let mandateId: string | null = null;

    if (paymentHistoryId) {
      const { data: ph } = await supabase
        .from("payment_history")
        .select(
          "firm_id, subscription_id, billing_cycle, amount, currency, description, payment_token, mandate_id",
        )
        .eq("id", paymentHistoryId)
        .maybeSingle();
      if (ph) {
        firmId = (ph.firm_id as string) ?? null;
        subscriptionId = (ph.subscription_id as string) ?? null;
        // Normalize to lowercase so comparisons are consistent regardless
        // of how the Flutter client cased the string (e.g. "Monthly" vs "monthly").
        billingCycle = ((ph.billing_cycle as string) ?? "").toLowerCase() || null;
        totalAmount = ph.amount != null ? Number(ph.amount) : null;
        currency = (ph.currency as string) ?? "INR";
        description = (ph.description as string) ?? null;
        paymentToken = (ph.payment_token as string) ?? null;
        mandateId = (ph.mandate_id as string) ?? null;
      }
    }

    if (!firmId || !subscriptionId || !billingCycle || !totalAmount) {
      return Response.json({
        error: "could not resolve firm/subscription/cycle from payment_history",
        detail: { firmId, subscriptionId, billingCycle, totalAmount },
      }, { status: 400, headers: corsHeaders });
    }

    // Fetch the subscription's human-readable name for plan naming.
    const { data: subRow } = await supabase
      .from("subscriptions")
      .select("subscription_name")
      .eq("id", subscriptionId)
      .maybeSingle();
    subscriptionName = subRow?.subscription_name
      ? (subRow.subscription_name as string).toLowerCase().replace(/\s+/g, "_")
      : subscriptionId.replace(/-/g, "").slice(0, 12);

    // Idempotency: if the firm already has a razorpay_subscription_id that
    // matches the same plan-period, skip re-creating.
    const { data: firm } = await supabase
      .from("firms")
      .select("razorpay_subscription_id, sub_monthly_or_yearly")
      .eq("id", firmId)
      .maybeSingle();
    if (firm?.razorpay_subscription_id &&
        firm.sub_monthly_or_yearly === billingCycle) {
      return Response.json({
        ok: true,
        status: "already_active",
        razorpay_subscription_id: firm.razorpay_subscription_id,
      }, { headers: corsHeaders });
    }

    // Cancel any previous subscription on a different plan/cycle first.
    if (firm?.razorpay_subscription_id &&
        firm.sub_monthly_or_yearly !== billingCycle) {
      await cancelRazorpaySubscription(
        razorpayKeyId,
        razorpayKeySecret,
        firm.razorpay_subscription_id,
      );
    }

    // Find or create the Plan.
    // planPeriod must be "monthly" or "yearly" (Razorpay values).
    const planPeriod = billingCycle === "yearly" ? "yearly" : "monthly";
    // Human-readable plan identifier: e.g. "starter_monthly", "pro_yearly".
    const planId = `${subscriptionName}_${planPeriod}`;
    const amountPaise = Math.round(totalAmount * 100);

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
        description ?? `Avdok ${subscriptionName} ${planPeriod}`,
        planId,
        firmId,
      );
    }
    if (!razorpayPlanId) {
      return Response.json({
        error: "plan creation failed",
      }, { status: 502, headers: corsHeaders });
    }

    // Create the Subscription.
    const razorpaySubscriptionId = await createSubscription(
      razorpayKeyId,
      razorpayKeySecret,
      razorpayPlanId,
      firmId,
      paymentToken,
      mandateId,
    );
    if (!razorpaySubscriptionId) {
      return Response.json({
        error: "subscription creation failed",
      }, { status: 502, headers: corsHeaders });
    }

    // Persist on the firm. We compute next_billing_at as today + 1 period
    // since the first charge on a freshly-created Razorpay subscription
    // happens at the end of the first cycle, not immediately.
    const today = new Date();
    let nextBilling = new Date(today);
    if (billingCycle === "yearly") {
      nextBilling.setFullYear(nextBilling.getFullYear() + 1);
    } else {
      nextBilling.setMonth(nextBilling.getMonth() + 1);
    }

    await supabase.from("firms").update({
      razorpay_subscription_id: razorpaySubscriptionId,
      auto_pay_enabled: true,
      sub_monthly_or_yearly: billingCycle,
      next_billing_at: nextBilling.toISOString(),
    }).eq("id", firmId);

    return Response.json({
      ok: true,
      status: "activated",
      razorpay_subscription_id: razorpaySubscriptionId,
      razorpay_plan_id: razorpayPlanId,
      next_billing_at: nextBilling.toISOString(),
    }, { headers: corsHeaders });
  } catch (e) {
    return Response.json({ error: String(e) }, {
      status: 500,
      headers: corsHeaders,
    });
  }
});
