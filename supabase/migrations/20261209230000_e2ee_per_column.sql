-- End-to-end encryption, format 2: every encrypted column holds its own
-- ciphertext (owner's decision, 2026-12-09). See docs/e2ee/DESIGN.md §4.
--
-- Format 1 kept all encrypted columns of a row in ONE `enc` value, so a
-- save re-encrypted the whole row from the saving device's copy and could
-- bring back a field another member had just changed. Format 2:
--
--   column value = 'e2.<key version>.<base64url(nonce ‖ ciphertext ‖ tag)>'
--   (jsonb columns hold it as a JSON string). The plaintext is the JSON of
--   the one value; the AAD binds it to table, row, column, firm and key
--   version, so a value moved to another column / row / firm does not
--   decrypt. A cleared field is an encrypted JSON null.
--
-- Rows still in format 1 (`enc` set) keep working: the app reads both, and
-- an admin converts them with "Update encryption" (e2ee_migrate_rows, now
-- also allowed while the firm is 'on'). App users can no longer WRITE
-- `enc`: an old app version gets "Please update Avdok".
--
-- The four non-text encrypted columns become jsonb (not text) so that
-- plaintext firms read exactly the same JSON values as before (numbers stay
-- numbers, timestamps the same ISO strings) and old app versions there keep
-- working. Nothing on the server computes with them (checked: no function,
-- view or trigger reads them); the recurring-expense cron, the only server
-- writer of expence_amount, is updated below.

-- ── Ciphertext test ────────────────────────────────────────────────────

create or replace function app.e2ee_is_cipher(p_value jsonb)
returns boolean
language sql
immutable
parallel safe
set search_path = pg_catalog
as $$
  select coalesce(jsonb_typeof(p_value) = 'string'
         and (p_value #>> '{}') ~ '^e2\.[0-9]+\.[A-Za-z0-9_-]{38,}$', false);
$$;
revoke all on function app.e2ee_is_cipher(jsonb) from public, anon;
grant execute on function app.e2ee_is_cipher(jsonb) to authenticated, service_role;

-- ── Column types ───────────────────────────────────────────────────────

do $$
begin
  if (select data_type from information_schema.columns where table_schema = 'public'
      and table_name = 'cases' and column_name = 'case_filling_date') <> 'jsonb' then
    alter table public.cases
      alter column case_filling_date type jsonb using to_jsonb(case_filling_date),
      alter column decision_date type jsonb using to_jsonb(decision_date);
  end if;
  if (select data_type from information_schema.columns where table_schema = 'public'
      and table_name = 'invoice' and column_name = 'tds_percentage') <> 'jsonb' then
    alter table public.invoice
      alter column tds_percentage type jsonb using to_jsonb(tds_percentage);
  end if;
  if (select data_type from information_schema.columns where table_schema = 'public'
      and table_name = 'expenses' and column_name = 'expence_amount') <> 'jsonb' then
    alter table public.expenses
      alter column expence_amount type jsonb using to_jsonb(expence_amount);
  end if;
end $$;

-- The recurring-expense cron inserts a numeric into expence_amount: there
-- is no assignment cast numeric → jsonb, so wrap it.
do $$
declare
  v_id bigint;
  v_cmd text;
  v_new text;
begin
  select jobid, command into v_id, v_cmd from cron.job where jobname = 'Recuring Expence';
  if v_id is null or v_cmd like '%to_jsonb(reh.recuring_amount)%' then
    return;
  end if;
  v_new := regexp_replace(v_cmd,
    'reh\.recuring_name,(\s*)reh\.recuring_amount,',
    'reh.recuring_name,\1to_jsonb(reh.recuring_amount),');
  if v_new = v_cmd then
    raise exception 'Recuring Expence cron: the expence_amount value was not found';
  end if;
  perform cron.alter_job(v_id, command := v_new);
end $$;

-- ── Guard ──────────────────────────────────────────────────────────────
-- In a firm that is migrating or on, an app user's insert / update may set
-- an encrypted column only to ciphertext (or null, or an empty JSON
-- list/object), and may not write `enc` (format 1, old app versions).
-- Unchanged values (old plaintext of a row not migrated yet) pass. Server
-- jobs (no signed-in user) are trusted, as before.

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
  if auth.uid() is null
     and coalesce(auth.role(), '') not in ('anon', 'authenticated') then
    return new;
  end if;
  v_new := to_jsonb(new);
  v_old := case when tg_op = 'UPDATE' then to_jsonb(old) else '{}'::jsonb end;
  if coalesce(jsonb_typeof(v_new -> 'enc'), 'null') <> 'null'
     and (v_new -> 'enc') is distinct from (v_old -> 'enc') then
    raise exception 'e2ee_update_required: Please update Avdok to save this (%.% uses the old encryption format).',
      tg_table_name, 'enc'
      using errcode = 'P0001';
  end if;
  for v_col in
    select c.column_name from public.e2ee_encrypted_columns c
    where c.table_name = tg_table_name
  loop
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

-- ── What still needs migrating ─────────────────────────────────────────
-- A row needs migrating when it is in format 1 (`enc` set) or holds
-- plaintext in an encrypted column (a firm being secured, or a row the
-- recurring-expense cron wrote). Empty values and ciphertext are done.

create or replace function public._e2ee_pending_where(p_table text)
returns text
language sql
stable
set search_path = public
as $$
  select '(t.enc is not null' || coalesce(string_agg(
           format(' or (coalesce(jsonb_typeof(to_jsonb(t.%1$I)), ''null'') <> ''null'''
                  ' and to_jsonb(t.%1$I) not in (''[]''::jsonb, ''{}''::jsonb)'
                  ' and not app.e2ee_is_cipher(to_jsonb(t.%1$I)))',
                  c.column_name), '' order by c.column_name), '')
         || ')'
  from public.e2ee_encrypted_columns c
  where c.table_name = p_table;
$$;

-- Rows of the caller's firm still in format 1 (the "Update encryption"
-- prompt). Plaintext rows the cron wrote are not counted: the admin's app
-- encrypts those quietly.
create or replace function public.e2ee_firm_legacy_rows()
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
    execute format('select count(*) from public.%I t where t.firm_id = $1 and t.enc is not null', t)
      into v_n using v_firm;
    v_total := v_total + v_n;
  end loop;
  return v_total;
end;
$$;
revoke all on function public.e2ee_firm_legacy_rows() from public, anon;
grant execute on function public.e2ee_firm_legacy_rows() to authenticated;

-- Rows of the caller's firm that carry encrypted data (either format).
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
    execute format('select count(*) from public.%I t where t.firm_id = $1 and (t.enc is not null or %s)', t, v_any)
      into v_n using v_firm;
    v_total := v_total + v_n;
  end loop;
  return v_total;
end;
$$;

-- ── Migration writer ───────────────────────────────────────────────────
-- [p_rows]: [{"id", "enc_was", "updated_at_was", "cols": {column:
-- ciphertext}, "search_tokens": [..]}]. Per row, only when it is unchanged
-- since the app read it (same `enc` and `updated_at`; a row saved meanwhile
-- is left for the next pass): each column in "cols" gets its ciphertext
-- unless it already holds ciphertext, `enc` is emptied, the case's tokens
-- set. Every value must be ciphertext of a registered column. Admin only,
-- firm migrating (securing) or on (format-1 upgrade, cron leftovers).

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
    'update public.%I t set enc = null, %s
      where t.id = ($1)::uuid and t.firm_id = $4
        and t.enc is not distinct from $5 %s',
    p_table, v_sets,
    case when v_has_updated_at
         then 'and t.updated_at is not distinct from ($6)::timestamptz' else '' end);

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
          v_firm, r ->> 'enc_was', r ->> 'updated_at_was';
    get diagnostics v_n = row_count;
    v_done := v_done + v_n;
  end loop;
  return v_done;
end;
$$;
revoke all on function public.e2ee_migrate_rows(text, jsonb) from public, anon;
grant execute on function public.e2ee_migrate_rows(text, jsonb) to authenticated;

notify pgrst, 'reload schema';
