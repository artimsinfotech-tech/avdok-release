// Razorpay webhook handler. Razorpay sends events like:
//   - payment.captured
//   - payment.failed
//   - subscription.activated / charged / halted / cancelled / completed
//
// Required secrets:
//   RAZORPAY_WEBHOOK_SECRET  – shared secret you configure in the Razorpay
//                              dashboard for this webhook URL
//
// This function is NOT JWT-protected — Razorpay calls it directly.
// Signature is verified via HMAC-SHA256 of the raw body with the
// RAZORPAY_WEBHOOK_SECRET; the X-Razorpay-Signature header must match.

import { createClient } from "@supabase/supabase-js";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type, x-razorpay-signature",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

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

function basicAuth(keyId: string, keySecret: string): string {
  return "Basic " + btoa(`${keyId}:${keySecret}`);
}

// Fire-and-forget: never delays or fails the webhook response to Razorpay.
function notifyPurchaseSuccess(
  supabaseUrl: string,
  serviceKey: string,
  paymentHistoryId: string,
) {
  const task = fetch(`${supabaseUrl}/functions/v1/send-subscription-email`, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      Authorization: `Bearer ${serviceKey}`,
    },
    body: JSON.stringify({
      type: "purchase_success",
      payment_history_id: paymentHistoryId,
    }),
  })
    .then(async (res) => {
      console.log(
        "[razorpay-webhook] purchase mail: " + res.status + " " +
          (await res.text()),
      );
    })
    .catch((e) => {
      console.error("[razorpay-webhook] purchase mail failed", e);
    });
  // deno-lint-ignore no-explicit-any
  const rt = (globalThis as any).EdgeRuntime;
  if (rt?.waitUntil) rt.waitUntil(task);
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const webhookSecret = Deno.env.get("RAZORPAY_WEBHOOK_SECRET");
    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!webhookSecret || !supabaseUrl || !serviceKey) {
      return Response.json({ error: "server misconfigured" }, {
        status: 500,
        headers: corsHeaders,
      });
    }

    const rawBody = await req.text();
    const signature = req.headers.get("x-razorpay-signature") ?? "";
    const expected = await hmacSha256Hex(webhookSecret, rawBody);
    if (!signature || expected !== signature) {
      return Response.json({ error: "invalid signature" }, {
        status: 401,
        headers: corsHeaders,
      });
    }

    const event = JSON.parse(rawBody);
    const eventType: string = event?.event ?? "";
    const payload = event?.payload ?? {};

    // Diagnostic: log the entire event for debugging. Visible in
    // supabase functions logs (Dashboard → Edge Functions → Logs).
    console.log(
      "[razorpay-webhook] event: " + eventType,
    );
    console.log(
      "[razorpay-webhook] raw event keys: " +
        JSON.stringify(Object.keys(event ?? {})),
    );
    console.log(
      "[razorpay-webhook] payload keys: " +
        JSON.stringify(Object.keys(payload ?? {})),
    );
    if (payload?.payment?.entity) {
      const pe = payload.payment.entity;
      console.log(
        "[razorpay-webhook] payment.entity: " + JSON.stringify({
          id: pe.id,
          order_id: pe.order_id,
          amount: pe.amount,
          currency: pe.currency,
          status: pe.status,
          reference_id: pe.reference_id,
          notes: pe.notes,
          method: pe.method,
        }),
      );
    } else {
      console.log(
        "[razorpay-webhook] no payment.entity in payload",
      );
    }

    const supabase = createClient(supabaseUrl, serviceKey);

    // Extract the entities from the webhook payload.
    const payment = payload?.payment?.entity;
    const subscription = payload?.subscription?.entity;
    const paymentLink = payload?.payment_link?.entity;

    // Extract the firm_id from the payment, subscription, or payment link notes.
    // Merge payment+paymentLink notes the same way as the payment block below
    // (payment.notes can be {} even for Payment Link flows).
    const topNotes = {
      ...(paymentLink?.notes ?? {}),
      ...(payment?.notes ?? {}),
    } as Record<string, string>;
    const firmId: string | null = topNotes?.firm_id ??
      subscription?.notes?.firm_id ?? null;

    // ─── payment.* and payment_link.* events ─────────────────────────────
    if ((eventType === "payment.captured" || eventType === "payment_link.paid") && payment) {
      const orderId = payment.order_id;
      // Lookup priority:
      //   1. payment_history_id from notes — explicitly passed in payment link notes
      //   2. payment.reference_id or paymentLink.reference_id — Razorpay copies this from the
      //      Payment Link onto the resulting payment. We set it to the
      //      payment_history row's uuid at link-creation time, so this
      //      is the most reliable correlation for Payment Link checkouts.
      //   3. payment.notes.razorpay_order_id or paymentLink.notes.razorpay_order_id — our legacy path;
      //      some Razorpay configurations copy the link's notes onto the
      //      payment, so this still works for orders-based checkouts.
      //   4. payment.order_id — direct match against our order's id
      //      (used for native Orders-API checkouts, not Payment Links).
      // Merge payment link notes (base) with payment notes (override).
      // payment.notes is often an empty {} from Razorpay even for Payment
      // Link checkouts, so we cannot use ?? which treats {} as truthy.
      // Spreading both ensures values set on the Payment Link (firm_id,
      // auto_renew, billing_cycle, etc.) are always available.
      const notes = {
        ...(paymentLink?.notes ?? {}),
        ...(payment.notes ?? {}),
      } as Record<string, string>;
      const paymentHistoryId = notes?.payment_history_id || null;
      const referenceId = (payment.reference_id as string | undefined) ?? 
        (paymentLink?.reference_id as string | undefined) ?? null;
      const linkedOrderId = notes?.razorpay_order_id || null;
      const lookupId = paymentHistoryId ?? referenceId ?? linkedOrderId ?? orderId;

      // Diagnostic logging — visible in supabase functions logs.
      console.log(
        `[razorpay-webhook] ${eventType}: ` + JSON.stringify({
          payment_id: payment.id,
          order_id: payment.order_id,
          reference_id: referenceId,
          notes_razorpay_order_id: linkedOrderId,
          lookup_id: lookupId,
          firm_id_from_notes: notes?.firm_id,
          auto_renew: notes?.auto_renew,
        }),
      );

      // Resolve the payment_history row id (needed to pass to
      // razorpay-activate-subscription). We do a select-then-update because
      // we need the row's uuid and the update alone doesn't return it.
      let phId: string | null = null;
      let phRow: Record<string, unknown> | null = null;
      if (lookupId) {
        // Build the right where-clause for this lookup strategy.
        const isUuid =
          /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
            .test(lookupId);
        const lookupColumn = isUuid ? "id" : "razorpay_order_id";

        const { data, error: selectErr } = await supabase
          .from("payment_history")
          .select("id, status, firm_id, subscription_id, billing_cycle, billing_start, billing_end, amount, razorpay_order_id")
          .eq(lookupColumn, lookupId)
          .maybeSingle();
        if (selectErr) {
          console.error(
            "[razorpay-webhook] select error: " + selectErr.message,
          );
        }
        phRow = data;
        phId = (phRow?.id as string) ?? null;
        console.log(
          "[razorpay-webhook] select result: " + JSON.stringify({
            found: phRow != null,
            row_status: phRow?.status,
            lookupColumn,
            lookupId,
          }),
        );

        const { error: updateErr, count: updateCount } = await supabase
          .from("payment_history")
          .update({
            razorpay_order_id: payment.order_id ?? null,
            razorpay_payment_id: payment.id,
            razorpay_signature: payment.signature ?? null,
            method: payment.method ?? null,
            status: "captured",
            fees: payment.fee ? payment.fee / 100 : null,
            tax: payment.tax ? payment.tax / 100 : null,
            // Persist the saved payment instrument (card token / UPI
            // mandate) so razorpay-activate-subscription can pass it to
            // /v1/subscriptions and enable auto-debit renewals.
            payment_token: (payment.token_id as string | undefined) ??
              (payment.card_id as string | undefined) ?? null,
            mandate_id: (payment.upi?.validation_id as string | undefined) ??
              (payment.mandate_id as string | undefined) ?? null,
            card_fingerprint:
              (payment.card?.fingerprint as string | undefined) ?? null,
            vpa: (payment.vpa as string | undefined) ??
              (payment.upi?.vpa as string | undefined) ?? null,
          })
          .eq(lookupColumn, lookupId)
          .select("id", { count: "exact" });
        if (updateErr) {
          console.error(
            "[razorpay-webhook] update error: " + updateErr.message,
          );
        } else {
          console.log(
            "[razorpay-webhook] update result: " + JSON.stringify({
              rowsAffected: updateCount,
            }),
          );
        }
      } else {
        console.error(
          `[razorpay-webhook] ${eventType} but lookupId is null — `
            + "row cannot be updated. payment_id=" + payment.id,
        );
      }
      const resolvedFirmId = firmId ?? (phRow?.firm_id as string | null);
      if (resolvedFirmId && phRow) {
        await markFirmActive(supabase, resolvedFirmId, phRow);
      }

      // Purchase-successful mail to the firm admin. Deduplicated inside
      // send-subscription-email, so payment.captured + payment_link.paid
      // (and Razorpay retries) only ever send one mail.
      if (phId) {
        notifyPurchaseSuccess(supabaseUrl, serviceKey, phId);
      }

      // Auto-renew: kick off Plan + Subscription creation now that the
      // first payment is confirmed. We use the internal-secret header so
      // the activate function trusts us without a user JWT.
      if (phId && notes?.auto_renew === "true" && !(orderId && orderId.startsWith("sub_"))) {
        try {
          const internalSecret = Deno.env.get("RAZORPAY_WEBHOOK_SECRET") ?? "";
          await fetch(
            `${supabaseUrl}/functions/v1/razorpay-activate-subscription`,
            {
              method: "POST",
              headers: {
                "Content-Type": "application/json",
                "Authorization": basicAuth(
                  Deno.env.get("RAZORPAY_KEY_ID") ?? "",
                  Deno.env.get("RAZORPAY_KEY_SECRET") ?? "",
                ),
                "X-Internal-Secret": internalSecret,
              },
              body: JSON.stringify({
                payment_history_id: phId,
              }),
            },
          );
        } catch (e) {
          // Best-effort — the user's subscription is already active for
          // the current period. If activation fails they can retry by
          // toggling auto-renew off and on, or contacting support.
          console.error("activate-subscription invoke failed", e);
        }
      }
    } else if (eventType === "payment.failed" && payment) {
      const orderId = payment.order_id;
      const notes = (payment.notes ?? {}) as Record<string, string>;
      const referenceId = (payment.reference_id as string | undefined) ?? null;
      const linkedOrderId = notes?.razorpay_order_id || null;
      const lookupId = referenceId ?? linkedOrderId ?? orderId;
      if (lookupId) {
        const isUuid =
          /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
            .test(lookupId);
        const lookupColumn = isUuid ? "id" : "razorpay_order_id";
        await supabase.from("payment_history").update({
          razorpay_payment_id: payment.id,
          status: "failed",
          error_code: payment.error_description?.code ?? null,
          error_description: payment.error_description?.description ?? null,
          error_reason: payment.error_description?.reason ?? null,
        }).eq(lookupColumn, lookupId);
      }
    } else if (
      (eventType === "payment_link.expired" || eventType === "payment_link.cancelled") &&
      paymentLink
    ) {
      // Mark the payment_history row as cancelled so the app UI reflects
      // reality without waiting for the 10-minute abandonment timer.
      const notes = (paymentLink.notes ?? {}) as Record<string, string>;
      const paymentHistoryId = notes?.payment_history_id || null;
      const referenceId = (paymentLink.reference_id as string | undefined) ?? null;
      const lookupId = paymentHistoryId ?? referenceId ?? null;
      console.log(`[razorpay-webhook] ${eventType}: lookup_id=${lookupId}`);
      if (lookupId) {
        const isUuid =
          /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
            .test(lookupId);
        const lookupColumn = isUuid ? "id" : "razorpay_order_id";
        await supabase
          .from("payment_history")
          .update({ status: "cancelled" })
          .eq(lookupColumn, lookupId)
          .eq("status", "created"); // guard: only cancel if still pending
      }
    } else if (eventType.startsWith("subscription.") && subscription) {
      // Subscription events are no longer tracked on the firms table.
      // paid_upto_date is set by markFirmActive on payment.captured.
      console.log(`[razorpay-webhook] subscription event ignored: ${eventType}`);
    }

    // Catch-all: log any event we don't explicitly handle so we can see
    // in the dashboard if Razorpay is sending a different event name than
    // we expect.
    if (
      eventType !== "payment.captured" &&
      eventType !== "payment_link.paid" &&
      eventType !== "payment_link.expired" &&
      eventType !== "payment_link.cancelled" &&
      eventType !== "payment.failed" &&
      !eventType.startsWith("subscription.")
    ) {
      console.log(
        "[razorpay-webhook] unhandled event: " + eventType,
      );
      console.log(
        "[razorpay-webhook] payload preview: " +
          JSON.stringify(payload).slice(0, 2000),
      );
    }

    return Response.json({ ok: true, event: eventType }, {
      headers: corsHeaders,
    });
  } catch (e) {
    return Response.json({ error: String(e) }, {
      status: 500,
      headers: corsHeaders,
    });
  }
});

async function markFirmActive(
  supabase: ReturnType<typeof createClient>,
  firmId: string,
  ph: Record<string, unknown>,
) {
  const subscriptionId = ph.subscription_id ?? null;

  // Preferred: use billing_end from payment_history as-is.
  let paidUpto: string | null = ph.billing_end as string | null;

  // Fallback: calculate from today when billing_end is missing (old records).
  if (!paidUpto) {
    const billingCycle = (ph.billing_cycle as string) ?? "monthly";
    const today = new Date();

    const { data: firm, error: firmErr } = await supabase
      .from("firms")
      .select("paid_upto_date")
      .eq("id", firmId)
      .maybeSingle();
    if (firmErr) {
      console.error(
        "[razorpay-webhook] markFirmActive firms select error: " + firmErr.message,
      );
    }
    const existingUpto = firm?.paid_upto_date
      ? new Date(firm.paid_upto_date as string)
      : null;
    const extendFrom = existingUpto && existingUpto > today ? existingUpto : today;

    const paidUptoDate = new Date(extendFrom);
    if (billingCycle === "yearly") {
      paidUptoDate.setFullYear(paidUptoDate.getFullYear() + 1);
    } else {
      paidUptoDate.setMonth(paidUptoDate.getMonth() + 1);
    }
    paidUpto = paidUptoDate.toISOString().slice(0, 10);
  }

  const { error: firmUpdateErr } = await supabase.from("firms").update({
    subscription_id: subscriptionId,
    paid_upto_date: paidUpto,
  }).eq("id", firmId);
  if (firmUpdateErr) {
    console.error(
      "[razorpay-webhook] markFirmActive firms update error: " +
        firmUpdateErr.message,
    );
  } else {
    console.log(
      "[razorpay-webhook] markFirmActive updated firm: " + JSON.stringify({
        firmId,
        paid_upto_date: paidUpto,
        subscription_id: subscriptionId,
      }),
    );
  }

  // Refresh allocated_storage based on subscription's storage_size.
  if (subscriptionId) {
    const { data: sub, error: subErr } = await supabase
      .from("subscriptions")
      .select("storage_size")
      .eq("id", subscriptionId)
      .maybeSingle();
    if (subErr) {
      console.error(
        "[razorpay-webhook] markFirmActive subscription select error: " +
          subErr.message,
      );
    } else if (sub?.storage_size != null) {
      const { error: storageErr } = await supabase.from("firms").update({
        allocated_storage: Number(sub.storage_size),
      }).eq("id", firmId);
      if (storageErr) {
        console.error(
          "[razorpay-webhook] markFirmActive allocated_storage update error: " +
            storageErr.message,
        );
      }
    }
  }
}
