-- File storage: each firm sees only its own files, and storage usage is the
-- real size of the files.
--
-- Before:
--   * the avdok-files policies were bucket-wide: any signed-in user (of any
--     firm, or of none) could list, download, overwrite or delete every
--     firm's files;
--   * storage usage was added up from file sizes the app reported in
--     *_size columns, so a modified app could upload files and report 0.
--
-- Now:
--   * every object carries the firm it belongs to in
--     storage.objects.user_metadata->>'firm_id'. A trigger sets it on upload
--     from the uploader's firm (the client can't choose or change it), so
--     object keys and the app stay as they are and older app builds keep
--     working. Files uploaded before the uploader has a firm (sign-up: profile
--     photo, firm logo) belong to that person until they join a firm, then to
--     the firm.
--   * read / overwrite / delete: only members of that firm (or, for a
--     firm-less file, the person who uploaded it).
--   * upload: needs a running plan (paid or trial) and room left in the
--     plan's storage, counted from the real file sizes. Before a firm exists,
--     or before a plan is picked, at most 20 files.
--   * firms.used_storage = sum of the real sizes of the firm's files. The old
--     row-level storage triggers (which trusted the reported sizes) are
--     dropped; the upload check replaces them.
--
-- Rollback: supabase/rollback/20261207190000_storage_firm_isolation_down.sql

-- ── 1. Whose firm is this uploader in ────────────────────────────────────────
CREATE OR REPLACE FUNCTION app.storage_owner_firm(p_owner text)
RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT u.firm_id FROM public.users u
  WHERE p_owner IS NOT NULL
    AND u.user_id::text = p_owner
    AND NOT COALESCE(u.row_deleted, false)
    AND u.firm_id IS NOT NULL
  ORDER BY u.created_at
  LIMIT 1
$$;
REVOKE ALL ON FUNCTION app.storage_owner_firm(text) FROM PUBLIC, anon, authenticated;

-- ── 2. Real storage usage ────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.recompute_firms_used_storage(p_firm_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_total double precision := 0;
BEGIN
  IF p_firm_id IS NULL THEN
    RETURN;
  END IF;

  SELECT COALESCE(sum((o.metadata->>'size')::double precision), 0)
    INTO v_total
  FROM storage.objects o
  WHERE o.bucket_id = 'avdok-files'
    AND o.user_metadata->>'firm_id' = p_firm_id::text;

  UPDATE public.firms
  SET used_storage = v_total,
      updated_at = now()
  WHERE id = p_firm_id
    AND used_storage IS DISTINCT FROM v_total;
END;
$function$;

-- ── 3. Stamp the firm on existing files ──────────────────────────────────────
-- From the record that references the file (any text / json column of any
-- table with a firm_id, or firms itself); else from the uploader's firm.
DO $do$
DECLARE
  c record;
  o record;
  v_firm uuid;
BEGIN
  CREATE TEMP TABLE _obj_refs (object_id uuid, firm_id uuid) ON COMMIT DROP;

  FOR c IN
    SELECT col.table_name, col.column_name
    FROM information_schema.columns col
    JOIN information_schema.tables t
      ON t.table_schema = 'public' AND t.table_name = col.table_name AND t.table_type = 'BASE TABLE'
    WHERE col.table_schema = 'public'
      AND col.data_type IN ('text', 'character varying', 'jsonb', 'json', 'ARRAY')
      AND (col.table_name = 'firms' OR EXISTS (
            SELECT 1 FROM information_schema.columns f
            WHERE f.table_schema = 'public' AND f.table_name = col.table_name
              AND f.column_name = 'firm_id'))
  LOOP
    EXECUTE format(
      'INSERT INTO _obj_refs
         SELECT o.id, t.%s
         FROM storage.objects o
         JOIN public.%I t ON t.%I::text LIKE ''%%'' || o.name || ''%%''
         WHERE o.bucket_id = ''avdok-files''
           AND o.name NOT LIKE ''%%.emptyFolderPlaceholder''
           AND t.%s IS NOT NULL',
      CASE WHEN c.table_name = 'firms' THEN 'id' ELSE 'firm_id' END,
      c.table_name, c.column_name,
      CASE WHEN c.table_name = 'firms' THEN 'id' ELSE 'firm_id' END);
  END LOOP;

  FOR o IN SELECT id, owner_id FROM storage.objects WHERE bucket_id = 'avdok-files' LOOP
    -- A file referenced by exactly one firm belongs to it; otherwise go by
    -- who uploaded it.
    SELECT CASE WHEN count(DISTINCT r.firm_id) = 1 THEN min(r.firm_id::text)::uuid END
      INTO v_firm
    FROM _obj_refs r WHERE r.object_id = o.id;
    v_firm := COALESCE(v_firm, app.storage_owner_firm(o.owner_id));

    IF v_firm IS NOT NULL THEN
      UPDATE storage.objects
      SET user_metadata = COALESCE(user_metadata, '{}'::jsonb)
                          || jsonb_build_object('firm_id', v_firm::text)
      WHERE id = o.id;
    END IF;
  END LOOP;
END
$do$;

-- ── 4. Stamp the firm on every upload ────────────────────────────────────────
CREATE OR REPLACE FUNCTION app.storage_object_stamp_firm()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_firm uuid;
  v_owner text;
BEGIN
  IF NEW.bucket_id IS DISTINCT FROM 'avdok-files' THEN
    RETURN NEW;
  END IF;

  -- A file that already belongs to a firm keeps it, whatever the update says.
  IF TG_OP = 'UPDATE' AND OLD.user_metadata->>'firm_id' IS NOT NULL THEN
    NEW.user_metadata := COALESCE(NEW.user_metadata, '{}'::jsonb)
                         || jsonb_build_object('firm_id', OLD.user_metadata->>'firm_id');
    RETURN NEW;
  END IF;

  v_owner := COALESCE(NEW.owner_id, NEW.owner::text,
                      CASE WHEN TG_OP = 'UPDATE' THEN COALESCE(OLD.owner_id, OLD.owner::text) END,
                      auth.uid()::text);
  v_firm := app.storage_owner_firm(v_owner);

  IF v_firm IS NOT NULL THEN
    NEW.user_metadata := COALESCE(NEW.user_metadata, '{}'::jsonb)
                         || jsonb_build_object('firm_id', v_firm::text);
  ELSE
    -- No firm yet: never let the client name one.
    NEW.user_metadata := COALESCE(NEW.user_metadata, '{}'::jsonb) - 'firm_id';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION app.storage_object_stamp_firm() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION app.storage_object_usage()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_new text;
  v_old text;
BEGIN
  IF TG_OP <> 'DELETE' AND NEW.bucket_id = 'avdok-files' THEN
    v_new := NEW.user_metadata->>'firm_id';
  END IF;
  IF TG_OP <> 'INSERT' AND OLD.bucket_id = 'avdok-files' THEN
    v_old := OLD.user_metadata->>'firm_id';
  END IF;
  IF v_new IS NOT NULL THEN
    PERFORM public.recompute_firms_used_storage(v_new::uuid);
  END IF;
  IF v_old IS NOT NULL AND v_old IS DISTINCT FROM v_new THEN
    PERFORM public.recompute_firms_used_storage(v_old::uuid);
  END IF;
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION app.storage_object_usage() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS avdok_stamp_firm_biu ON storage.objects;
CREATE TRIGGER avdok_stamp_firm_biu
  BEFORE INSERT OR UPDATE ON storage.objects
  FOR EACH ROW EXECUTE FUNCTION app.storage_object_stamp_firm();

DROP TRIGGER IF EXISTS avdok_storage_usage_aiud ON storage.objects;
CREATE TRIGGER avdok_storage_usage_aiud
  AFTER INSERT OR UPDATE OR DELETE ON storage.objects
  FOR EACH ROW EXECUTE FUNCTION app.storage_object_usage();

-- When a person joins a firm (sign-up), the files they uploaded before it
-- existed become the firm's. Touching the rows lets the stamp trigger set it.
CREATE OR REPLACE FUNCTION app.users_claim_files_on_join()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NEW.firm_id IS NOT NULL AND NEW.user_id IS NOT NULL THEN
    UPDATE storage.objects
    SET user_metadata = COALESCE(user_metadata, '{}'::jsonb)
    WHERE bucket_id = 'avdok-files'
      AND owner_id = NEW.user_id::text
      AND user_metadata->>'firm_id' IS NULL;
  END IF;
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION app.users_claim_files_on_join() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS users_claim_files_on_join ON public.users;
CREATE TRIGGER users_claim_files_on_join
  AFTER INSERT OR UPDATE OF firm_id, user_id ON public.users
  FOR EACH ROW
  WHEN (NEW.firm_id IS NOT NULL AND NEW.user_id IS NOT NULL)
  EXECUTE FUNCTION app.users_claim_files_on_join();

-- ── 5. Who may upload ────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION app.storage_can_upload()
RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_firm  uuid := app.my_firm();
  f       public.firms;
  v_limit double precision;
  v_files integer;
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN false;
  END IF;

  IF v_firm IS NULL THEN
    -- Signing up: a profile photo and a firm logo, not a file store.
    SELECT count(*) INTO v_files FROM storage.objects o
    WHERE o.bucket_id = 'avdok-files'
      AND o.owner_id = auth.uid()::text
      AND o.user_metadata->>'firm_id' IS NULL;
    RETURN v_files < 20;
  END IF;

  SELECT * INTO f FROM public.firms WHERE id = v_firm;

  IF f.paid_upto_date IS NOT NULL THEN
    IF (now() AT TIME ZONE 'Asia/Kolkata')::date > f.paid_upto_date THEN
      RETURN false;  -- plan expired
    END IF;
  ELSIF f.trial_ends_at IS NULL THEN
    -- Firm set up, plan not picked yet: same small allowance as sign-up.
    SELECT count(*) INTO v_files FROM storage.objects o
    WHERE o.bucket_id = 'avdok-files' AND o.user_metadata->>'firm_id' = v_firm::text;
    RETURN v_files < 20;
  ELSIF now() >= f.trial_ends_at THEN
    RETURN false;  -- trial ended
  END IF;

  v_limit := NULLIF(f.allocated_storage, 0);
  IF v_limit IS NULL THEN
    SELECT s.storage_size INTO v_limit FROM public.subscriptions s WHERE s.id = f.subscription_id;
  END IF;
  -- One file can go past the limit (at most the 100 MB per-file cap); the
  -- next upload is refused.
  RETURN COALESCE(v_limit, 0) <= 0 OR COALESCE(f.used_storage, 0) < v_limit;
END
$$;
REVOKE ALL ON FUNCTION app.storage_can_upload() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION app.storage_can_upload() TO authenticated;

-- Can the caller see this object?
CREATE OR REPLACE FUNCTION app.storage_object_visible(p_meta jsonb, p_owner text)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT CASE
    WHEN p_meta->>'firm_id' IS NOT NULL THEN p_meta->>'firm_id' = app.my_firm()::text
    ELSE p_owner IS NOT NULL AND p_owner = auth.uid()::text
  END
$$;
REVOKE ALL ON FUNCTION app.storage_object_visible(jsonb, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION app.storage_object_visible(jsonb, text) TO authenticated;

-- ── 6. Policies ──────────────────────────────────────────────────────────────
DROP POLICY IF EXISTS "avdok-files read"   ON storage.objects;
DROP POLICY IF EXISTS "avdok-files insert" ON storage.objects;
DROP POLICY IF EXISTS "avdok-files update" ON storage.objects;
DROP POLICY IF EXISTS "avdok-files delete" ON storage.objects;

CREATE POLICY "avdok-files read" ON storage.objects
  FOR SELECT TO authenticated
  USING (bucket_id = 'avdok-files' AND app.storage_object_visible(user_metadata, owner_id));

CREATE POLICY "avdok-files insert" ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (bucket_id = 'avdok-files'
              AND app.storage_can_upload()
              AND app.storage_object_visible(user_metadata, owner_id));

-- Overwriting a file (upsert) and the metadata update after an upload.
CREATE POLICY "avdok-files update" ON storage.objects
  FOR UPDATE TO authenticated
  USING (bucket_id = 'avdok-files' AND app.storage_object_visible(user_metadata, owner_id))
  WITH CHECK (bucket_id = 'avdok-files' AND app.storage_object_visible(user_metadata, owner_id));

CREATE POLICY "avdok-files delete" ON storage.objects
  FOR DELETE TO authenticated
  USING (bucket_id = 'avdok-files' AND app.storage_object_visible(user_metadata, owner_id));

-- ── 7. The reported-size storage triggers are replaced by the upload check ──
DROP TRIGGER IF EXISTS plan_storage_cases_biu        ON public.cases;
DROP TRIGGER IF EXISTS plan_storage_expenses_biu     ON public.expenses;
DROP TRIGGER IF EXISTS plan_storage_file_manager_biu ON public.file_manager;

-- ── 8. Recount every firm from the real sizes ────────────────────────────────
DO $$
DECLARE r record;
BEGIN
  FOR r IN SELECT id FROM public.firms LOOP
    PERFORM public.recompute_firms_used_storage(r.id);
  END LOOP;
END $$;
