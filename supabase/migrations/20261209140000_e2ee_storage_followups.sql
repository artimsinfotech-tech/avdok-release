-- End-to-end encryption: storage follow-ups from the app audit.
--
-- 1. Securing a firm re-saves each existing file encrypted, in place. That
--    re-save goes through the upload rule, so a firm at its storage limit
--    could never finish securing. Replacing a file the firm ALREADY has with
--    its encrypted version (metadata e2ee = '1') is allowed past the limit;
--    new files still need room.
-- 3. find_orphan_storage_objects (nightly cleanup) deletes files no table
--    mentions as text. Links inside encrypted columns are invisible to it, so
--    a pending approval's attachment would be deleted. Encrypted firms' files
--    and encrypted files are skipped (they are still removed by explicit
--    deletes and by delete_firm_all).
-- 2. delete_firm_all found some files by scanning approval snapshots for
--    links; those snapshots are encrypted now. It also deletes every object
--    stamped with the firm (user_metadata.firm_id), via firm_object_keys.

create or replace function app.storage_replaces_with_encrypted(
  p_bucket text,
  p_name text,
  p_meta jsonb
)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select p_bucket = 'avdok-files'
     and coalesce(p_meta->>'e2ee', '') = '1'
     and app.my_firm() is not null
     and exists (
       select 1 from storage.objects o
       where o.bucket_id = p_bucket
         and o.name = p_name
         and o.user_metadata->>'firm_id' = app.my_firm()::text
     );
$$;
revoke all on function app.storage_replaces_with_encrypted(text, text, jsonb) from public, anon;
grant execute on function app.storage_replaces_with_encrypted(text, text, jsonb) to authenticated;

drop policy if exists "avdok-files insert" on storage.objects;
create policy "avdok-files insert" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'avdok-files'
    and (app.storage_can_upload()
         or app.storage_replaces_with_encrypted(bucket_id, name, user_metadata))
    and app.storage_object_visible(user_metadata, owner_id)
  );

-- Every object key stamped with firm [p_firm]. Server only (delete_firm_all).
create or replace function public.firm_object_keys(p_firm uuid)
returns setof text
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select o.name
  from storage.objects o
  where o.bucket_id = 'avdok-files'
    and o.user_metadata->>'firm_id' = p_firm::text;
$$;
revoke all on function public.firm_object_keys(uuid) from public, anon, authenticated;
grant execute on function public.firm_object_keys(uuid) to service_role;

-- 3. Nightly orphan cleanup must not touch encrypted firms.
CREATE OR REPLACE FUNCTION public.find_orphan_storage_objects(p_bucket text DEFAULT 'avdok-files'::text, p_grace interval DEFAULT '3 days'::interval, p_limit integer DEFAULT 300)
 RETURNS TABLE(name text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'storage', 'pg_temp'
AS $function$
declare
  names text[];
  encs text[];
  referenced boolean[];
  tbl record;
  blob text;
  i int;
  n int;
begin
  select coalesce(array_agg(o.name), '{}') into names
  from (
    select o.name
    from storage.objects o
    where o.bucket_id = p_bucket
      and o.created_at < now() - p_grace
      and coalesce(o.updated_at, o.created_at) < now() - p_grace
      -- End-to-end encrypted firm: links inside encrypted data (approval
      -- snapshots, ...) cannot be seen here, so none of its files - and no
      -- encrypted file - is ever taken for an orphan.
      and coalesce(o.user_metadata->>'e2ee', '') <> '1'
      and not exists (
        select 1 from public.firms f
        where f.id::text = o.user_metadata->>'firm_id'
          and coalesce(f.e2ee_state, 'off') <> 'off')
    order by random()
    limit p_limit
  ) o;

  n := coalesce(array_length(names, 1), 0);
  if n = 0 then
    return;
  end if;

  encs := '{}';
  referenced := '{}';
  for i in 1..n loop
    -- Same encoding the app uses when it builds the stored URL.
    encs[i] := replace(replace(replace(replace(replace(replace(replace(replace(replace(
      names[i], ' ', '%20'), '&', '%26'), '$', '%24'), '@', '%40'), '=', '%3D'),
      ';', '%3B'), ':', '%3A'), '+', '%2B'), ',', '%2C');
    referenced[i] := false;
  end loop;

  for tbl in
    select c.relname, c.reltuples
    from pg_class c
    join pg_namespace ns on ns.oid = c.relnamespace
    where ns.nspname = 'public'
      and c.relkind in ('r', 'p')
      and c.relname not in ('logs', 'notifications')
  loop
    if tbl.reltuples > 500000 then
      raise exception 'table % is too large to scan for storage references', tbl.relname;
    end if;

    execute format('select coalesce(string_agg(r::text, E''\n''), '''') from public.%I r', tbl.relname)
      into blob;

    for i in 1..n loop
      if not referenced[i]
         and (strpos(blob, names[i]) > 0 or strpos(blob, encs[i]) > 0) then
        referenced[i] := true;
      end if;
    end loop;
  end loop;

  for i in 1..n loop
    if not referenced[i] then
      name := names[i];
      return next;
    end if;
  end loop;
end;
$function$;
