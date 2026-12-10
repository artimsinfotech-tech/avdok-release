// delete_member_account
//
// Lets a firm MEMBER (an invited employee, or an admin who is not the firm
// owner) permanently delete their own account from inside the app. Required by
// the App Store and Google Play: every user must be able to delete their
// account in-app.
//
// The caller is identified ONLY by the JWT - never by the request body - so a
// user can only ever delete themselves.
//
// Why this is not "delete the users row": cases.*_advocate_id, tasks,
// hearing_date, appointments ... reference public.users ON DELETE CASCADE, so
// removing the row would wipe the firm's work. Instead the member is
// ANONYMISED, exactly like an admin-terminated employee:
//   * personal data is scrubbed (name, contact, address, ID numbers, photo,
//     uploaded documents, bank details)
//   * terminated = true, terminated_at / last_working_date = today,
//     user_id = null (same as the in-app "terminate" action)
//   * the auth.users record is deleted, so the login no longer exists
// The firm keeps its records (cases, attendance, payroll history), shown under
// the name "Deleted user".
//
// The firm OWNER is refused (409): their deletion removes the whole firm and
// goes through Settings -> Delete Account (delete_firm_all) behind an OTP.
//
// Request body: none. Response: { success: true } or { success: false, error }.
// Required secrets: SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY (platform-provided).

import { createClient } from "@supabase/supabase-js";
import { StorageClient } from "./storage.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const FILE_COLUMNS = ["user_image", "adhar_file_path", "enrolement_file_path"];

function fail(status: number, error: string): Response {
  return Response.json({ success: false, error }, {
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
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!supabaseUrl || !serviceKey) {
      return fail(500, "server misconfigured: missing SUPABASE env");
    }

    const token = (req.headers.get("Authorization") ?? "")
      .replace(/^Bearer\s+/i, "")
      .trim();
    if (!token) return fail(401, "missing access token");

    const admin = createClient(supabaseUrl, serviceKey, {
      auth: { persistSession: false },
    });

    const { data: authData, error: authError } = await admin.auth.getUser(
      token,
    );
    const uid = authData?.user?.id;
    if (authError || !uid) return fail(401, "invalid or expired session");

    // ── Guards ──────────────────────────────────────────────────────────────
    const { data: userRow, error: userError } = await admin
      .from("users")
      .select(
        "id, firm_id, user_image, adhar_file_path, enrolement_file_path",
      )
      .eq("user_id", uid)
      .maybeSingle();
    if (userError) return fail(500, `user lookup failed: ${userError.message}`);
    if (!userRow) return fail(404, "no profile found for this account");
    if (!userRow.firm_id) {
      return fail(409, "This account has no firm. Use the onboarding delete.");
    }

    const { data: ownedFirms, error: firmsError } = await admin
      .from("firms")
      .select("id")
      .eq("owner_id", uid);
    if (firmsError) return fail(500, `firm lookup failed: ${firmsError.message}`);
    if ((ownedFirms ?? []).length > 0) {
      return fail(
        409,
        "You own this firm. Delete it from Settings → Delete Account.",
      );
    }

    // ── Uploaded personal files ─────────────────────────────────────────────
    const storage = new StorageClient(admin);
    const keys = new Set<string>();
    for (const column of FILE_COLUMNS) {
      const value = (userRow as Record<string, unknown>)[column];
      if (typeof value !== "string") continue;
      const key = storage.extractObjectKey(value);
      if (key) keys.add(key);
    }
    if (keys.size > 0) {
      const bulk = await storage.deleteObjects([...keys]);
      if (bulk.failed.length > 0) {
        return fail(500, "Could not delete your uploaded files. Please retry.");
      }
    }

    // ── Bank details (soft-deleted so other devices drop the row) ───────────
    const { error: bankError } = await admin
      .from("emp_bank_details")
      .update({
        row_deleted: true,
        bank_name: null,
        ifsc_code: null,
        account_number: null,
      })
      .eq("employee_id", userRow.id);
    if (bankError) {
      return fail(500, `failed to clear bank details: ${bankError.message}`);
    }

    // ── Anonymise + terminate the profile row ───────────────────────────────
    const now = new Date();
    const { error: rowError } = await admin
      .from("users")
      .update({
        name: "Deleted user",
        email: null,
        phone_number: null,
        emargency_phone_number: null,
        emargency_relation: null,
        dob: null,
        gender: null,
        landmark: null,
        city: null,
        state: null,
        pincode: null,
        enrolement_number: null,
        enrolement_file_path: null,
        enrolement_file_path_size: 0,
        adhar_number: null,
        adhar_file_path: null,
        adhar_file_path_size: 0,
        user_image: null,
        user_image_size: 0,
        pin: null,
        email_verified_for_emp: false,
        terminated: true,
        terminated_at: now.toISOString(),
        last_working_date: now.toISOString().slice(0, 10),
        user_id: null,
      })
      .eq("id", userRow.id);
    if (rowError) {
      return fail(500, `failed to clear profile: ${rowError.message}`);
    }

    // ── The login, last ─────────────────────────────────────────────────────
    const { error: deleteAuthError } = await admin.auth.admin.deleteUser(uid);
    if (deleteAuthError && !/not found/i.test(deleteAuthError.message)) {
      return fail(500, `failed to delete login: ${deleteAuthError.message}`);
    }

    return Response.json({ success: true }, { headers: corsHeaders });
  } catch (e) {
    console.error("delete_member_account unhandled error", e);
    return fail(500, String(e));
  }
});
