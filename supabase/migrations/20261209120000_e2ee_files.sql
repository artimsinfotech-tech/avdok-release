-- End-to-end encryption, part 3: stored files (bucket avdok-files).
-- See docs/e2ee/DESIGN.md §9.
--
-- The app encrypts file bytes before upload and marks the object with
-- user_metadata.e2ee = '1' (the firm stamp trigger keeps firm_id alongside).
-- The server never reads file contents; it only needs to know which of a
-- firm's files are not encrypted yet, so the securing wizard can encrypt
-- them and the firm is only 'on' once nothing is left.

-- One page (by name, after [p_after]) of the caller's firm files that are
-- not encrypted yet. Admins only.
create or replace function public.e2ee_files_to_migrate(
  p_after text default null,
  p_limit int default 100
)
returns setof text
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select o.name
  from storage.objects o
  where app.is_admin()
    and o.bucket_id = 'avdok-files'
    and o.user_metadata->>'firm_id' = app.my_firm()::text
    and coalesce(o.user_metadata->>'e2ee', '') <> '1'
    and (p_after is null or o.name > p_after)
  order by o.name
  limit least(greatest(coalesce(p_limit, 100), 1), 500);
$$;
revoke all on function public.e2ee_files_to_migrate(text, int) from public, anon;
grant execute on function public.e2ee_files_to_migrate(text, int) to authenticated;

-- Files of firm [p_firm] not encrypted yet.
create or replace function app.e2ee_firm_plain_files(p_firm uuid)
returns bigint
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select count(*)
  from storage.objects o
  where o.bucket_id = 'avdok-files'
    and o.user_metadata->>'firm_id' = p_firm::text
    and coalesce(o.user_metadata->>'e2ee', '') <> '1';
$$;
revoke all on function app.e2ee_firm_plain_files(uuid) from public, anon, authenticated;

-- Rows AND files of the caller's firm that still need encrypting (the
-- securing wizard's progress, and the check before the firm turns 'on').
create or replace function public.e2ee_firm_unencrypted_rows()
returns bigint
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_firm uuid := app.my_firm();
  v_total bigint := 0;
  v_n bigint;
  t text;
begin
  if v_firm is null then return 0; end if;
  for t in select distinct table_name from public.e2ee_encrypted_columns loop
    execute format('select count(*) from public.%I t where t.firm_id = $1 and %s',
                   t, public._e2ee_pending_where(t))
      into v_n using v_firm;
    v_total := v_total + v_n;
  end loop;
  return v_total + app.e2ee_firm_plain_files(v_firm);
end;
$$;
