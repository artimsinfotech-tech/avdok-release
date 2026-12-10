// pause_member
//
// Pauses or resumes a firm member's sign-in (Employees → employee → User
// Settings → Pause User / Resume User).
//
// Pausing: the member's login is banned (no new sign-in, no token refresh),
// every session they hold is ended, and users.paused is set, which takes
// them out of their firm for any access token still alive
// (20261209235500_member_pause.sql). Their app sees the flag and signs out
// with an explanation. Resuming undoes the ban and the flag.
//
// Only an admin of the member's firm, who confirms with their own password,
// may do it. The password arrives as the login secret the app derives from
// it (what the app signs in with) and is checked by verify_my_password with
// the caller's own token, which counts wrong tries (5 → locked 15 min).
// Nobody can pause themselves or the firm owner.
//
// Request body: { member_id: uuid (users.id), paused: boolean,
//                 login_secret: string }
// Response: { success: true, paused } or { success: false, error, code? }
//   code: wrong_password | locked
// Required secrets: SUPABASE_URL, SUPABASE_ANON_KEY,
// SUPABASE_SERVICE_ROLE_KEY (platform-provided).

import { createClient } from "@supabase/supabase-js";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

// About a hundred years: the auth API's way of saying "until lifted".
const BAN = "876000h";

function fail(status: number, error: string, code?: string): Response {
  return Response.json({ success: false, error, code }, {
    status,
    headers: corsHeaders,
  });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") return fail(405, "method not allowed, use POST");

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!supabaseUrl || !anonKey || !serviceKey) {
      return fail(500, "server misconfigured: missing SUPABASE env");
    }

    const token = (req.headers.get("Authorization") ?? "")
      .replace(/^Bearer\s+/i, "")
      .trim();
    if (!token) return fail(401, "missing access token");

    let body: Record<string, unknown>;
    try {
      body = await req.json();
    } catch {
      return fail(400, "invalid request");
    }
    const memberId = body.member_id;
    const paused = body.paused;
    const secret = body.login_secret;
    if (
      typeof memberId !== "string" || typeof paused !== "boolean" ||
      typeof secret !== "string" || secret.length === 0
    ) {
      return fail(400, "member_id, paused and login_secret are required");
    }

    const admin = createClient(supabaseUrl, serviceKey, {
      auth: { persistSession: false },
    });
    const { data: authData, error: authError } = await admin.auth.getUser(
      token,
    );
    const uid = authData?.user?.id;
    if (authError || !uid) return fail(401, "invalid or expired session");

    // ── The caller: an active admin ─────────────────────────────────────────
    const { data: me, error: meError } = await admin
      .from("users")
      .select("id, firm_id, admin, admin_advocate, designation_id, paused")
      .eq("user_id", uid)
      .not("row_deleted", "is", true)
      .order("created_at")
      .limit(1)
      .maybeSingle();
    if (meError) return fail(500, `user lookup failed: ${meError.message}`);
    const isAdmin = me != null && me.firm_id != null && !me.paused &&
      (me.admin === true || me.admin_advocate === true ||
        me.designation_id == null);
    if (!isAdmin) return fail(403, "Only an admin can pause a user.");

    // ── The member: same firm, has a login, not terminated, not the owner ───
    const { data: member, error: memberError } = await admin
      .from("users")
      .select("id, firm_id, user_id, terminated, row_deleted")
      .eq("id", memberId)
      .maybeSingle();
    if (memberError) {
      return fail(500, `member lookup failed: ${memberError.message}`);
    }
    if (!member || member.firm_id !== me.firm_id || member.row_deleted) {
      return fail(404, "User not found.");
    }
    if (member.terminated) return fail(409, "This user is terminated.");
    if (!member.user_id) return fail(409, "This employee has no sign-in.");
    if (member.user_id === uid) {
      return fail(409, "You cannot pause yourself.");
    }
    const { data: firm } = await admin
      .from("firms")
      .select("owner_id")
      .eq("id", me.firm_id)
      .maybeSingle();
    if (firm?.owner_id && firm.owner_id === member.user_id) {
      return fail(409, "The firm owner cannot be paused.");
    }

    // ── The admin's password, checked as the admin (counts wrong tries) ─────
    const asCaller = createClient(supabaseUrl, anonKey, {
      auth: { persistSession: false },
      global: { headers: { Authorization: `Bearer ${token}` } },
    });
    const { data: check, error: checkError } = await asCaller.rpc(
      "verify_my_password",
      { p_login_secret: secret },
    );
    if (checkError) {
      return fail(500, `password check failed: ${checkError.message}`);
    }
    if (check === "locked") {
      return fail(
        429,
        "Too many wrong passwords. Try again in 15 minutes.",
        "locked",
      );
    }
    if (check !== "ok") {
      return fail(403, "Wrong password.", "wrong_password");
    }

    // ── Ban / unban the login, then the flag (and, pausing, the sessions) ───
    const { error: banError } = await admin.auth.admin.updateUserById(
      member.user_id,
      { ban_duration: paused ? BAN : "none" },
    );
    if (banError) {
      return fail(500, `could not update the login: ${banError.message}`);
    }
    const { error: flagError } = await admin.rpc("member_set_paused", {
      p_member: member.id,
      p_paused: paused,
    });
    if (flagError) {
      // Keep the login and the flag in step.
      await admin.auth.admin.updateUserById(member.user_id, {
        ban_duration: paused ? "none" : BAN,
      });
      return fail(500, `could not update the user: ${flagError.message}`);
    }

    return Response.json({ success: true, paused }, { headers: corsHeaders });
  } catch (e) {
    console.error("pause_member unhandled error", e);
    return fail(500, String(e));
  }
});
