// Mark a payment_history row as cancelled AND expire/cancel the corresponding
// Razorpay entity so the hosted payment window is immediately invalidated.
//
// A payment attempt can have TWO Razorpay entities attached, in two columns:
//   payment_history.razorpay_order_id        → order_... or sub_...
//   payment_history.razorpay_payment_link_id → plink_...
//
// Both are cancelled independently:
//   sub_*   → POST /v1/subscriptions/{id}/cancel     (cancel_at_cycle_end: 0)
//   plink_* → POST /v1/payment_links/{id}/cancel     (kills the hosted page)
//   order_* → no cancel API exists; left to expire on Razorpay's TTL
//
// The hosted payment LINK is what the user actually has open in the browser,
// so cancelling it is what makes the payment window stop being payable.
// For rows created before razorpay_payment_link_id existed, the link id is
// recovered via GET /v1/payment_links?reference_id=<payment_history.id>.
//
// Required secrets:
//   RAZORPAY_KEY_ID      – e.g. "rzp_live_xxx"
//   RAZORPAY_KEY_SECRET  – matching secret
//
// Request body:
//   {
//     "payment_history_id": "<uuid>",
//     "reason": "abandoned" | "user_cancelled"   // optional, default "abandoned"
//   }
//
// Behaviour:
//   - Auth required (caller's JWT).
//   - The payment_history row's firm must belong to the caller's user.
//   - Only transitions "created" → "cancelled". Already-terminal rows are
//     left untouched (idempotent).
//   - Razorpay cancellation is best-effort: if the API call fails (e.g. the
//     entity is already cancelled/expired on Razorpay's side) the error is
//     logged but does NOT block the local DB update.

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

/** True when Razorpay's error means the entity is already in a terminal state. */
function isAlreadyTerminal(desc: string): boolean {
  const d = desc.toLowerCase();
  return d.includes("already") ||
    d.includes("expired") ||
    d.includes("paid") ||
    d.includes("cancelled") ||
    d.includes("completed");
}

/**
 * Cancel a Razorpay Subscription (sub_...) immediately.
 */
async function cancelSubscription(
  subscriptionId: string,
  auth: string,
): Promise<string> {
  try {
    const res = await fetch(
      `https://api.razorpay.com/v1/subscriptions/${subscriptionId}/cancel`,
      {
        method: "POST",
        headers: { "Content-Type": "application/json", "Authorization": auth },
        // cancel_at_cycle_end=0 → cancel now, not at the end of the period
        body: JSON.stringify({ cancel_at_cycle_end: 0 }),
      },
    );
    const json = await res.json().catch(() => ({}));
    if (res.ok) {
      console.log(`Razorpay subscription ${subscriptionId} cancelled`);
      return "cancelled";
    }
    const desc = (json?.error?.description as string) ?? JSON.stringify(json);
    if (isAlreadyTerminal(desc)) {
      console.log(`subscription ${subscriptionId} already terminal: ${desc}`);
      return "already_terminal";
    }
    console.error(`subscription cancel failed [${res.status}]: ${desc}`);
    return `error: ${desc}`;
  } catch (e) {
    console.error("subscription cancel threw", e);
    return `error: ${String(e)}`;
  }
}

/**
 * Look up a Payment Link id by the reference_id we set at creation time
 * (reference_id === payment_history.id). Needed for rows created before
 * razorpay_payment_link_id was persisted.
 */
async function findPaymentLinkIdByReference(
  referenceId: string,
  auth: string,
): Promise<string | null> {
  try {
    const res = await fetch(
      `https://api.razorpay.com/v1/payment_links?reference_id=${
        encodeURIComponent(referenceId)
      }`,
      { headers: { "Authorization": auth } },
    );
    if (!res.ok) {
      console.error(`payment_links lookup failed [${res.status}]`);
      return null;
    }
    const json = await res.json().catch(() => ({}));
    // Razorpay returns either { payment_links: [...] } or { items: [...] }
    const items = (json?.payment_links ?? json?.items ?? []) as Array<
      Record<string, unknown>
    >;
    for (const link of items) {
      const status = String(link.status ?? "");
      if (status === "created" || status === "partially_paid") {
        return (link.id as string) ?? null;
      }
    }
    // Fall back to the first result even if its status is unexpected.
    return (items[0]?.id as string) ?? null;
  } catch (e) {
    console.error("payment_links lookup threw", e);
    return null;
  }
}

/**
 * Cancel a Razorpay Payment Link (plink_...) immediately.
 * NOTE: PATCH with expire_by does NOT work for immediate cancellation —
 * Razorpay rejects past/current timestamps. The /cancel endpoint is required.
 */
async function cancelPaymentLink(
  paymentLinkId: string,
  auth: string,
): Promise<string> {
  try {
    const res = await fetch(
      `https://api.razorpay.com/v1/payment_links/${paymentLinkId}/cancel`,
      {
        method: "POST",
        headers: { "Content-Type": "application/json", "Authorization": auth },
      },
    );
    const json = await res.json().catch(() => ({}));
    if (res.ok) {
      console.log(`Razorpay payment link ${paymentLinkId} cancelled`);
      return "cancelled";
    }
    const desc = (json?.error?.description as string) ?? JSON.stringify(json);
    if (isAlreadyTerminal(desc)) {
      console.log(`payment link ${paymentLinkId} already terminal: ${desc}`);
      return "already_terminal";
    }
    console.error(`payment link cancel failed [${res.status}]: ${desc}`);
    return `error: ${desc}`;
  } catch (e) {
    console.error("payment link cancel threw", e);
    return `error: ${String(e)}`;
  }
}

/**
 * Cancel every Razorpay entity attached to this payment attempt.
 *
 * A single payment_history row can reference two different things:
 *   - razorpay_order_id: either an order_... or a sub_... (subscription)
 *   - razorpay_payment_link_id: a plink_... hosted link
 *
 * The hosted link is what the user actually has open in their browser, so
 * cancelling it is what makes the payment window die. Plain order_... ids
 * have no cancel API and are left to expire on their own.
 */
async function cancelRazorpayEntities(
  opts: {
    razorpayOrderId: string | null;
    paymentLinkId: string | null;
    paymentHistoryId: string;
    keyId: string;
    keySecret: string;
  },
): Promise<Record<string, string>> {
  const auth = basicAuth(opts.keyId, opts.keySecret);
  const result: Record<string, string> = {};

  // 1. Subscription, when razorpay_order_id holds a sub_ id.
  if (opts.razorpayOrderId?.startsWith("sub_")) {
    result.subscription = await cancelSubscription(opts.razorpayOrderId, auth);
  }

  // 2. Payment link. Prefer the stored plink_ id; fall back to looking it up
  //    by reference_id for rows written before the column existed.
  let linkId = opts.paymentLinkId;
  if (!linkId) {
    linkId = await findPaymentLinkIdByReference(opts.paymentHistoryId, auth);
    if (linkId) {
      console.log(`resolved payment link ${linkId} via reference_id`);
    }
  }
  if (linkId) {
    result.payment_link = await cancelPaymentLink(linkId, auth);
  } else {
    result.payment_link = "not_found";
  }

  // 3. Plain orders have no cancel API — nothing to do.
  if (opts.razorpayOrderId?.startsWith("order_")) {
    result.order = "no_cancel_api";
  }

  return result;
}

interface Body {
  payment_history_id?: string;
  reason?: string;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    const razorpayKeyId = Deno.env.get("RAZORPAY_KEY_ID");
    const razorpayKeySecret = Deno.env.get("RAZORPAY_KEY_SECRET");

    if (!supabaseUrl || !serviceKey) {
      return Response.json({ error: "server misconfigured" }, {
        status: 500,
        headers: corsHeaders,
      });
    }
    if (!razorpayKeyId || !razorpayKeySecret) {
      return Response.json(
        { error: "RAZORPAY_KEY_ID / RAZORPAY_KEY_SECRET not configured" },
        { status: 500, headers: corsHeaders },
      );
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
    const authUid = userData.user.id;

    const body = (await req.json().catch(() => ({}))) as Body;
    const paymentHistoryId = body.payment_history_id;
    if (!paymentHistoryId) {
      return Response.json({ error: "payment_history_id required" }, {
        status: 400,
        headers: corsHeaders,
      });
    }

    // Resolve the caller's firm and verify ownership.
    const { data: userRow, error: userRowErr } = await supabase
      .from("users")
      .select("id, firm_id")
      .eq("user_id", authUid)
      .maybeSingle();
    if (userRowErr || !userRow) {
      return Response.json({ error: "user not linked to a firm" }, {
        status: 400,
        headers: corsHeaders,
      });
    }

    // Fetch the payment_history row — we need razorpay_order_id and the
    // payment link id to cancel on Razorpay's side.
    const { data: ph, error: phErr } = await supabase
      .from("payment_history")
      .select(
        "id, firm_id, status, razorpay_order_id, razorpay_payment_link_id",
      )
      .eq("id", paymentHistoryId)
      .maybeSingle();
    if (phErr || !ph) {
      return Response.json({ error: "payment_history not found" }, {
        status: 404,
        headers: corsHeaders,
      });
    }
    if (ph.firm_id !== userRow.firm_id) {
      return Response.json({ error: "forbidden" }, {
        status: 403,
        headers: corsHeaders,
      });
    }

    // Idempotency: only transition created → cancelled.
    if (ph.status !== "created") {
      return Response.json({
        ok: true,
        status: ph.status,
        already_terminal: true,
      }, { headers: corsHeaders });
    }

    // ── Cancel on Razorpay (best-effort) ─────────────────────────────────
    const razorpayResult = await cancelRazorpayEntities({
      razorpayOrderId: ph.razorpay_order_id as string | null,
      paymentLinkId: ph.razorpay_payment_link_id as string | null,
      paymentHistoryId: paymentHistoryId,
      keyId: razorpayKeyId,
      keySecret: razorpayKeySecret,
    });
    console.log(
      `razorpay cancel result for ${paymentHistoryId}: ${
        JSON.stringify(razorpayResult)
      }`,
    );

    // ── Update payment_history row ────────────────────────────────────────
    const reason = body.reason ?? "abandoned";
    const errorDescription = reason === "user_cancelled"
      ? "Payment was cancelled by the user. No charges were made."
      : "Payment was not completed within the timeout window.";

    const { error: updateErr } = await supabase
      .from("payment_history")
      .update({
        status: "cancelled",
        error_code: reason,
        error_description: errorDescription,
      })
      .eq("id", paymentHistoryId);

    if (updateErr) {
      return Response.json({
        error: "failed to update payment_history",
        detail: updateErr.message,
      }, { status: 500, headers: corsHeaders });
    }

    return Response.json({
      ok: true,
      status: "cancelled",
      razorpay: razorpayResult,
    }, { headers: corsHeaders });
  } catch (e) {
    return Response.json({ error: String(e) }, {
      status: 500,
      headers: corsHeaders,
    });
  }
});
