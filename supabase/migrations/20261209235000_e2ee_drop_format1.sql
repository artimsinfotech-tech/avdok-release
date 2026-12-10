-- End-to-end encryption: format 1 removed (owner, 2026-12-09).
--
-- Every firm has been converted to format 2 (one ciphertext per column,
-- 20261209230000_e2ee_per_column.sql); no row has `enc` any more. This
-- drops what only format 1 needed:
--   * the `enc` column of the 9 encrypted tables,
--   * e2ee_firm_legacy_rows() (the "Update encryption" prompt),
--   * the old-format parts of the guard, the pending-rows rule, the
--     encrypted-rows count and the migration writer,
-- and e2ee_notify_waiting(), whose trigger (the push to every admin when a
-- key pair appeared) was replaced by approver requests in 20261209200000.
-- Refuses to run if any row still has `enc`.

do $$
declare
  t text;
  n bigint;
begin
  for t in select distinct table_name from public.e2ee_encrypted_columns loop
    if exists (select 1 from information_schema.columns
               where table_schema = 'public' and table_name = t and column_name = 'enc') then
      execute format('select count(*) from public.%I where enc is not null', t) into n;
      if n > 0 then
        raise exception 'e2ee: % rows of % are still in the old format; run Update encryption first', n, t;
      end if;
    end if;
  end loop;
end $$;

-- ── Guard: plaintext only (no `enc` any more) ──────────────────────────

create or replace function public.e2ee_guard_plaintext()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_new jsonb;
  v_old jsonb;
  v_col text;
begin
  if new.firm_id is null or not app.e2ee_firm_encrypted(new.firm_id) then
    return new;
  end if;
  -- Server jobs (no signed-in user) are trusted, e.g. the recurring-expense
  -- cron; an admin's app encrypts what they write.
  if auth.uid() is null
     and coalesce(auth.role(), '') not in ('anon', 'authenticated') then
    return new;
  end if;
  v_new := to_jsonb(new);
  v_old := case when tg_op = 'UPDATE' then to_jsonb(old) else '{}'::jsonb end;
  for v_col in
    select c.column_name from public.e2ee_encrypted_columns c
    where c.table_name = tg_table_name
  loop
    -- An empty list/object carries nothing (column defaults).
    if (v_new -> v_col) in ('[]'::jsonb, '{}'::jsonb) then
      continue;
    end if;
    if coalesce(jsonb_typeof(v_new -> v_col), 'null') <> 'null'
       and (v_new -> v_col) is distinct from (v_old -> v_col)
       and not app.e2ee_is_cipher(v_new -> v_col) then
      raise exception 'e2ee_plaintext_rejected: Please update Avdok to save this (%.% must be encrypted).',
        tg_table_name, v_col
        using errcode = 'P0001';
    end if;
  end loop;
  return new;
end;
$$;
revoke all on function public.e2ee_guard_plaintext() from public, anon, authenticated;

-- ── Still to encrypt: plaintext in an encrypted column ─────────────────

create or replace function public._e2ee_pending_where(p_table text)
returns text
language sql
stable
set search_path = public
as $$
  select '(false' || coalesce(string_agg(
           format(' or (coalesce(jsonb_typeof(to_jsonb(t.%1$I)), ''null'') <> ''null'''
                  ' and to_jsonb(t.%1$I) not in (''[]''::jsonb, ''{}''::jsonb)'
                  ' and not app.e2ee_is_cipher(to_jsonb(t.%1$I)))',
                  c.column_name), '' order by c.column_name), '')
         || ')'
  from public.e2ee_encrypted_columns c
  where c.table_name = p_table;
$$;

-- Rows of the caller's firm that carry encrypted data.
create or replace function public.e2ee_firm_encrypted_rows()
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
  v_any text;
  t text;
begin
  if v_firm is null then return 0; end if;
  for t in select distinct table_name from public.e2ee_encrypted_columns loop
    select string_agg(format('app.e2ee_is_cipher(to_jsonb(t.%I))', c.column_name), ' or ')
      into v_any from public.e2ee_encrypted_columns c where c.table_name = t;
    execute format('select count(*) from public.%I t where t.firm_id = $1 and (%s)', t, v_any)
      into v_n using v_firm;
    v_total := v_total + v_n;
  end loop;
  return v_total;
end;
$$;

-- ── Migration writer (securing a firm, cron leftovers) ─────────────────
-- [p_rows]: [{"id", "updated_at_was", "cols": {column: ciphertext},
-- "search_tokens": [..]}]. Skips a row saved since it was read (other
-- updated_at), never replaces ciphertext, accepts only ciphertext of
-- registered columns. Admin only, firm migrating or on.

drop function if exists public.e2ee_migrate_rows(text, jsonb);
create function public.e2ee_migrate_rows(p_table text, p_rows jsonb)
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_firm uuid := app.my_firm();
  v_sets text;
  v_has_updated_at boolean;
  v_sql text;
  v_done integer := 0;
  v_n integer;
  r jsonb;
  kv record;
begin
  if v_firm is null or not app.is_admin() then
    raise exception 'Only a firm admin can encrypt the firm data.' using errcode = '42501';
  end if;
  if coalesce((select f.e2ee_state from public.firms f where f.id = v_firm), 'off')
       not in ('migrating', 'on') then
    raise exception 'Encryption is not being set up for this firm.' using errcode = 'P0001';
  end if;
  select string_agg(
           format('%1$I = case when $2 ? %1$L and not app.e2ee_is_cipher(to_jsonb(t.%1$I)) then %2$s else t.%1$I end',
                  c.column_name,
                  case when i.data_type = 'jsonb' then format('$2 -> %L', c.column_name)
                       else format('$2 ->> %L', c.column_name) end),
           ', ' order by c.column_name)
    into v_sets
    from public.e2ee_encrypted_columns c
    join information_schema.columns i
      on i.table_schema = 'public' and i.table_name = c.table_name
     and i.column_name = c.column_name
   where c.table_name = p_table;
  if v_sets is null then
    raise exception 'e2ee_migrate_rows: % is not encrypted', p_table using errcode = '22023';
  end if;
  if p_table = 'cases' then
    v_sets := v_sets || ', search_tokens = case when $3 is null then t.search_tokens else
      (select coalesce(array_agg(x), ''{}'') from jsonb_array_elements_text($3) x) end';
  end if;
  v_has_updated_at := exists (select 1 from information_schema.columns
    where table_schema = 'public' and table_name = p_table and column_name = 'updated_at');
  v_sql := format(
    'update public.%I t set %s
      where t.id = ($1)::uuid and t.firm_id = $4 %s',
    p_table, v_sets,
    case when v_has_updated_at
         then 'and t.updated_at is not distinct from ($5)::timestamptz' else '' end);

  for r in select * from jsonb_array_elements(coalesce(p_rows, '[]'::jsonb)) loop
    if r ->> 'id' is null or jsonb_typeof(r -> 'cols') is distinct from 'object' then
      raise exception 'e2ee_migrate_rows: row without id or cols' using errcode = '22023';
    end if;
    for kv in select * from jsonb_each(r -> 'cols') loop
      if not exists (select 1 from public.e2ee_encrypted_columns c
                     where c.table_name = p_table and c.column_name = kv.key) then
        raise exception 'e2ee_migrate_rows: %.% is not encrypted', p_table, kv.key using errcode = '22023';
      end if;
      if not app.e2ee_is_cipher(kv.value) then
        raise exception 'e2ee_migrate_rows: %.% is not ciphertext', p_table, kv.key using errcode = '22023';
      end if;
    end loop;
    execute v_sql
    using r ->> 'id', r -> 'cols',
          case when jsonb_typeof(r -> 'search_tokens') = 'array' then r -> 'search_tokens' end,
          v_firm, r ->> 'updated_at_was';
    get diagnostics v_n = row_count;
    v_done := v_done + v_n;
  end loop;
  return v_done;
end;
$$;
revoke all on function public.e2ee_migrate_rows(text, jsonb) from public, anon;
grant execute on function public.e2ee_migrate_rows(text, jsonb) to authenticated;

-- ── Old wording ────────────────────────────────────────────────────────

create or replace function public.e2ee_create_firm_key(p_key_version integer, p_sealed_for_me text, p_recovery_wrapped text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_firm uuid := app.my_firm();
  v_current integer;
begin
  if v_firm is null or not app.is_admin() then
    raise exception 'Only a firm admin can create the encryption key.'
      using errcode = '42501';
  end if;
  if not exists (select 1 from public.e2ee_user_keys k where k.user_id = auth.uid()) then
    raise exception 'Sign in again to set up your encryption keys first.' using errcode = 'P0001';
  end if;
  select f.e2ee_key_version into v_current
    from public.firms f where f.id = v_firm for update;
  if p_key_version is distinct from coalesce(v_current, 0) + 1 then
    raise exception 'e2ee_key_exists' using errcode = 'P0001';
  end if;

  insert into public.e2ee_firm_keys (firm_id, key_version, created_by)
    values (v_firm, p_key_version, auth.uid());
  insert into public.e2ee_key_shares (firm_id, key_version, user_id, sealed_key, granted_by)
    values (v_firm, p_key_version, auth.uid(), p_sealed_for_me, auth.uid());
  insert into public.e2ee_recovery (firm_id, key_version, wrapped_key, created_by)
    values (v_firm, p_key_version, p_recovery_wrapped, auth.uid());

  perform set_config('avdok.e2ee_internal', 'on', true);
  update public.firms set e2ee_key_version = p_key_version where id = v_firm;
  perform set_config('avdok.e2ee_internal', '', true);
end;
$function$

;

-- ── Drop format 1 and unused functions ─────────────────────────────────

drop function if exists public.e2ee_firm_legacy_rows();
drop function if exists public.e2ee_notify_waiting();

do $$
declare t text;
begin
  for t in select distinct table_name from public.e2ee_encrypted_columns loop
    execute format('alter table public.%I drop column if exists enc', t);
  end loop;
end $$;

notify pgrst, 'reload schema';
