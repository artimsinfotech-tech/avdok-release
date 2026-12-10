-- Atomic batch writes for the app's sync engine (LocalToCloud.syncData).
--
-- Before: the app sent one PostgREST request per op. If op 3 of 5 failed, ops
-- 1-2 were already committed in Postgres and could not be undone from the
-- client, so cloud and local disagreed.
--
-- Now: the app sends the whole batch in ONE call. A function call is a single
-- transaction, so if any op raises (RLS violation, constraint, subscription
-- limit trigger, missing row, ...) Postgres undoes every op in the batch.
--
-- SECURITY INVOKER on purpose: every statement runs as the caller, under the
-- caller's table grants and RLS policies, exactly like the individual REST
-- requests did. This function grants nothing the caller could not already do.
--
-- p_ops: [{"table": "attendance", "type": "insert"|"update", "data": {...}}, ...]
--  * insert: only the keys present in "data" are written, so column defaults
--    still apply to the rest.
--  * update: sets the keys present in "data" on the row whose id = data.id.
--    It raises if no row was changed (not found, or hidden/blocked by RLS)
--    instead of silently doing nothing, so the app can roll back.
--  * Values are converted with jsonb_populate_record, the same conversion
--    PostgREST uses for inserts/updates. Unknown keys raise "column does not
--    exist", as PostgREST does.

create or replace function public.apply_sync_batch(p_ops jsonb)
returns void
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  v_op     jsonb;
  v_idx    int := 0;
  v_table  text;
  v_type   text;
  v_data   jsonb;
  v_cols   text;
  v_sets   text;
  v_rows   bigint;
begin
  if p_ops is null or jsonb_typeof(p_ops) <> 'array' then
    raise exception 'apply_sync_batch: p_ops must be a JSON array';
  end if;

  for v_op in select * from jsonb_array_elements(p_ops) loop
    v_idx   := v_idx + 1;
    v_table := v_op ->> 'table';
    v_type  := v_op ->> 'type';
    v_data  := v_op -> 'data';

    if v_table is null or v_data is null or jsonb_typeof(v_data) <> 'object' then
      raise exception 'apply_sync_batch: op #% is malformed', v_idx;
    end if;

    -- Only ordinary tables in public; the name is also quoted with %I below.
    if not exists (
      select 1
      from pg_class c
      join pg_namespace n on n.oid = c.relnamespace
      where n.nspname = 'public'
        and c.relname = v_table
        and c.relkind in ('r', 'p')
    ) then
      raise exception 'apply_sync_batch: op #%: unknown table "%"', v_idx, v_table;
    end if;

    if v_type = 'insert' then
      select string_agg(format('%I', k), ', ' order by k)
        into v_cols
        from jsonb_object_keys(v_data) as k;

      execute format(
        'insert into public.%1$I (%2$s) select %2$s from jsonb_populate_record(null::public.%1$I, $1)',
        v_table, v_cols
      ) using v_data;

    elsif v_type = 'update' then
      select string_agg(format('%1$I = r.%1$I', k), ', ' order by k)
        into v_sets
        from jsonb_object_keys(v_data) as k
       where k <> 'id';

      if v_sets is null then
        continue; -- nothing but an id: nothing to change
      end if;

      execute format(
        'update public.%1$I t set %2$s from jsonb_populate_record(null::public.%1$I, $1) r where t.id = r.id',
        v_table, v_sets
      ) using v_data;

      get diagnostics v_rows = row_count;
      if v_rows = 0 then
        raise exception 'apply_sync_batch: op #%: update of "%" (id %) changed no rows (not found or not permitted)',
          v_idx, v_table, v_data ->> 'id';
      end if;

    else
      raise exception 'apply_sync_batch: op #%: unknown type "%"', v_idx, v_type;
    end if;
  end loop;
end;
$$;

revoke all on function public.apply_sync_batch(jsonb) from public, anon;
grant execute on function public.apply_sync_batch(jsonb) to authenticated, service_role;
