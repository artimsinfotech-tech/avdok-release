// Creates a sign-in account (auth user, email already confirmed) for an
// employee the firm admin is turning into an app user
// (People -> Create as User). Returns { success, user_id }; the app then
// links user_id to the employee row.
//
// The account starts with the default password: the app sends its derived
// login secret (`login_secret`, see lib/services/e2ee/e2ee_login_kdf.dart;
// the password itself never reaches the server) and the user must choose
// their own at the first sign-in (user_metadata.must_change_password).
//
// Who may call it: a signed-in admin of a firm whose plan is active (paid, or
// on a running free trial). It used to accept any signed-in user, which let
// anyone create confirmed accounts for any email address they liked.
// At most 25 accounts per firm per rolling 24 hours (account_creation_log,
// migration 20261207180000_coupon_and_account_guards.sql).

import { createClient } from "@supabase/supabase-js";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
};

const DAILY_LIMIT = 25;
const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const LOGIN_SECRET_RE = /^av1\.[0-9a-f]{64}$/;

function reply(status: number, body: Record<string, unknown>) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

/** Paid until an IST date (inclusive), or a trial that hasn't ended. */
function planActive(paidUpto: string | null, trialEndsAt: string | null) {
  if (paidUpto) {
    const todayIst = new Date(Date.now() + 5.5 * 3600 * 1000)
      .toISOString()
      .slice(0, 10);
    return todayIst <= paidUpto.slice(0, 10);
  }
  if (trialEndsAt) return Date.now() < new Date(trialEndsAt).getTime();
  return false;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  const supabase = createClient(
    Deno.env.get("SUPABASE_URL") ?? "",
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
  );

  try {
    // ── Caller ───────────────────────────────────────────────────────────
    const token = (req.headers.get("authorization") ?? "")
      .replace(/^Bearer\s+/i, "");
    if (!token) {
      return reply(401, { success: false, error: "Please sign in again." });
    }
    const { data: authData, error: authErr } = await supabase.auth.getUser(
      token,
    );
    const caller = authData?.user;
    if (authErr || !caller) {
      return reply(401, { success: false, error: "Please sign in again." });
    }

    // Same rule as app.is_admin(): admin, admin advocate, or the firm's
    // creator (no designation).
    const { data: me } = await supabase
      .from("users")
      .select("firm_id, admin, admin_advocate, designation_id")
      .eq("user_id", caller.id)
      .or("row_deleted.is.null,row_deleted.eq.false")
      .order("created_at", { ascending: true })
      .limit(1)
      .maybeSingle();
    const firmId = me?.firm_id as string | null | undefined;
    const isAdmin = !!firmId &&
      (me?.admin === true || me?.admin_advocate === true ||
        me?.designation_id == null);
    if (!isAdmin) {
      return reply(403, {
        success: false,
        error: "Only the firm admin can create user accounts.",
      });
    }

    const { data: firm } = await supabase
      .from("firms")
      .select("paid_upto_date, trial_ends_at")
      .eq("id", firmId)
      .maybeSingle();
    if (
      !firm ||
      !planActive(
        firm.paid_upto_date as string | null,
        firm.trial_ends_at as string | null,
      )
    ) {
      return reply(403, {
        success: false,
        error: "PLAN_INACTIVE",
        message: "Your plan is not active. Please subscribe to add users.",
      });
    }

    // ── Request ──────────────────────────────────────────────────────────
    const body = await req.json().catch(() => null);
    const email = String(body?.email ?? "").trim().toLowerCase();
    if (!email || !EMAIL_RE.test(email) || email.length > 254) {
      return reply(400, { success: false, error: "Enter a valid email." });
    }

    const loginSecret = String(body?.login_secret ?? "");
    if (!LOGIN_SECRET_RE.test(loginSecret)) {
      return reply(400, {
        success: false,
        error: "Please update Avdok to add users.",
      });
    }

    const since = new Date(Date.now() - 24 * 3600 * 1000).toISOString();
    const { count } = await supabase
      .from("account_creation_log")
      .select("id", { count: "exact", head: true })
      .eq("firm_id", firmId)
      .gte("created_at", since);
    if ((count ?? 0) >= DAILY_LIMIT) {
      return reply(429, {
        success: false,
        error: "Too many new user accounts today. Please try again tomorrow.",
      });
    }

    // ── Create ───────────────────────────────────────────────────────────
    const { data, error } = await supabase.auth.admin.createUser({
      email,
      password: loginSecret,
      email_confirm: true,
      user_metadata: { must_change_password: true },
    });
    if (error) {
      return reply(400, { success: false, error: error.message });
    }
    if (!data?.user?.id) {
      return reply(500, {
        success: false,
        error: "User created but no ID returned.",
      });
    }

    const { error: logErr } = await supabase.from("account_creation_log")
      .insert({
        firm_id: firmId,
        created_by: caller.id,
        new_user_id: data.user.id,
        email,
      });
    if (logErr) console.error("[create_user] log insert failed", logErr);

    return reply(200, { success: true, user_id: data.user.id });
  } catch (err) {
    return reply(400, {
      success: false,
      error: "Invalid request: " + (err as Error).message,
    });
  }
});
