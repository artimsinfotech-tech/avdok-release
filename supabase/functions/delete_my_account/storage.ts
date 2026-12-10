// Supabase Storage helper for the file-cleanup edge functions.
//
// Stored file references look like
//   https://<ref>.supabase.co/storage/v1/object/authenticated/avdok-files/<key>
// (or /public/ or /sign/ for older rows), or are a bare object key.
// Objects are addressed internally as "<bucket>/<key>" so legacy references
// into other buckets (e.g. the old public "main" bucket) are deleted from the
// bucket they actually live in.

import type { SupabaseClient } from "@supabase/supabase-js";

export const FILES_BUCKET = "avdok-files";

/** Storage API accepts arrays; keep each request comfortably small. */
const CHUNK_SIZE = 100;

const STORAGE_URL_RE =
  /\/storage\/v1\/object\/(?:public|authenticated|sign)\/([^/]+)\/(.+)$/;

export interface BulkDeleteResult {
  deleted: string[];
  failed: string[];
  errors: unknown[];
}

export class StorageClient {
  constructor(
    private readonly supabase: SupabaseClient,
    private readonly defaultBucket = FILES_BUCKET,
  ) {}

  /**
   * Resolves a stored file URL (or bare key) to a "<bucket>/<key>" reference.
   * The key is DECODED. Returns null for anything that is not one of our
   * storage objects, such as an external URL.
   */
  extractObjectKey(rawUrl: string): string | null {
    const trimmed = rawUrl.trim();
    if (trimmed.length === 0) return null;

    if (!/^https?:\/\//i.test(trimmed)) {
      const key = trimmed.replace(/^\/+/, "");
      return key.length > 0 ? `${this.defaultBucket}/${key}` : null;
    }

    let pathname: string;
    try {
      pathname = new URL(trimmed).pathname;
    } catch {
      return null;
    }
    const match = STORAGE_URL_RE.exec(pathname);
    if (!match) return null;

    try {
      const bucket = decodeURIComponent(match[1]);
      const key = decodeURIComponent(match[2]);
      return key.length > 0 ? `${bucket}/${key}` : null;
    } catch {
      // Malformed percent escape.
      return null;
    }
  }

  /**
   * Deletes the given "<bucket>/<key>" references. Never throws — outcomes are
   * reported so the caller can decide what to log. A key that is already gone
   * counts as deleted, since that is the desired end state.
   */
  async deleteObjects(refs: string[]): Promise<BulkDeleteResult> {
    const result: BulkDeleteResult = { deleted: [], failed: [], errors: [] };

    const byBucket = new Map<string, string[]>();
    for (const ref of refs) {
      const slash = ref.indexOf("/");
      if (slash <= 0) {
        result.failed.push(ref);
        result.errors.push({ key: ref, error: "invalid object reference" });
        continue;
      }
      const bucket = ref.slice(0, slash);
      const list = byBucket.get(bucket) ?? [];
      list.push(ref.slice(slash + 1));
      byBucket.set(bucket, list);
    }

    for (const [bucket, keys] of byBucket) {
      for (let i = 0; i < keys.length; i += CHUNK_SIZE) {
        const chunk = keys.slice(i, i + CHUNK_SIZE);
        try {
          const { error } = await this.supabase.storage.from(bucket).remove(
            chunk,
          );
          if (error) throw new Error(error.message);
          result.deleted.push(...chunk.map((k) => `${bucket}/${k}`));
        } catch (e) {
          for (const k of chunk) {
            result.failed.push(`${bucket}/${k}`);
            result.errors.push({ key: `${bucket}/${k}`, error: String(e) });
          }
          console.error(`storage delete failed for ${bucket}: ${e}`);
        }
      }
    }

    return result;
  }
}
