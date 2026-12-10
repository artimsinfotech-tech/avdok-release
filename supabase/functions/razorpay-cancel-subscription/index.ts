// Cancel a Razorpay Subscription immediately.
//
// This function is intentionally narrow: it calls Razorpay's cancel API
// and returns the result. It does NOT write to the firms table — the
// razorpay-webhook edge function handles firm-row updates when Razorpay
// fires the subscription.cancelled event. This keeps a single source of
// truth for firm subscription state and avoids the cancel function and
// webhook racing each other.
//
// Required secrets:
//   RAZORPAY_KEY_ID
//   RAZORPAY_KEY_SECRET
//
// Request body:
//   {
//     "subscription_id": "<razorpay_sub_id>"  // required
//   }

import { createClient } from "@supabase/supabase-js";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

interface Body {
  subscription_id?: string;
}

function basicAuth(keyId: string, keySecret: string): string {
  return "Basic " + btoa(`${keyId}:${keySecret}`);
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

    // --- Auth: verify the caller's JWT ---------------------------------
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

    const body = (await req.json().catch(() => ({}))) as Body;
    const subscriptionId = body.subscription_id;

    if (!subscriptionId) {
      return Response.json({ error: "subscription_id is required" }, {
        status: 400,
        headers: corsHeaders,
      });
    }

    // --- Pre-flight GET to decide whether a cancel call is needed ------
    const subUrl =
      `https://api.razorpay.com/v1/subscriptions/${subscriptionId}`;
    const subRes = await fetch(subUrl, {
      headers: { Authorization: basicAuth(razorpayKeyId, razorpayKeySecret) },
    });
    if (!subRes.ok) {
      const errBody = await subRes.json().catch(() => ({}));
      console.error(
        "cancel: failed to fetch subscription from Razorpay",
        subRes.status,
        JSON.stringify(errBody),
      );
      return Response.json({
        error: "failed to fetch subscription from Razorpay",
        detail: errBody,
        http_status: subRes.status,
      }, { status: 502, headers: corsHeaders });
    }

    const subJson = await subRes.json().catch(() => ({}));
    const razorpayStatus = subJson?.status as string | undefined;
    console.log(
      `cancel: subscription ${subscriptionId} razorpay status = ${razorpayStatus}`,
    );

    // Terminal / non-cancellable states — return early without touching
    // the firm row. The webhook is the authoritative source for firm
    // state, so these statuses will already be reflected there.
    if (razorpayStatus === "cancelled") {
      return Response.json({
        ok: true,
        status: "already_cancelled",
        razorpay_subscription_id: subscriptionId,
      }, { headers: corsHeaders });
    }
    if (razorpayStatus === "completed") {
      return Response.json({
        ok: true,
        status: "completed",
        message: "Subscription has already completed all billing cycles",
      }, { headers: corsHeaders });
    }
    if (razorpayStatus === "created") {
      return Response.json({
        ok: true,
        status: "created",
        message: "Subscription was never activated",
      }, { headers: corsHeaders });
    }
    if (razorpayStatus === "paused") {
      return Response.json({
        error: "Cannot cancel a paused subscription",
        razorpay_status: razorpayStatus,
      }, { status: 400, headers: corsHeaders });
    }
    if (
      razorpayStatus !== "active" && razorpayStatus !== "halted" &&
      razorpayStatus !== "authenticated"
    ) {
      return Response.json({
        error: `Cannot cancel subscription in '${razorpayStatus}' state`,
        razorpay_status: razorpayStatus,
      }, { status: 400, headers: corsHeaders });
    }

    // --- Cancel on Razorpay (always immediate) -------------------------
    const cancelUrl = `${subUrl}/cancel`;
    console.log(
      `cancel: calling Razorpay cancel (cancel_at_cycle_end=0)`,
    );
    const cancelRes = await fetch(cancelUrl, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: basicAuth(razorpayKeyId, razorpayKeySecret),
      },
      body: JSON.stringify({
        cancel_at_cycle_end: 0,
      }),
    });
    const cancelJson = await cancelRes.json().catch(() => ({}));
    console.log(
      "cancel: razorpay response =",
      cancelRes.status,
      JSON.stringify(cancelJson),
    );

    if (!cancelRes.ok) {
      return Response.json({
        error: "razorpay cancel failed",
        detail: cancelJson,
      }, { status: 502, headers: corsHeaders });
    }

    const cancelledStatus = cancelJson?.status as string | undefined;
    if (cancelledStatus !== "cancelled") {
      return Response.json({
        error:
          "Razorpay accepted the request but subscription status is '" +
          cancelledStatus + "'",
        razorpay_status: cancelledStatus,
        detail: cancelJson,
      }, { status: 502, headers: corsHeaders });
    }

    // Success — NO firm row update here. The subscription.cancelled
    // webhook (razorpay-webhook edge function) is the single writer
    // for firm subscription state.
    return Response.json({
      ok: true,
      status: "cancelled",
      razorpay_subscription_id: subscriptionId,
      razorpay_status: cancelledStatus,
    }, { headers: corsHeaders });
  } catch (e) {
    return Response.json({ error: String(e) }, {
      status: 500,
      headers: corsHeaders,
    });
  }
});
