// Resolve a payable checkout URL for an EXISTING pending payment_history row,
// so the app can offer "Continue to Pay" from the payment history list.
//
// Why this function has to exist:
//   payment_history stores razorpay_payment_link_id ("plink_...") — an
//   identifier, not an address. Razorpay's payable URL is the link's
//   `short_url` (a random https://rzp.io/i/<slug>), which cannot be derived
//   from the id. Resolving one to the other requires
//   GET /v1/payment_links/{id} authenticated with the key secret, so it must
//   happen server-side. The client also never holds RAZORPAY_KEY_ID, which
//   the razorpay-checkout-page wrapper needs as a query param.
//
// Resolution order:
//   1. razorpay_payment_link_id = "plink_..."    → fetch short_url from Razorpay
//   2. razorpay_payment_link_id = "checkout_..." → rebuild the hosted
//      razorpay-checkout-page URL (auto-renew/mandate flow; there is no
//      Razorpay-side link for these, the id is synthetic)
//   3. no link id, razorpay_order_id = "order_..." → rebuild the hosted
//      checkout-page URL for the existing order
//   4. rows predating the razorpay_payment_link_id column → recover the link
//      via GET /v1/payment_links?reference_id=<payment_history.id>
//
// Required secrets:
//   RAZORPAY_KEY_ID      – e.g. "rzp_live_xxx"
//   RAZORPAY_KEY_SECRET  – matching secret
//
// Request body:
//   { "payment_history_id": "<uuid>" }
//
// Behaviour:
//   - Auth required (caller's JWT); the row's firm must match the caller's.
//   - Only rows still in "created" state can be resumed. Terminal rows return
//     { ok: false, already_terminal: true, status } so the client can just
//     refresh its list instead of opening a dead checkout.
//   - If Razorpay reports the link is already paid/cancelled/expired, that is
//     reported back the same way rather than handing over a dead URL. The
//     local row is NOT mutated here — the existing webhook owns status writes.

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

/** Razorpay payment_link states that are no longer payable. */
const DEAD_LINK_STATES = new Set(["paid", "cancelled", "expired"]);

interface ResolvedLink {
  shortUrl: string | null;
  linkStatus: string | null;
}

/** GET /v1/payment_links/{id} → short_url + status. */
async function fetchPaymentLink(
  linkId: string,
  auth: string,
): Promise<ResolvedLink> {
  try {
    const res = await fetch(
      `https://api.razorpay.com/v1/payment_links/${linkId}`,
      { headers: { "Authorization": auth } },
    );
    const json = await res.json().catch(() => ({}));
    if (!res.ok) {
      console.error(
        `fetch payment_link ${linkId} failed: ${JSON.stringify(json)}`,
      );
      return { shortUrl: null, linkStatus: null };
    }
    return {
      shortUrl: (json?.short_url as string | undefined) ?? null,
      linkStatus: (json?.status as string | undefined) ?? null,
    };
  } catch (e) {
    console.error(`fetch payment_link ${linkId} threw`, e);
    return { shortUrl: null, linkStatus: null };
  }
}

/** Recover a link id for rows written before razorpay_payment_link_id existed. */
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
    const json = await res.json().catch(() => ({}));
    if (!res.ok) return null;
    const items = (json?.payment_links ?? json?.items) as
      | Array<Record<string, unknown>>
      | undefined;
    if (!items?.length) return null;
    return (items[0]?.id as string | undefined) ?? null;
  } catch (e) {
    console.error("findPaymentLinkIdByReference threw", e);
    return null;
  }
}

interface Body {
  payment_history_id?: string;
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

    // Resolve the caller's firm.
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

    const { data: ph, error: phErr } = await supabase
      .from("payment_history")
      .select(
        "id, firm_id, status, amount, currency, billing_cycle, description, email, razorpay_order_id, razorpay_payment_link_id",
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

    // Only a still-pending row can be resumed.
    if (ph.status !== "created") {
      return Response.json({
        ok: false,
        already_terminal: true,
        status: ph.status,
      }, { headers: corsHeaders });
    }

    const auth = basicAuth(razorpayKeyId, razorpayKeySecret);
    const linkId = ph.razorpay_payment_link_id as string | null;
    const orderId = ph.razorpay_order_id as string | null;

    // Firm name for the hosted checkout header.
    let firmName = "Avdok";
    const { data: firmRow } = await supabase
      .from("firms")
      .select("firm_name")
      .eq("id", ph.firm_id)
      .maybeSingle();
    if (firmRow?.firm_name) firmName = firmRow.firm_name as string;

    const amountPaise = Math.round(Number(ph.amount ?? 0) * 100);
    const currency = (ph.currency as string | null) ?? "INR";

    /** Build the Supabase-hosted checkout-page URL for an existing order. */
    function hostedCheckoutUrl(
      existingOrderId: string,
      autoRenew: boolean,
    ): string {
      const params = new URLSearchParams({
        key_id: razorpayKeyId!,
        order_id: existingOrderId,
        amount: String(amountPaise),
        currency,
        description: (ph!.description as string | null) ??
          "Avdok Subscription",
        firm_name: firmName,
        email: (ph!.email as string | null) ?? "",
        payment_history_id: paymentHistoryId!,
      });
      if (autoRenew) params.set("auto_renew", "1");
      return `${supabaseUrl}/functions/v1/razorpay-checkout-page?${params.toString()}`;
    }

    // 2. Synthetic id from the auto-renew/mandate flow — rebuild hosted page.
    if (linkId?.startsWith("checkout_")) {
      const embeddedOrder = linkId.slice("checkout_".length);
      const useOrder = embeddedOrder || orderId;
      if (!useOrder) {
        return Response.json({
          ok: false,
          error: "no order id to resume",
        }, { status: 422, headers: corsHeaders });
      }
      return Response.json({
        ok: true,
        checkout_url: hostedCheckoutUrl(useOrder, true),
        source: "hosted_checkout_auto_renew",
      }, { headers: corsHeaders });
    }

    // 1. Real Razorpay payment link → resolve its short_url.
    let effectiveLinkId = linkId;
    if (!effectiveLinkId) {
      effectiveLinkId = await findPaymentLinkIdByReference(
        paymentHistoryId,
        auth,
      );
      if (effectiveLinkId) {
        console.log(
          `resolved payment link ${effectiveLinkId} via reference_id`,
        );
      }
    }

    if (effectiveLinkId?.startsWith("plink_")) {
      const { shortUrl, linkStatus } = await fetchPaymentLink(
        effectiveLinkId,
        auth,
      );
      if (linkStatus && DEAD_LINK_STATES.has(linkStatus)) {
        // Razorpay says this link is spent. Let the client refresh and let the
        // existing webhook be the one that writes the local status.
        return Response.json({
          ok: false,
          link_dead: true,
          link_status: linkStatus,
          status: ph.status,
        }, { headers: corsHeaders });
      }
      if (shortUrl) {
        return Response.json({
          ok: true,
          checkout_url: shortUrl,
          source: "payment_link",
        }, { headers: corsHeaders });
      }
      // Fall through to the hosted page if the link could not be fetched.
    }

    // 3. Plain order → hosted checkout page.
    if (orderId?.startsWith("order_")) {
      return Response.json({
        ok: true,
        checkout_url: hostedCheckoutUrl(orderId, false),
        source: "hosted_checkout_order",
      }, { headers: corsHeaders });
    }

    return Response.json({
      ok: false,
      error: "could not resolve a checkout url for this payment",
    }, { status: 422, headers: corsHeaders });
  } catch (e) {
    return Response.json({ error: String(e) }, {
      status: 500,
      headers: corsHeaders,
    });
  }
});
