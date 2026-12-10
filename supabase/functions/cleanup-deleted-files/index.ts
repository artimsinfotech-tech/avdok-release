import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { Client } from "postgres";
import { createClient } from "@supabase/supabase-js";
import { StorageClient } from "./storage.ts";

// Nightly Supabase Storage cleanup, in two steps:
//
//   1. Files that belong to soft-deleted rows (row_deleted = true) across all
//      tables.
//   2. Orphans — files in the "avdok-files" bucket that no row references and
//      that are older than the grace period. These are uploads whose save
//      never completed (closed tab, crash, failed request) and files whose row
//      was hard-deleted. Found by public.find_orphan_storage_objects(), which
//      checks the full text of every public table, so a file referenced by any
//      column or JSON payload is never treated as an orphan.
//
// Triggered on a schedule (daily cron, service role only). Add ?dry_run=true to the URL to report
// what step 2 would delete without deleting anything.
//
// Platform-provided secrets: SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY,
// SUPABASE_DB_URL. Files are removed from the private "avdok-files" bucket (and
// from the legacy "main" bucket for old references) with the service role.

const ORPHAN_BUCKET = "avdok-files";
/** An upload younger than this may still be mid-save or pending approval. */
const ORPHAN_GRACE = "3 days";
/** Objects examined per run (random sample; the rest are covered on later runs). */
const ORPHAN_BATCH = 300;

type Db = InstanceType<typeof Client>;

/**
 * The gateway has already verified the JWT's signature (verify_jwt = true) but
 * the public anon key passes that check too. This job deletes files, so only
 * the service role — what the cron sends — may run it.
 */
function isServiceRole(req: Request): boolean {
  try {
    const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
    const payload = token.split(".")[1].replace(/-/g, "+").replace(/_/g, "/");
    return JSON.parse(atob(payload)).role === "service_role";
  } catch {
    return false;
  }
}

Deno.serve(async (req) => {
  if (!isServiceRole(req)) {
    return Response.json({ error: "forbidden" }, { status: 403 });
  }
  const dryRun = new URL(req.url).searchParams.get("dry_run") === "true";

  // ── storage ────────────────────────────────────────────────────────────────
  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !serviceKey) {
    return Response.json(
      { error: "server misconfigured: missing SUPABASE env" },
      { status: 500 },
    );
  }
  const storage = new StorageClient(
    createClient(supabaseUrl, serviceKey, { auth: { persistSession: false } }),
  );

  // ── database ───────────────────────────────────────────────────────────────
  const dbUrl = Deno.env.get("SUPABASE_DB_URL")!;
  const client = new Client(dbUrl);
  await client.connect();

  try {
    const softDeleted = await cleanSoftDeleted(client, storage);
    const orphans = await sweepOrphans(client, storage, dryRun);
    return Response.json({ soft_deleted: softDeleted, orphans });
  } finally {
    await client.end();
  }
});

// ── step 1: files of soft-deleted rows ─────────────────────────────────────────

async function cleanSoftDeleted(client: Db, storage: StorageClient) {
  const allUrls: string[] = [];
  const summary: Record<string, number> = {};

  // file_manager
  const fmRes = await client.queryObject<{ file_url: string }>(
    `SELECT file_url
       FROM public.file_manager
      WHERE folder_or_file = 'file'
        AND row_deleted = true
        AND file_url IS NOT NULL`,
  );
  summary["file_manager"] = fmRes.rows.length;
  fmRes.rows.forEach((r) => allUrls.push(r.file_url));

  // cases
  const csRes = await client.queryObject<{ final_order_judgement_file: string }>(
    `SELECT final_order_judgement_file
       FROM public.cases
      WHERE row_deleted = true
        AND final_order_judgement_file IS NOT NULL`,
  );
  summary["cases"] = csRes.rows.length;
  csRes.rows.forEach((r) => allUrls.push(r.final_order_judgement_file));

  // recurring_expense_header
  const rehRes = await client.queryObject<{ file_upload_url: string }>(
    `SELECT file_upload_url
       FROM public.recurring_expense_header
      WHERE row_deleted = true
        AND file_upload_url IS NOT NULL`,
  );
  summary["recurring_expense_header"] = rehRes.rows.length;
  rehRes.rows.forEach((r) => allUrls.push(r.file_upload_url));

  // expenses
  const expRes = await client.queryObject<{ expence_file_url: string }>(
    `SELECT expence_file_url
       FROM public.expenses
      WHERE row_deleted = true
        AND expence_file_url IS NOT NULL`,
  );
  summary["expenses"] = expRes.rows.length;
  expRes.rows.forEach((r) => allUrls.push(r.expence_file_url));

  // users (two file columns)
  const usrRes = await client.queryObject<{
    adhar_file_path: string | null;
    enrolement_file_path: string | null;
  }>(
    `SELECT adhar_file_path, enrolement_file_path
       FROM public.users
      WHERE row_deleted = true`,
  );
  let usersCount = 0;
  usrRes.rows.forEach((r) => {
    if (r.adhar_file_path) {
      allUrls.push(r.adhar_file_path);
      usersCount++;
    }
    if (r.enrolement_file_path) {
      allUrls.push(r.enrolement_file_path);
      usersCount++;
    }
  });
  summary["users"] = usersCount;

  if (allUrls.length === 0) {
    return { message: "No soft-deleted files to clean up", deleted: 0, summary };
  }

  const skipped: string[] = [];
  const objectKeys = allUrls.reduce<string[]>((acc, url) => {
    const key = storage.extractObjectKey(url);
    if (key) {
      acc.push(key);
    } else {
      skipped.push(url);
      console.warn(`cleanup: could not extract storage key from URL: ${url}`);
    }
    return acc;
  }, []);

  if (objectKeys.length === 0) {
    return {
      message: "No valid storage object keys found",
      deleted: 0,
      skipped,
      summary,
    };
  }

  const result = await storage.deleteObjects(objectKeys);
  if (result.failed.length > 0) {
    console.error(
      `cleanup: ${result.failed.length} storage deletions failed`,
      result.errors,
    );
  }

  return {
    message: `Cleaned up ${result.deleted.length} files from Supabase Storage`,
    deleted: result.deleted.length,
    failed: result.failed.length,
    errors: result.errors,
    skipped,
    summary,
  };
}

// ── step 2: unreferenced uploads ───────────────────────────────────────────────

async function sweepOrphans(client: Db, storage: StorageClient, dryRun: boolean) {
  try {
    const total = await client.queryObject<{ n: bigint }>(
      `SELECT count(*) AS n FROM storage.objects WHERE bucket_id = $1`,
      [ORPHAN_BUCKET],
    );
    const objectCount = Number(total.rows[0]?.n ?? 0);

    const found = await client.queryObject<{ name: string }>(
      `SELECT name FROM public.find_orphan_storage_objects($1, $2::interval, $3)`,
      [ORPHAN_BUCKET, ORPHAN_GRACE, ORPHAN_BATCH],
    );
    const names = found.rows.map((r) => r.name);

    // Sanity brake: a healthy bucket has few orphans. If most of what was
    // examined looks orphaned, something is wrong with the check — delete nothing.
    const examined = Math.min(objectCount, ORPHAN_BATCH);
    if (names.length > 10 && names.length > examined * 0.5) {
      console.error(
        `orphan sweep aborted: ${names.length} of ~${examined} examined objects look orphaned`,
      );
      return {
        aborted: true,
        reason: "too many orphans relative to examined objects",
        candidates: names.length,
        examined,
      };
    }

    if (dryRun) {
      return { dry_run: true, would_delete: names.length, names, examined };
    }
    if (names.length === 0) {
      return { deleted: 0, examined };
    }

    const result = await storage.deleteObjects(
      names.map((n) => `${ORPHAN_BUCKET}/${n}`),
    );
    if (result.failed.length > 0) {
      console.error(
        `orphan sweep: ${result.failed.length} deletions failed`,
        result.errors,
      );
    }
    console.log(`orphan sweep: deleted ${result.deleted.length} orphaned files`);
    return {
      deleted: result.deleted.length,
      failed: result.failed.length,
      examined,
    };
  } catch (e) {
    // Fail closed: if the check itself errors, nothing is deleted.
    console.error("orphan sweep failed", e);
    return { error: String(e) };
  }
}
