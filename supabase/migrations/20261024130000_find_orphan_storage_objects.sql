-- Lists objects in a storage bucket that nothing in the database references,
-- so the nightly cleanup can delete uploads whose save never completed.
--
-- Safety:
--  * only objects older than p_grace (default 3 days) are considered, so an
--    upload that is still being saved, or a pending approval, is never touched;
--  * a candidate counts as referenced if its raw OR URL-encoded key appears
--    anywhere in ANY row of ANY public table (full row text, so a newly added
--    file column or a JSON payload such as global_approval.new_data is covered
--    without maintaining a column list). `logs` and `notifications` hold no
--    file references and are skipped for speed;
--  * at most p_limit objects are examined per call (random sample), so a
--    large bucket is covered over successive nightly runs.
create or replace function public.find_orphan_storage_objects(
  p_bucket text default 'avdok-files',
  p_grace interval default interval '3 days',
  p_limit int default 300
)
returns table(name text)
language plpgsql
security definer
set search_path = public, storage, pg_temp
as $$
declare
  obj record;
  tbl record;
  enc text;
  found boolean;
begin
  for obj in
    select o.name
    from storage.objects o
    where o.bucket_id = p_bucket
      and o.created_at < now() - p_grace
      and coalesce(o.updated_at, o.created_at) < now() - p_grace
    order by random()
    limit p_limit
  loop
    -- Same encoding the app uses when it builds the stored URL.
    enc := obj.name;
    enc := replace(enc, ' ', '%20');
    enc := replace(enc, '&', '%26');
    enc := replace(enc, '$', '%24');
    enc := replace(enc, '@', '%40');
    enc := replace(enc, '=', '%3D');
    enc := replace(enc, ';', '%3B');
    enc := replace(enc, ':', '%3A');
    enc := replace(enc, '+', '%2B');
    enc := replace(enc, ',', '%2C');

    found := false;
    for tbl in
      select t.table_name
      from information_schema.tables t
      where t.table_schema = 'public'
        and t.table_type = 'BASE TABLE'
        and t.table_name not in ('logs', 'notifications')
    loop
      execute format(
        'select exists (select 1 from public.%I r where strpos(r::text, %L) > 0 or strpos(r::text, %L) > 0)',
        tbl.table_name, obj.name, enc
      ) into found;
      exit when found;
    end loop;

    if not found then
      name := obj.name;
      return next;
    end if;
  end loop;
end;
$$;

revoke all on function public.find_orphan_storage_objects(text, interval, int) from public, anon, authenticated;
grant execute on function public.find_orphan_storage_objects(text, interval, int) to service_role;
