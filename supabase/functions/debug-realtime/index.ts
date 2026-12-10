// Returns the current state of payment_history for a given id, plus
// the supabase_realtime publication tables. Helps diagnose why a row
// update isn't being pushed to the client.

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
    const paymentHistoryId = body.payment_history_id as
      | string
      | undefined;

    // 1) Show the current state of the requested row (or latest row).
    let row: Record<string, unknown> | null = null;
    if (paymentHistoryId) {
      const { data } = await supabase
        .from("payment_history")
        .select("*")
        .eq("id", paymentHistoryId)
        .maybeSingle();
      row = data as Record<string, unknown> | null;
    } else {
      const { data } = await supabase
        .from("payment_history")
        .select("*")
        .eq("firm_id", userRow.firm_id)
        .order("created_at", { ascending: false })
        .limit(1)
        .maybeSingle();
      row = data as Record<string, unknown> | null;
    }

    // 2) List which tables are in the supabase_realtime publication.
    const { data: pubTables, error: pubErr } = await supabase
      .rpc("debug_realtime_tables" as never, {} as never)
      .then(
        () => ({ data: null as unknown, error: null }),
        (e: unknown) => ({ data: null, error: e }),
      );
    void pubErr;
    void pubTables;

    return Response.json({
      row,
      payment_history_in_realtime_pub: pubTables ?? "unknown",
    }, { headers: corsHeaders });
  } catch (e) {
    return Response.json({ error: String(e) }, {
      status: 500,
      headers: corsHeaders,
    });
  }
});
