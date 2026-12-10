-- Faster find_orphan_storage_objects: scan each table ONCE and test every
-- candidate against that pass (the first version rescanned every table per
-- candidate). Behaviour is unchanged: a candidate is referenced if its raw or
-- URL-encoded key appears anywhere in any public table's row text.
--
-- Fails closed: if a table is too large to scan safely the function raises,
-- so the caller deletes nothing rather than risk a false orphan.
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
$$;

revoke all on function public.find_orphan_storage_objects(text, interval, int) from public, anon, authenticated;
grant execute on function public.find_orphan_storage_objects(text, interval, int) to service_role;
