-- Rollback for 20261207190000_storage_firm_isolation.sql.
-- WARNING: this re-opens every firm's files to every signed-in user.
DROP POLICY IF EXISTS "avdok-files read"   ON storage.objects;
DROP POLICY IF EXISTS "avdok-files insert" ON storage.objects;
DROP POLICY IF EXISTS "avdok-files update" ON storage.objects;
DROP POLICY IF EXISTS "avdok-files delete" ON storage.objects;
CREATE POLICY "avdok-files read" ON storage.objects FOR SELECT TO authenticated
  USING (bucket_id = 'avdok-files');
CREATE POLICY "avdok-files insert" ON storage.objects FOR INSERT TO authenticated
  WITH CHECK (bucket_id = 'avdok-files');
CREATE POLICY "avdok-files update" ON storage.objects FOR UPDATE TO authenticated
  USING (bucket_id = 'avdok-files') WITH CHECK (bucket_id = 'avdok-files');
CREATE POLICY "avdok-files delete" ON storage.objects FOR DELETE TO authenticated
  USING (bucket_id = 'avdok-files');

DROP TRIGGER IF EXISTS avdok_stamp_firm_biu ON storage.objects;
DROP TRIGGER IF EXISTS avdok_storage_usage_aiud ON storage.objects;
DROP TRIGGER IF EXISTS users_claim_files_on_join ON public.users;
DROP FUNCTION IF EXISTS app.storage_object_stamp_firm();
DROP FUNCTION IF EXISTS app.storage_object_usage();
DROP FUNCTION IF EXISTS app.users_claim_files_on_join();
DROP FUNCTION IF EXISTS app.storage_can_upload();
DROP FUNCTION IF EXISTS app.storage_object_visible(jsonb, text);
DROP FUNCTION IF EXISTS app.storage_owner_firm(text);
-- user_metadata.firm_id stamps on objects are left in place (harmless).

-- Usage from the reported *_size columns again.
CREATE OR REPLACE FUNCTION public.recompute_firms_used_storage(p_firm_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_total double precision := 0;
begin
  if p_firm_id is null then return; end if;
  select coalesce(f.firm_logo_size, 0) + coalesce(u.a, 0) + coalesce(u.b, 0) + coalesce(u.c, 0)
       + coalesce(c.s, 0) + coalesce(e.s, 0) + coalesce(m.s, 0)
  into v_total
  from public.firms f
  left join (select firm_id,
                    sum(user_image_size) filter (where row_deleted = false) a,
                    sum(adhar_file_path_size) filter (where row_deleted = false) b,
                    sum(enrolement_file_path_size) filter (where row_deleted = false) c
             from public.users group by firm_id) u on u.firm_id = f.id
  left join (select firm_id, sum(final_order_judgement_file_size) filter (where row_deleted = false) s
             from public.cases group by firm_id) c on c.firm_id = f.id
  left join (select firm_id, sum(expence_file_url_size) filter (where row_deleted = false) s
             from public.expenses group by firm_id) e on e.firm_id = f.id
  left join (select firm_id, sum(file_size) filter (where row_deleted = false) s
             from public.file_manager group by firm_id) m on m.firm_id = f.id
  where f.id = p_firm_id;
  update public.firms set used_storage = coalesce(v_total, 0), updated_at = now() where id = p_firm_id;
end;
$function$;

CREATE TRIGGER plan_storage_cases_biu
  BEFORE INSERT OR UPDATE OF final_order_judgement_file_size, row_deleted ON public.cases
  FOR EACH ROW EXECUTE FUNCTION app.enforce_plan_storage();
CREATE TRIGGER plan_storage_expenses_biu
  BEFORE INSERT OR UPDATE OF expence_file_url_size, row_deleted ON public.expenses
  FOR EACH ROW EXECUTE FUNCTION app.enforce_plan_storage();
CREATE TRIGGER plan_storage_file_manager_biu
  BEFORE INSERT OR UPDATE OF file_size, row_deleted ON public.file_manager
  FOR EACH ROW EXECUTE FUNCTION app.enforce_plan_storage();

DO $$ DECLARE r record; BEGIN
  FOR r IN SELECT id FROM public.firms LOOP PERFORM public.recompute_firms_used_storage(r.id); END LOOP;
END $$;
