// delete_employee
//
// Permanently deletes an employee (Employees → a terminated user, or an
// employee who is not a user → Delete Employee).
//
// Only an admin of the employee's firm who confirms with their own password
// may do it, and only when nothing live is attached to the employee any more
// (cases, tasks, leaves, loans, payroll ... see employee_delete_blockers,
// 20261210130000_delete_employee.sql). Otherwise nothing is touched and the
// sections still holding data come back so the app can list them.
//
// The password arrives as the login secret the app derives from it and is
// checked by verify_my_password with the caller's own token (5 wrong tries →
// locked 15 min), like pause_member.
//
// Request body: { employee_id: uuid (users.id), login_secret: string }
// Response: { success: true }
//        or { success: false, error, code?, blockers? }
//   code: wrong_password | locked | blocked
//   blockers: [{ section, count }]
// Required secrets: SUPABASE_URL, SUPABASE_ANON_KEY,
// SUPABASE_SERVICE_ROLE_KEY (platform-provided).

import { createClient } from "@supabase/supabase-js";
import { StorageClient } from "./storage.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const FILE_COLUMNS = ["user_image", "adhar_file_path", "enrolement_file_path"];

function fail(
  status: number,
  error: string,
  code?: string,
  extra?: Record<string, unknown>,
): Response {
  return Response.json({ success: false, error, code, ...extra }, {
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
    const employeeId = body.employee_id;
    const secret = body.login_secret;
    if (
      typeof employeeId !== "string" || typeof secret !== "string" ||
      secret.length === 0
    ) {
      return fail(400, "employee_id and login_secret are required");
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
    if (!isAdmin) return fail(403, "Only an admin can delete an employee.");

    // ── The employee: same firm, no sign-in (terminated or never a user) ────
    const { data: employee, error: employeeError } = await admin
      .from("users")
      .select(
        "id, firm_id, user_id, terminated, user, row_deleted, user_image, adhar_file_path, enrolement_file_path",
      )
      .eq("id", employeeId)
      .maybeSingle();
    if (employeeError) {
      return fail(500, `employee lookup failed: ${employeeError.message}`);
    }
    if (!employee || employee.firm_id !== me.firm_id || employee.row_deleted) {
      return fail(404, "Employee not found.");
    }
    if (employee.id === me.id || employee.user_id === uid) {
      return fail(409, "You cannot delete yourself.");
    }
    if (employee.user_id) {
      return fail(409, "Terminate this user before deleting.");
    }
    if (employee.user === true && !employee.terminated) {
      return fail(409, "Terminate this user before deleting.");
    }

    // ── Nothing live may still be attached ──────────────────────────────────
    const { data: blockers, error: blockersError } = await admin.rpc(
      "employee_delete_blockers_service",
      { p_employee: employee.id },
    );
    if (blockersError) {
      return fail(500, `could not check the employee: ${blockersError.message}`);
    }
    if (Array.isArray(blockers) && blockers.length > 0) {
      return fail(
        409,
        "This employee still has data. Clear it first.",
        "blocked",
        { blockers },
      );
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

    // ── Uploaded personal files ─────────────────────────────────────────────
    const storage = new StorageClient(admin);
    const keys = new Set<string>();
    for (const column of FILE_COLUMNS) {
      const value = (employee as Record<string, unknown>)[column];
      if (typeof value !== "string") continue;
      const key = storage.extractObjectKey(value);
      if (key) keys.add(key);
    }
    if (keys.size > 0) {
      const bulk = await storage.deleteObjects([...keys]);
      if (bulk.failed.length > 0) {
        return fail(
          500,
          "Could not delete the employee's uploaded files. Please retry.",
        );
      }
    }

    // ── The delete (re-checks the blockers in one transaction) ──────────────
    const { error: finalizeError } = await admin.rpc(
      "employee_delete_finalize",
      { p_employee: employee.id },
    );
    if (finalizeError) {
      if (finalizeError.code === "P0001") {
        return fail(409, "This employee still has data. Clear it first.", "blocked");
      }
      return fail(500, `could not delete the employee: ${finalizeError.message}`);
    }

    return Response.json({ success: true }, { headers: corsHeaders });
  } catch (e) {
    console.error("delete_employee unhandled error", e);
    return fail(500, String(e));
  }
});
