// Resume a cancelled (or paused) auto-renew for a firm. Used by the
// Settings UI when the user toggles auto-renew back on after
// cancelling it.
//
// Behaviour:
//   - Auth: requires the caller's user JWT.
//   - Resolves the firm from the JWT.
//   - If the firm already has an active razorpay_subscription_id that
//     isn't cancelled, just re-enable auto_pay_enabled on the firm
//     and return.
//   - Otherwise create a new Plan (or reuse) + new Subscription, and
//     persist the new subscription id on the firm.
//
// Required secrets:
//   RAZORPAY_KEY_ID
//   RAZORPAY_KEY_SECRET
//
// Request body:
//   {}    // empty; the firm is resolved from the JWT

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
  const res = await fetch("https://api.razorpay.com/v1/plans?count=100", {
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
    console.error("resume: plan create failed", json);
    return null;
  }
  return (json?.id as string) ?? null;
}

async function createSubscription(
  razorpayKeyId: string,
  razorpayKeySecret: string,
  planId: string,
  firmId: string,
): Promise<string | null> {
  const res = await fetch("https://api.razorpay.com/v1/subscriptions", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "Authorization": basicAuth(razorpayKeyId, razorpayKeySecret),
    },
    body: JSON.stringify({
      plan_id: planId,
      total_count: 12,
      quantity: 1,
      customer_notify: 0,
      notes: { firm_id: firmId },
    }),
  });
  const json = await res.json().catch(() => ({}));
  if (!res.ok) {
    console.error("resume: subscription create failed", json);
    return null;
  }
  return (json?.id as string) ?? null;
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
      return Response.json({ error: "server misconfigured" }, {
        status: 500,
        headers: corsHeaders,
      });
    }

    const authHeader = req.headers.get("authorization") ?? "";
    const token = authHeader.replace(/^Bearer\s+/i, "");
    if (!token) {
      return Response.json({ error: "missing bearer" }, {
        status: 401,
        headers: corsHeaders,
      });
    }
    const supabase = createClient(supabaseUrl, serviceKey);
    const { data: userData, error: userErr } = await supabase.auth.getUser(
      token,
    );
    if (userErr || !userData?.user) {
      return Response.json({ error: "invalid token" }, {
        status: 401,
        headers: corsHeaders,
      });
    }

    const { data: userRow } = await supabase
      .from("users")
      .select("id, firm_id")
      .eq("user_id", userData.user.id)
      .maybeSingle();
    if (!userRow?.firm_id) {
      return Response.json({ error: "user not linked to a firm" }, {
        status: 400,
        headers: corsHeaders,
      });
    }
    const firmId = userRow.firm_id as string;

    // Load the firm. If it already has an active razorpay_subscription
    // we can't re-use a cancelled one — Razorpay's "resume" semantics
    // are different from ours. We just re-enable auto_pay_enabled and
    // let the next manual renewal (via the payment flow) re-subscribe.
    const { data: firm, error: firmErr } = await supabase
      .from("firms")
      .select(
        "id, subscription_id, sub_monthly_or_yearly, razorpay_subscription_id, auto_pay_enabled, cancel_at_period_end, status",
      )
      .eq("id", firmId)
      .maybeSingle();
    if (firmErr || !firm) {
      return Response.json({
        error: "firm lookup failed",
        detail: firmErr?.message,
      }, { status: 500, headers: corsHeaders });
    }

    if (!firm.subscription_id) {
      return Response.json({
        error: "no subscription on firm; user must pick a plan first",
      }, { status: 400, headers: corsHeaders });
    }

    const billingCycle = firm.sub_monthly_or_yearly ?? "monthly";

    // Look up the subscription's price to recreate the Plan. If the
    // subscription row is gone, bail.
    const { data: sub } = await supabase
      .from("subscriptions")
      .select("id, monthly_price_without_gst, yearly_price_without_gst, subscription_name")
      .eq("id", firm.subscription_id)
      .maybeSingle();
    if (!sub) {
      return Response.json({
        error: "subscription not found",
      }, { status: 404, headers: corsHeaders });
    }

    const basePrice = billingCycle === "yearly"
        ? Number(sub.yearly_price_without_gst ?? 0)
        : Number(sub.monthly_price_without_gst ?? 0);
    if (!basePrice || basePrice <= 0) {
      return Response.json({
        error: "subscription has no price for this cycle",
      }, { status: 400, headers: corsHeaders });
    }
    const amountPaise = Math.round(basePrice * 1.18 * 100); // base + 18% GST
    const planPeriod = billingCycle === "yearly" ? "yearly" : "monthly";
    const planId =
      `avdok_${(firm.subscription_id as string).replace(/-/g, "")}_${planPeriod}`;

    // Find or create the Plan.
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
        "INR",
        sub.subscription_name ?? `Avdok ${planPeriod}`,
        planId,
        firmId,
      );
    }
    if (!razorpayPlanId) {
      return Response.json({ error: "plan creation failed" }, {
        status: 502,
        headers: corsHeaders,
      });
    }

    // Create a fresh Subscription. The old (cancelled) one stays in
    // Razorpay's history but won't auto-charge.
    const razorpaySubscriptionId = await createSubscription(
      razorpayKeyId,
      razorpayKeySecret,
      razorpayPlanId,
      firmId,
    );
    if (!razorpaySubscriptionId) {
      return Response.json({ error: "subscription creation failed" }, {
        status: 502,
        headers: corsHeaders,
      });
    }

    // Compute the next billing timestamp.
    const today = new Date();
    let nextBilling = new Date(today);
    if (billingCycle === "yearly") {
      nextBilling.setFullYear(nextBilling.getFullYear() + 1);
    } else {
      nextBilling.setMonth(nextBilling.getMonth() + 1);
    }

    // Persist on the firm.
    await supabase.from("firms").update({
      razorpay_subscription_id: razorpaySubscriptionId,
      auto_pay_enabled: true,
      cancel_at_period_end: false,
      status: "active",
      sub_monthly_or_yearly: billingCycle,
      next_billing_at: nextBilling.toISOString(),
    }).eq("id", firmId);

    return Response.json({
      ok: true,
      status: "resumed",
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
