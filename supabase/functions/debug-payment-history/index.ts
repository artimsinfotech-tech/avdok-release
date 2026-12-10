// Debug helper: returns the 10 most recent payment_history rows so we
// can inspect them from the dashboard / curl. Reads the caller's firm
// from the JWT and only returns rows for that firm.
//
// Body (optional):
//   { "payment_history_id": "<uuid>" }  – fetch a specific row by id
//
// NOT FOR PRODUCTION USE.

import { createClient } from "@supabase/supabase-js";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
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
      .select("firm_id")
      .eq("user_id", userData.user.id)
      .maybeSingle();
    if (!userRow?.firm_id) {
      return Response.json({ error: "no firm" }, {
        status: 400,
        headers: corsHeaders,
      });
    }

    const body = await req.json().catch(() => ({}));
    const paymentHistoryId = body?.payment_history_id as string | undefined;

    if (paymentHistoryId) {
      const { data: row, error: rowErr } = await supabase
        .from("payment_history")
        .select(
          "id, firm_id, razorpay_order_id, razorpay_payment_id, amount, currency, status, billing_cycle, billing_start, billing_end, error_code, error_description, created_at, updated_at",
        )
        .eq("id", paymentHistoryId)
        .maybeSingle();
      if (rowErr) {
        return Response.json({ error: rowErr.message }, {
          status: 500,
          headers: corsHeaders,
        });
      }
      return Response.json({ row }, { headers: corsHeaders });
    }

    const { data: rows, error: rowsErr } = await supabase
      .from("payment_history")
      .select(
        "id, firm_id, razorpay_order_id, razorpay_payment_id, amount, currency, status, billing_cycle, billing_start, billing_end, error_code, error_description, created_at, updated_at",
      )
      .eq("firm_id", userRow.firm_id)
      .order("created_at", { ascending: false })
      .limit(10);
    if (rowsErr) {
      return Response.json({ error: rowsErr.message }, {
        status: 500,
        headers: corsHeaders,
      });
    }
    return Response.json({ rows }, { headers: corsHeaders });
  } catch (e) {
    return Response.json({ error: String(e) }, {
      status: 500,
      headers: corsHeaders,
    });
  }
});
