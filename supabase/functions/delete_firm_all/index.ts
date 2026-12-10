// delete_firm_all
//
// Admin-triggered hard delete of a firm and everything attached to it.
//
// Order of operations (deliberate — files first, DB rows last):
//   1. Collect every storage file URL that belongs to the firm:
//        cases.final_order_judgement_file
//        file_manager.file_url
//        firms.firm_logo
//        invoice_settings.custom_logo_url
//        invoice_settings.signature_url
//        recurring_expense_header.file_upload_url
//        expenses.expence_file_url
//        users.adhar_file_path / enrolement_file_path / user_image
//        global_approval.new_data + old_data  (URLs scraped from the JSON text)
//        every object stamped with the firm (storage user_metadata.firm_id,
//        via public.firm_object_keys) - encrypted approvals can't be scanned
//   2. Delete those objects from Supabase Storage (service role).
//   3. Delete the firm's users from auth.users (users.user_id where firm_id = :firmId).
//   4. Delete the public.users rows for the firm.
//   5. Delete the firms row (FK cascades clear the remaining child tables).
//
// Authorization:
//   * Internal callers (send-subscription-email, delete_my_account) send the
//     service-role key and may pass `user_id` (the firm owner) in the body.
//   * Every other caller is an app user. Their identity comes from the JWT,
//     NEVER from the body: the body `user_id` must match the token's user, and
//     that user must be the firm owner. Without this a logged-in user could
//     delete any firm by supplying its owner's id.
//
// Request body: { "firm_id": "<uuid>", "user_id": "<uuid>", "dry_run": false }
//   `firm_id` is required. Aliases accepted: `firmId`, `id`.
//   `dry_run: true` collects and reports without deleting anything.
//
// Required secrets:
//   SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY (provided by the platform)

import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import { StorageClient } from "./storage.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const UUID_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** Matches http(s) URLs embedded in JSON text, stopping at quotes/whitespace. */
const URL_IN_TEXT_RE = /https?:\/\/[^\s"'\\<>()\[\]{},]+/gi;

/** firm_id-scoped tables and the file-bearing columns to harvest. */
const FIRM_FILE_SOURCES: ReadonlyArray<{
  table: string;
  columns: readonly string[];
}> = [
  { table: "cases", columns: ["final_order_judgement_file"] },
  { table: "file_manager", columns: ["file_url"] },
  { table: "invoice_settings", columns: ["custom_logo_url", "signature_url"] },
  { table: "recurring_expense_header", columns: ["file_upload_url"] },
  { table: "expenses", columns: ["expence_file_url"] },
  {
    table: "users",
    columns: ["adhar_file_path", "enrolement_file_path", "user_image"],
  },
];

const PAGE_SIZE = 1000;

interface FileRef {
  url: string;
  source: string;
}

/** Reads every row of `table` for the firm, paging past the 1000-row cap. */
async function fetchAllRows(
  supabase: SupabaseClient,
  table: string,
  columns: string,
  firmId: string,
): Promise<Record<string, unknown>[]> {
  const rows: Record<string, unknown>[] = [];
  for (let from = 0; ; from += PAGE_SIZE) {
    const { data, error } = await supabase
      .from(table)
      .select(columns)
      .eq("firm_id", firmId)
      .range(from, from + PAGE_SIZE - 1);

    if (error) throw new Error(`${table}: ${error.message}`);
    if (!data || data.length === 0) break;

    rows.push(...(data as unknown as Record<string, unknown>[]));
    if (data.length < PAGE_SIZE) break;
  }
  return rows;
}

function addRef(
  into: Map<string, FileRef>,
  value: unknown,
  source: string,
): void {
  if (typeof value !== "string") return;
  const trimmed = value.trim();
  if (trimmed.length === 0) return;
  if (!into.has(trimmed)) into.set(trimmed, { url: trimmed, source });
}

/** Pulls every http(s) URL out of a global_approval JSON blob. */
function addRefsFromText(
  into: Map<string, FileRef>,
  text: unknown,
  source: string,
): void {
  if (typeof text !== "string" || text.length === 0) return;
  for (const match of text.matchAll(URL_IN_TEXT_RE)) {
    // Strip trailing punctuation the regex may have swept up.
    addRef(into, match[0].replace(/[.;:]+$/, ""), source);
  }
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  if (req.method !== "POST") {
    return Response.json(
      { success: false, error: "method not allowed, use POST" },
      { status: 405, headers: corsHeaders },
    );
  }

  try {
    const body = await req.json().catch(() => ({}));
    const firmId: unknown = body.firm_id ?? body.firmId ?? body.id;
    const requesterId: unknown = body.user_id ?? body.userId;
    const dryRun = body.dry_run === true || body.dryRun === true;

    if (typeof firmId !== "string" || !UUID_RE.test(firmId)) {
      return Response.json(
        { success: false, error: "firm_id is required and must be a uuid" },
        { status: 400, headers: corsHeaders },
      );
    }

    if (typeof requesterId !== "string" || !UUID_RE.test(requesterId)) {
      return Response.json(
        { success: false, error: "user_id is required and must be a uuid" },
        { status: 400, headers: corsHeaders },
      );
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!supabaseUrl || !serviceKey) {
      return Response.json(
        { success: false, error: "server misconfigured: missing SUPABASE env" },
        { status: 500, headers: corsHeaders },
      );
    }

    const supabase = createClient(supabaseUrl, serviceKey, {
      auth: { persistSession: false },
    });

    // ── Authenticate the caller ─────────────────────────────────────────────
    const token = (req.headers.get("Authorization") ?? "")
      .replace(/^Bearer\s+/i, "")
      .trim();
    if (!token) {
      return Response.json(
        { success: false, error: "missing access token" },
        { status: 401, headers: corsHeaders },
      );
    }

    if (token !== serviceKey) {
      // App user: the JWT decides who is asking, not the request body.
      const { data: authData, error: authError } = await supabase.auth.getUser(
        token,
      );
      const callerId = authData?.user?.id;
      if (authError || !callerId) {
        return Response.json(
          { success: false, error: "invalid or expired session" },
          { status: 401, headers: corsHeaders },
        );
      }
      if (callerId !== requesterId) {
        return Response.json(
          { success: false, error: "you are not authorized to delete this firm" },
          { status: 403, headers: corsHeaders },
        );
      }
    }
    const storage = new StorageClient(supabase);

    // Guard: firm must exist and requester must be its owner.
    const { data: firm, error: firmError } = await supabase
      .from("firms")
      .select("id, firm_name, firm_logo, owner_id")
      .eq("id", firmId)
      .maybeSingle();

    if (firmError) {
      return Response.json(
        { success: false, error: `firm lookup failed: ${firmError.message}` },
        { status: 500, headers: corsHeaders },
      );
    }
    if (!firm) {
      return Response.json(
        { success: false, error: "firm not found" },
        { status: 404, headers: corsHeaders },
      );
    }

    if (firm.owner_id !== requesterId) {
      return Response.json(
        { success: false, error: "you are not authorized to delete this firm" },
        { status: 403, headers: corsHeaders },
      );
    }

    // ── Step 1: collect file references ─────────────────────────────────────
    const refs = new Map<string, FileRef>();
    const collectionErrors: string[] = [];

    addRef(refs, firm.firm_logo, "firms.firm_logo");

    for (const { table, columns } of FIRM_FILE_SOURCES) {
      try {
        const rows = await fetchAllRows(
          supabase,
          table,
          columns.join(", "),
          firmId,
        );
        for (const row of rows) {
          for (const column of columns) {
            addRef(refs, row[column], `${table}.${column}`);
          }
        }
      } catch (e) {
        collectionErrors.push(String(e));
      }
    }

    // global_approval stores whole-row snapshots as JSON text, so scrape URLs.
    try {
      const approvals = await fetchAllRows(
        supabase,
        "global_approval",
        "new_data, old_data",
        firmId,
      );
      for (const row of approvals) {
        addRefsFromText(refs, row.new_data, "global_approval.new_data");
        addRefsFromText(refs, row.old_data, "global_approval.old_data");
      }
    } catch (e) {
      collectionErrors.push(String(e));
    }

    // ── Step 2: resolve to object keys, then bulk delete ────────────────────
    const objectKeys = new Map<string, string>(); // key → source
    const skippedUrls: string[] = [];

    // Every object stamped with the firm. Approval snapshots of an
    // end-to-end encrypted firm cannot be scanned for links, so this is what
    // catches files referenced only there. Missing on an older database:
    // the link scan above still runs.
    {
      const { data: keys, error: keysError } = await supabase.rpc(
        "firm_object_keys",
        { p_firm: firmId },
      );
      if (keysError) {
        if (keysError.code !== "PGRST202") {
          collectionErrors.push(`firm_object_keys: ${keysError.message}`);
        }
      } else {
        for (const name of (keys ?? []) as string[]) {
          // Same "<bucket>/<key>" form as extractObjectKey gives.
          const ref = typeof name === "string" && name
            ? storage.extractObjectKey(name)
            : null;
          if (ref && !objectKeys.has(ref)) {
            objectKeys.set(ref, "storage.firm_id");
          }
        }
      }
    }

    for (const ref of refs.values()) {
      const key = storage.extractObjectKey(ref.url);
      if (!key) {
        skippedUrls.push(ref.url);
        continue;
      }
      if (!objectKeys.has(key)) objectKeys.set(key, ref.source);
    }

    let deletedFiles: string[] = [];
    let failedFiles: string[] = [];
    let storageErrors: unknown[] = [];

    if (!dryRun) {
      const bulk = await storage.deleteObjects([...objectKeys.keys()]);
      deletedFiles = bulk.deleted;
      failedFiles = bulk.failed;
      storageErrors = bulk.errors;

      // Abort before touching rows if storage rejected the delete outright —
      // otherwise the URLs are gone and the objects are orphaned forever.
      if (failedFiles.length > 0) {
        return Response.json({
          success: false,
          error: "Storage deletion failed, no rows were deleted",
          details: storageErrors,
          files: {
            found: objectKeys.size,
            deleted: deletedFiles.length,
            failed: failedFiles,
          },
        }, { status: 500, headers: corsHeaders });
      }
    }

    if (dryRun) {
      return Response.json({
        success: true,
        dry_run: true,
        firm_id: firmId,
        firm_name: firm.firm_name,
        files_found: objectKeys.size,
        object_keys: [...objectKeys.entries()].map(([key, source]) => ({
          key,
          source,
        })),
        skipped_urls: skippedUrls,
        collection_errors: collectionErrors,
      }, { headers: corsHeaders });
    }

    // ── Step 3: delete auth users belonging to the firm ─────────────────────
    const userRows = await fetchAllRows(
      supabase,
      "users",
      "id, user_id, email",
      firmId,
    );

    const authUserIds = [
      ...new Set(
        userRows
          .map((r) => r.user_id)
          .filter((v): v is string => typeof v === "string" && UUID_RE.test(v)),
      ),
    ];

    const deletedAuthUsers: string[] = [];
    const failedAuthUsers: { id: string; error: string }[] = [];

    for (const authId of authUserIds) {
      const { error } = await supabase.auth.admin.deleteUser(authId);
      if (error) {
        // Already gone is not a failure worth aborting for.
        if (/not found/i.test(error.message)) {
          deletedAuthUsers.push(authId);
        } else {
          failedAuthUsers.push({ id: authId, error: error.message });
        }
      } else {
        deletedAuthUsers.push(authId);
      }
    }

    // ── Step 4: delete public.users rows for the firm ───────────────────────
    const { error: usersDeleteError } = await supabase
      .from("users")
      .delete()
      .eq("firm_id", firmId);

    if (usersDeleteError) {
      return Response.json({
        success: false,
        error: `failed to delete users rows: ${usersDeleteError.message}`,
        files_deleted: deletedFiles.length,
        files_failed: failedFiles,
        auth_users_deleted: deletedAuthUsers.length,
        auth_users_failed: failedAuthUsers,
      }, { status: 500, headers: corsHeaders });
    }

    // ── Step 5: delete the firm (FK cascade clears remaining children) ──────
    const { error: firmDeleteError } = await supabase
      .from("firms")
      .delete()
      .eq("id", firmId);

    if (firmDeleteError) {
      return Response.json({
        success: false,
        error: `failed to delete firm: ${firmDeleteError.message}`,
        files_deleted: deletedFiles.length,
        auth_users_deleted: deletedAuthUsers.length,
        users_rows_deleted: true,
      }, { status: 500, headers: corsHeaders });
    }

    return Response.json({
      success: true,
      firm_id: firmId,
      firm_name: firm.firm_name,
      files: {
        found: objectKeys.size,
        deleted: deletedFiles.length,
        failed: failedFiles,
        skipped_urls: skippedUrls,
      },
      auth_users: {
        found: authUserIds.length,
        deleted: deletedAuthUsers.length,
        failed: failedAuthUsers,
      },
      users_rows_deleted: userRows.length,
      firm_deleted: true,
      collection_errors: collectionErrors,
    }, { headers: corsHeaders });
  } catch (e) {
    console.error("delete_firm_all unhandled error", e);
    return Response.json(
      { success: false, error: String(e) },
      { status: 500, headers: corsHeaders },
    );
  }
});
