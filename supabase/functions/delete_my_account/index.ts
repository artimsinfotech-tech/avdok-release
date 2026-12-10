// delete_my_account
//
// Lets a user who is still ONBOARDING (first login, before the firm is
// created) permanently delete their own account.
//
// The caller is identified ONLY by the JWT in the Authorization header —
// never by anything in the request body — so a user can only ever delete
// themselves.
//
// Scope is deliberately narrow. This is not a second way to delete a live
// firm (that stays behind the OTP flow in Settings → delete_firm_all):
//   * users.firm_created = true            → refused (409)
//   * users.firm_id points at a firm the caller does not own (an invited
//     employee) → refused (409). Removing such a row would cascade-delete
//     cases and other firm data, because cases.*_advocate_id is ON DELETE
//     CASCADE.
//
// What gets deleted:
//   * Caller owns a half-created firm (firm row inserted, but users.firm_created
//     never flipped): delegated to delete_firm_all, then the self-delete below
//     still runs because that user row has firm_id = null.
//   * Otherwise: the user's own storage files (user_image, adhar_file_path,
//     enrolement_file_path), the public.users row, then the auth.users record.
//
// Request body: none. Response: { success: true } or { success: false, error }.
//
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

    // Resolve the caller from the JWT. A service-role key or a forged token
    // does not resolve to a user, so it cannot be used to delete anyone.
    const { data: authData, error: authError } = await admin.auth.getUser(
      token,
    );
    const uid = authData?.user?.id;
    if (authError || !uid) return fail(401, "invalid or expired session");

    // ── Guards ──────────────────────────────────────────────────────────────
    const { data: userRow, error: userError } = await admin
      .from("users")
      .select("id, firm_id, firm_created, user_image, adhar_file_path, enrolement_file_path")
      .eq("user_id", uid)
      .maybeSingle();
    if (userError) return fail(500, `user lookup failed: ${userError.message}`);

    const { data: ownedFirms, error: firmsError } = await admin
      .from("firms")
      .select("id")
      .eq("owner_id", uid);
    if (firmsError) return fail(500, `firm lookup failed: ${firmsError.message}`);
    const ownedIds = (ownedFirms ?? []).map((f) => f.id as string);

    if (userRow?.firm_created === true) {
      return fail(
        409,
        "This account already has a firm. Delete it from Settings → Delete Account.",
      );
    }
    if (userRow?.firm_id && !ownedIds.includes(userRow.firm_id as string)) {
      return fail(
        409,
        "This account belongs to a firm. Ask your firm admin to remove you.",
      );
    }

    // ── Half-created firm owned by the caller → reuse the full firm delete ──
    for (const firmId of ownedIds) {
      const res = await fetch(`${supabaseUrl}/functions/v1/delete_firm_all`, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Authorization: `Bearer ${serviceKey}`,
        },
        body: JSON.stringify({ firm_id: firmId, user_id: uid }),
      });
      const out = await res.json().catch(() => ({}));
      if (!res.ok || out?.success !== true) {
        return fail(
          500,
          `could not delete firm data: ${out?.error ?? res.status}`,
        );
      }
    }

    // ── The user's own files ────────────────────────────────────────────────
    // In the half-created-firm case the user row has firm_id = null, so
    // delete_firm_all did not touch it and it is still ours to remove.
    if (userRow) {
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

      const { error: rowError } = await admin
        .from("users")
        .delete()
        .eq("user_id", uid);
      if (rowError) {
        return fail(500, `failed to delete profile: ${rowError.message}`);
      }
    }

    // ── The auth record, last ───────────────────────────────────────────────
    const { error: deleteAuthError } = await admin.auth.admin.deleteUser(uid);
    if (deleteAuthError && !/not found/i.test(deleteAuthError.message)) {
      return fail(500, `failed to delete login: ${deleteAuthError.message}`);
    }

    return Response.json({ success: true }, { headers: corsHeaders });
  } catch (e) {
    console.error("delete_my_account unhandled error", e);
    return fail(500, String(e));
  }
});
