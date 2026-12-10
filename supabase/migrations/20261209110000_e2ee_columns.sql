-- End-to-end encryption, part 2: encrypted columns and the server functions
-- that must know about them. See docs/e2ee/DESIGN.md §4 and §8.
--
-- Needs 20261209100000_e2ee_keys.sql. Firms whose e2ee_state is 'off'
-- (every firm until it migrates) behave exactly as before.

-- ── Registry: which columns are encrypted ──────────────────────────────
-- Must match lib/services/e2ee/e2ee_fields.dart (test/e2ee_fields_sql_test.dart
-- checks it).

create table if not exists public.e2ee_encrypted_columns (
  table_name text not null,
  column_name text not null,
  primary key (table_name, column_name)
);
alter table public.e2ee_encrypted_columns enable row level security;
drop policy if exists e2ee_encrypted_columns_read on public.e2ee_encrypted_columns;
create policy e2ee_encrypted_columns_read on public.e2ee_encrypted_columns
  for select to authenticated using (true);
revoke insert, update, delete on public.e2ee_encrypted_columns from anon, authenticated;

delete from public.e2ee_encrypted_columns;
insert into public.e2ee_encrypted_columns (table_name, column_name) values
  -- cases
  ('cases', 'state'), ('cases', 'district'), ('cases', 'case_filling_date'),
  ('cases', 'court'), ('cases', 'high_court'), ('cases', 'bench'),
  ('cases', 'tribunal'), ('cases', 'sub_bench'), ('cases', 'tribunal_location'),
  ('cases', 'court_complex'), ('cases', 'case_number'), ('cases', 'case_type'),
  ('cases', 'cnr_number'), ('cases', 'court_proceeding'), ('cases', 'decision_date'),
  ('cases', 'verdict'), ('cases', 'applicant_advocate_name'),
  ('cases', 'respondent_advocate_name'), ('cases', 'court_number'), ('cases', 'judge'),
  ('cases', 'case_filling_type'), ('cases', 'diary_no'), ('cases', 'applicant_name'),
  ('cases', 'respondent_name'), ('cases', 'applicant_address'),
  ('cases', 'respondent_address'), ('cases', 'applicant_contact_number'),
  ('cases', 'respondent_contact_number'), ('cases', 'applicant_advocate_logs'),
  ('cases', 'respondent_advocate_logs'), ('cases', 'police_station'),
  ('cases', 'investigation_officer'), ('cases', 'under_section'), ('cases', 'fir_number'),
  ('cases', 'investigation_officer_contact_number'),
  -- hearing_date
  ('hearing_date', 'summary'), ('hearing_date', 'hearing_mode'),
  -- tasks
  ('tasks', 'task_details'),
  -- assigned_task
  ('assigned_task', 'submission_message'), ('assigned_task', 'redo_reason'),
  ('assigned_task', 'logs'),
  -- invoice (grand_total, receipt_amount stay plaintext: client balance and
  -- receipt amounts are computed by the server)
  ('invoice', 'items'), ('invoice', 'tds_percentage'),
  ('invoice', 'bank_details'), ('invoice', 'file_number'),
  ('invoice', 'sourcing_person_name'), ('invoice', 'loan_account_number'),
  ('invoice', 'customer_phone_number'), ('invoice', 'sourcing_person_phone_number'),
  ('invoice', 'subject'),
  -- receipt_payment (payment_amount, per_invoice_payment stay plaintext)
  ('receipt_payment', 'summary'),
  -- expenses (payment_amount, credit_payment_history stay plaintext: the
  -- credit paid amount is computed by the server)
  ('expenses', 'expence_details'), ('expenses', 'expence_amount'),
  ('expenses', 'transaction_id'), ('expenses', 'upi_app'),
  -- (recurring_expense_header stays plaintext: the daily cron reads it)
  -- global_approval (denied_reason stays plaintext: written by the server)
  ('global_approval', 'description'), ('global_approval', 'new_data'),
  ('global_approval', 'old_data'),
  -- logs
  ('logs', 'description'), ('logs', 'error_message');

-- ── Helpers ────────────────────────────────────────────────────────────

-- Whether firm [p_firm] encrypts its data (state migrating or on).
create or replace function app.e2ee_firm_encrypted(p_firm uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select coalesce(
    (select f.e2ee_state <> 'off' from public.firms f where f.id = p_firm),
    false);
$$;
revoke all on function app.e2ee_firm_encrypted(uuid) from public, anon;
grant execute on function app.e2ee_firm_encrypted(uuid) to authenticated;

-- ── Columns ────────────────────────────────────────────────────────────

do $$
declare t text;
begin
  for t in select distinct table_name from public.e2ee_encrypted_columns loop
    execute format('alter table public.%I add column if not exists enc text', t);
  end loop;
end $$;

alter table public.cases add column if not exists search_tokens text[];
create index if not exists cases_search_tokens_gin
  on public.cases using gin (search_tokens);

-- ── Guard: no plaintext into an encrypted firm ─────────────────────────
-- Rejects an app user's insert, or update that SETS (changes to non-null)
-- an encrypted column of a firm that is migrating or on (an empty JSON
-- list/object is allowed: it says nothing). Old app versions get
-- "Please update Avdok". An update that leaves an old plaintext value
-- untouched (a row not migrated yet) is allowed. Named zz_ so it runs after
-- every other BEFORE trigger and sees their changes too.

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
  -- Server jobs (cron, triggers of other tables, service role) write as no
  -- signed-in user: they are trusted, e.g. the recurring-expense cron.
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
    -- An empty list/object carries nothing and is allowed: it is the
    -- default of assigned_task.logs and expenses.credit_payment_history (the
    -- latter NOT NULL). The real value is inside enc.
    if (v_new -> v_col) in ('[]'::jsonb, '{}'::jsonb) then
      continue;
    end if;
    if coalesce(jsonb_typeof(v_new -> v_col), 'null') <> 'null'
       and (v_new -> v_col) is distinct from (v_old -> v_col) then
      raise exception 'e2ee_plaintext_rejected: Please update Avdok to save this (%.% must be encrypted).',
        tg_table_name, v_col
        using errcode = 'P0001';
    end if;
  end loop;
  return new;
end;
$$;
revoke all on function public.e2ee_guard_plaintext() from public, anon, authenticated;

do $$
declare t text;
begin
  for t in select distinct table_name from public.e2ee_encrypted_columns loop
    execute format('drop trigger if exists zz_e2ee_guard_biu on public.%I', t);
    execute format(
      'create trigger zz_e2ee_guard_biu before insert or update on public.%I
         for each row execute function public.e2ee_guard_plaintext()', t);
  end loop;
end $$;

-- ── Server computations ────────────────────────────────────────────────
-- Unchanged: client balance, invoice receipt amounts, credit paid amounts,
-- the recurring-expense cron and every notification keep working as before,
-- because the columns they read stay plaintext (see the registry above).

-- ── Case search over tokens ────────────────────────────────────────────
-- Encrypted firms call this overload: no query text, only keyed tokens and
-- the ids of clients whose name matched on the device. No defaults, so
-- PostgREST never confuses it with search_case_ids(p_query, p_limit).

create or replace function public.search_case_ids(
  p_query text,
  p_limit int,
  p_tokens text[],
  p_client_ids uuid[]
)
returns setof uuid
language sql
stable
security invoker
set search_path = public
as $$
  select c.id
  from public.cases c
  where c.firm_id = app.my_firm()
    and not coalesce(c.row_deleted, false)
    and (
      (cardinality(p_tokens) > 0 and c.search_tokens @> p_tokens)
      or c.applicant_client_id = any (coalesce(p_client_ids, '{}'))
      or c.respondent_client_id = any (coalesce(p_client_ids, '{}'))
    )
  order by c.created_at desc
  limit least(greatest(coalesce(p_limit, 100), 1), 500);
$$;
revoke all on function public.search_case_ids(text, int, text[], uuid[]) from public, anon;
grant execute on function public.search_case_ids(text, int, text[], uuid[]) to authenticated;

-- ── Migration support ──────────────────────────────────────────────────

-- WHERE fragment (alias t) true for a row that still needs migrating: no
-- `enc`, or plaintext left in an encrypted column.
create or replace function public._e2ee_pending_where(p_table text)
returns text
language sql
stable
set search_path = public
as $$
  -- An empty JSON list/object counts as empty (see e2ee_guard_plaintext).
  select '(t.enc is null' || coalesce(string_agg(
           format(' or (t.%1$I is not null and to_jsonb(t.%1$I) not in (''[]''::jsonb, ''{}''::jsonb))',
                  c.column_name), '' order by c.column_name), '')
         || ')'
  from public.e2ee_encrypted_columns c
  where c.table_name = p_table;
$$;

-- One page (ordered by id, after [p_after]) of the caller's firm rows of
-- [p_table] that still need migrating. RLS applies.
create or replace function public.e2ee_rows_to_migrate(
  p_table text,
  p_after uuid default null,
  p_limit int default 200
)
returns setof jsonb
language plpgsql
stable
security invoker
set search_path = public
as $$
declare
  v_firm uuid := app.my_firm();
begin
  if not exists (select 1 from public.e2ee_encrypted_columns c where c.table_name = p_table) then
    raise exception 'e2ee_rows_to_migrate: % is not encrypted', p_table using errcode = '22023';
  end if;
  if v_firm is null then
    return;
  end if;
  return query execute format(
    'select to_jsonb(t) from public.%I t
      where t.firm_id = $1 and ($2::uuid is null or t.id > $2::uuid) and %s
      order by t.id limit $3',
    p_table, public._e2ee_pending_where(p_table))
  using v_firm, p_after, least(greatest(coalesce(p_limit, 200), 1), 500);
end;
$$;

-- Rows of the caller's firm (all encrypted tables, deleted ones included)
-- that still need migrating. Runs as owner: the count must not depend on
-- what the caller's RLS shows.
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
  return v_total;
end;
$$;

-- Rows of the caller's firm that carry `enc`.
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

revoke all on function public._e2ee_pending_where(text) from public, anon;
revoke all on function public.e2ee_rows_to_migrate(text, uuid, int) from public, anon;
revoke all on function public.e2ee_firm_unencrypted_rows() from public, anon;
revoke all on function public.e2ee_firm_encrypted_rows() from public, anon;
grant execute on function public._e2ee_pending_where(text) to authenticated;
grant execute on function public.e2ee_rows_to_migrate(text, uuid, int) to authenticated;
grant execute on function public.e2ee_firm_unencrypted_rows() to authenticated;
grant execute on function public.e2ee_firm_encrypted_rows() to authenticated;

-- Writes migrated rows of [p_table] for the caller's firm (admin, firm
-- migrating). [p_rows]: [{"id": .., "enc": .., "search_tokens": [..]}].
-- `enc` (and the search tokens) are only filled where the row has none yet:
-- a member who saved the row encrypted meanwhile wrote a newer value. Every
-- encrypted column is then emptied (NULL, or '[]' where NOT NULL). Runs as
-- owner because logs have no update policy; the checks below replace RLS.
create or replace function public.e2ee_migrate_rows(p_table text, p_rows jsonb)
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_firm uuid := app.my_firm();
  v_sets text;
  v_done integer := 0;
  v_n integer;
  r jsonb;
begin
  if v_firm is null or not app.is_admin() then
    raise exception 'Only a firm admin can encrypt the firm data.' using errcode = '42501';
  end if;
  if (select f.e2ee_state from public.firms f where f.id = v_firm) <> 'migrating' then
    raise exception 'Encryption is not being set up for this firm.' using errcode = 'P0001';
  end if;
  select string_agg(
           format('%I = %s', c.column_name,
                  case when i.is_nullable = 'NO' then '''[]''::jsonb' else 'null' end),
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
    v_sets := v_sets || ', search_tokens = case when t.enc is null then
      (select array_agg(x) from jsonb_array_elements_text($3) x) else t.search_tokens end';
  end if;
  for r in select * from jsonb_array_elements(coalesce(p_rows, '[]'::jsonb)) loop
    if r ->> 'enc' is null or r ->> 'id' is null then
      raise exception 'e2ee_migrate_rows: row without id or enc' using errcode = '22023';
    end if;
    execute format(
      'update public.%I t set enc = coalesce(t.enc, $2), %s
        where t.id = ($1)::uuid and t.firm_id = $4',
      p_table, v_sets)
    using r ->> 'id', r ->> 'enc', coalesce(r -> 'search_tokens', '[]'::jsonb), v_firm;
    get diagnostics v_n = row_count;
    v_done := v_done + v_n;
  end loop;
  return v_done;
end;
$$;
revoke all on function public.e2ee_migrate_rows(text, jsonb) from public, anon;
grant execute on function public.e2ee_migrate_rows(text, jsonb) to authenticated;
