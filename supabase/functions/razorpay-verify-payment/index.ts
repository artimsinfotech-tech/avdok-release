// Verify a Razorpay payment signature, mark the payment_history row as
// captured, and refresh the firm's subscription state.
//
// Required secrets:
//   RAZORPAY_KEY_SECRET  – used to compute HMAC-SHA256
//
// Request body:
//   {
//     "payment_history_id": "<uuid>",
//     "razorpay_order_id": "order_xxx",
//     "razorpay_payment_id": "pay_xxx",
//     "razorpay_signature": "hex..."
//   }

import { createClient } from "@supabase/supabase-js";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

interface Body {
  payment_history_id?: string;
  razorpay_order_id?: string;
  razorpay_payment_id?: string;
  razorpay_signature?: string;
  status?: string;
  method?: string;
  error_code?: string;
  error_description?: string;
}

async function hmacSha256Hex(
  key: string,
  message: string,
): Promise<string> {
  const enc = new TextEncoder();
  const cryptoKey = await crypto.subtle.importKey(
    "raw",
    enc.encode(key),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const sig = await crypto.subtle.sign("HMAC", cryptoKey, enc.encode(message));
  return Array.from(new Uint8Array(sig))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const razorpayKeySecret = Deno.env.get("RAZORPAY_KEY_SECRET");
    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!razorpayKeySecret || !supabaseUrl || !serviceKey) {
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

    const body = (await req.json().catch(() => ({}))) as Body;
    const {
      payment_history_id: phId,
      razorpay_order_id: orderId,
      razorpay_payment_id: paymentId,
      razorpay_signature: signature,
      status: clientStatus,
      method,
      error_code: errorCode,
      error_description: errorDescription,
    } = body;

    if (!phId) {
      return Response.json({ error: "payment_history_id required" }, {
        status: 400,
        headers: corsHeaders,
      });
    }

    // Fetch the existing payment_history row.
    const { data: ph, error: phErr } = await supabase
      .from("payment_history")
      .select("*")
      .eq("id", phId)
      .maybeSingle();

    if (phErr || !ph) {
      return Response.json({ error: "payment_history not found" }, {
        status: 404,
        headers: corsHeaders,
      });
    }

    // Failure path: client reported failure without a signature.
    if (clientStatus === "failed" || (!signature && !paymentId)) {
      const update: Record<string, unknown> = {
        status: "failed",
        error_code: errorCode ?? null,
        error_description: errorDescription ?? "Payment was not completed",
      };
      if (paymentId) update.razorpay_payment_id = paymentId;
      if (orderId) update.razorpay_order_id = orderId;
      if (method) update.method = method;

      await supabase.from("payment_history").update(update).eq("id", phId);
      return Response.json({ ok: true, status: "failed" }, {
        headers: corsHeaders,
      });
    }

    if (!orderId || !paymentId || !signature) {
      return Response.json({ error: "missing razorpay fields" }, {
        status: 400,
        headers: corsHeaders,
      });
    }

    // Verify signature: hmac_sha256(secret, "{order_id}|{payment_id}")
    const expected = await hmacSha256Hex(
      razorpayKeySecret,
      `${orderId}|${paymentId}`,
    );
    const valid = expected === signature;

    const update: Record<string, unknown> = {
      razorpay_order_id: orderId,
      razorpay_payment_id: paymentId,
      razorpay_signature: signature,
      method: method ?? null,
      status: valid ? "captured" : "failed",
      error_code: valid ? null : "signature_mismatch",
      error_description: valid
        ? null
        : "Razorpay signature verification failed",
    };

    await supabase.from("payment_history").update(update).eq("id", phId);

    if (!valid) {
      return Response.json({ ok: false, status: "failed", reason: "signature_mismatch" }, {
        status: 400,
        headers: corsHeaders,
      });
    }

    // ─── Update the firm's subscription state on successful payment ─────────
    const firmId = ph.firm_id;
    if (firmId) {
      const amount = Number(ph.amount ?? 0);
      const billingCycle = ph.billing_cycle ?? "monthly";
      const today = new Date();
      const billingStart = new Date(
        ph.billing_start ? new Date(ph.billing_start as string) : today,
      );
      let billingEnd = new Date(billingStart);
      if (billingCycle === "yearly") {
        billingEnd.setFullYear(billingEnd.getFullYear() + 1);
      } else {
        billingEnd.setMonth(billingEnd.getMonth() + 1);
      }

      const firmUpdate: Record<string, unknown> = {
        status: "active",
        subscription_id: ph.subscription_id,
        sub_monthly_or_yearly: billingCycle,
        current_end_at: billingEnd.toISOString(),
        next_billing_at: billingEnd.toISOString(),
        cancel_at_period_end: false,
      };
      // Only enable auto_pay if the payment was for a recurring flow.
      // The create-order edge function already set auto_pay_enabled=true when
      // auto_renew was requested; keep that value, don't override it to false.
      await supabase.from("firms").update(firmUpdate).eq("id", firmId);

      // Refresh used_storage allocation based on subscription's storage_size.
      if (ph.subscription_id) {
        const { data: sub } = await supabase
          .from("subscriptions")
          .select("storage_size")
          .eq("id", ph.subscription_id)
          .maybeSingle();
        if (sub?.storage_size != null) {
          await supabase.from("firms").update({
            allocated_storage: Number(sub.storage_size),
          }).eq("id", firmId);
        }
      }

      // Log a fees estimate (Razorpay standard 2% + GST) on the row.
      const fees = amount * 0.02;
      const feesGst = fees * 0.18;
      await supabase.from("payment_history").update({
        fees: fees + feesGst,
      }).eq("id", phId);
    }

    return Response.json({
      ok: true,
      status: "captured",
      payment_history_id: phId,
    }, { headers: corsHeaders });
  } catch (e) {
    return Response.json({ error: String(e) }, {
      status: 500,
      headers: corsHeaders,
    });
  }
});
