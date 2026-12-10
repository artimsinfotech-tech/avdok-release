-- Partial (scoped) sync.
--
-- A device no longer downloads every row of the large, ever-growing tables
-- (cases, hearings, tasks and their assignments, appointments, attendance).
-- It downloads the rows "in scope" (open, recent, or linked to something that
-- is) and fetches anything else on demand. These functions are the single
-- definition of that scope; the app never re-implements the rules.
--
-- The accounting tables (invoice, receipt_payment, expenses) stay complete on
-- every device: ledgers, reports, balances and invoice numbering need all of
-- them, and they are small next to cases and hearings.
--
-- Windows (Asia/Kolkata calendar), each with one extra day of margin:
--   activity   : last 180 days, plus every future date
--   attendance : from the 1st of the month two months ago
-- Every scope also includes rows updated inside its window, so anything that
-- changes today is in scope: realtime events and incremental pulls never
-- deliver a row the scope would reject.
--
-- All functions are SECURITY INVOKER: RLS still decides what the caller may
-- see, exactly as for a direct table query.

create or replace function public.sync_scope_bounds()
returns table (activity_from timestamptz, attendance_from date)
language sql
stable
security invoker
set search_path = public
as $$
  -- Each bound is one day more generous than the rule the app relies on
  -- (SyncOnDemand treats a period as already complete only inside the strict
  -- window): dates saved at UTC midnight and at India midnight, and a device
  -- clock that is a little off, then all still fall inside the scope.
  select
    now() - interval '181 days',
    ((date_trunc('month', (now() at time zone 'Asia/Kolkata')::date)
       - interval '2 months' - interval '1 day')::date);
$$;

-- The scope rule of [p_table] as a WHERE fragment over alias `t`, with
-- parameters $1 firm id, $2 activity_from, $3 attendance_from.
-- Internal: used by sync_scope_ids and sync_scoped_rows, so both always apply
-- the same rule.
create or replace function public._sync_scope_where(p_table text)
returns text
language plpgsql
immutable
set search_path = public
as $$
declare
  -- Each rule is written over a placeholder alias (`@H.`, `@T.`, `@R.`,
  -- `@C.`) that is swapped for the real alias where the rule is used.
  -- An assignment that is open or changed recently, alias `a`.
  c_assignment_open constant text :=
    '(coalesce(a.pending, false) or not coalesce(a.submitted, false)
      or coalesce(a.redo, false) or a.updated_at >= $2)';
  -- A hearing in scope by date.
  c_hearing constant text := '(@H.date >= $2 or @H.updated_at >= $2)';
  c_task text;
  c_case text;
begin
  -- A task in scope: open, due or changed recently, or with an open or
  -- recently changed assignment.
  c_task := '(coalesce(@T.pending, false) or @T.due_date >= $2 or @T.updated_at >= $2
      or exists (select 1 from public.assigned_task a
                 where a.task_id = @T.id and a.firm_id = $1
                   and not coalesce(a.row_deleted, false) and '
    || c_assignment_open || '))';
  -- A case in scope: changed recently, or with an in-scope hearing or task.
  c_case := '(@C.updated_at >= $2
      or exists (select 1 from public.hearing_date h
                 where h.case_id = @C.id and h.firm_id = $1
                   and not coalesce(h.row_deleted, false) and '
    || replace(c_hearing, '@H.', 'h.') || ')
      or exists (select 1 from public.tasks tk
                 where tk.case_id = @C.id and tk.firm_id = $1
                   and not coalesce(tk.row_deleted, false) and '
    || replace(c_task, '@T.', 'tk.') || '))';

  return case p_table
    when 'hearing_date' then
      -- Recent and future hearings, plus the WHOLE hearing history of every
      -- in-scope case: a case's latest hearing (shown on its card, and behind
      -- "No next date") must never be missing because it is old.
      '(' || replace(c_hearing, '@H.', 't.')
      || ' or exists (select 1 from public.cases c
                      where c.id = t.case_id and c.firm_id = $1
                        and not coalesce(c.row_deleted, false) and '
      || replace(c_case, '@C.', 'c.') || '))'
    when 'appointments' then
      '(t.appointment_date >= $2 or t.updated_at >= $2)'
    when 'tasks' then
      replace(c_task, '@T.', 't.')
    when 'assigned_task' then
      -- Every assignment of an in-scope task: a task is never shown with
      -- part of its assignees missing.
      'exists (select 1 from public.tasks tk
               where tk.id = t.task_id and tk.firm_id = $1
                 and not coalesce(tk.row_deleted, false) and '
      || replace(c_task, '@T.', 'tk.') || ')'
    when 'cases' then
      -- Recent cases plus every case an in-scope hearing or task points at:
      -- a hearing or task is never shown without its case.
      replace(c_case, '@C.', 't.')
    when 'attendance' then
      '(t.date >= $3 or t.updated_at >= $3)'
    else null
  end;
end;
$$;

-- Ids (as text) of the caller's firm rows of [p_table] that are in scope.
create or replace function public.sync_scope_ids(p_table text)
returns setof text
language plpgsql
stable
security invoker
set search_path = public
as $$
declare
  v_firm uuid := app.my_firm();
  v_where text := public._sync_scope_where(p_table);
  b record;
begin
  if v_where is null then
    raise exception 'sync_scope_ids: % is not a scoped table', p_table
      using errcode = '22023';
  end if;
  if v_firm is null then
    return;
  end if;
  select * into b from public.sync_scope_bounds();
  return query execute format(
    'select t.id::text from public.%I t
      where t.firm_id = $1 and not coalesce(t.row_deleted, false) and %s',
    p_table, v_where)
  using v_firm, b.activity_from, b.attendance_from;
end;
$$;

-- One page of in-scope rows of [p_table], ordered by id, after the row whose
-- id is [p_after] (null for the first page). Rows are shaped exactly like a
-- PostgREST `select *` row.
create or replace function public.sync_scoped_rows(
  p_table text,
  p_after uuid default null,
  p_limit int default 1000
)
returns setof jsonb
language plpgsql
stable
security invoker
set search_path = public
as $$
declare
  v_firm uuid := app.my_firm();
  v_where text := public._sync_scope_where(p_table);
  v_limit int := least(greatest(coalesce(p_limit, 1000), 1), 1000);
  b record;
begin
  if v_where is null then
    raise exception 'sync_scoped_rows: % is not a scoped table', p_table
      using errcode = '22023';
  end if;
  if v_firm is null then
    return;
  end if;
  select * into b from public.sync_scope_bounds();
  return query execute format(
    'select to_jsonb(t) from public.%I t
      where t.firm_id = $1 and not coalesce(t.row_deleted, false)
        and ($4::uuid is null or t.id > $4::uuid)
        and %s
      order by t.id
      limit $5',
    p_table, v_where)
  using v_firm, b.activity_from, b.attendance_from, p_after, v_limit;
end;
$$;

-- Exact number of live rows for plan limits and totals, which must not be
-- computed from a partial local copy. [p_from]/[p_to] (to exclusive) filter
-- on the table's date column when given.
create or replace function public.sync_count(
  p_table text,
  p_from timestamptz default null,
  p_to timestamptz default null
)
returns bigint
language plpgsql
stable
security invoker
set search_path = public
as $$
declare
  v_firm uuid := app.my_firm();
  v_date_col text;
  v_count bigint;
begin
  if v_firm is null then
    return 0;
  end if;
  v_date_col := case p_table
    when 'cases' then 'created_at'
    when 'invoice' then 'invoice_date'
    when 'expenses' then 'date'
    when 'receipt_payment' then 'payment_date'
    when 'hearing_date' then 'date'
    when 'appointments' then 'appointment_date'
    when 'tasks' then 'created_at'
    when 'attendance' then 'date'
    else null end;
  if v_date_col is null then
    raise exception 'sync_count: % is not supported', p_table
      using errcode = '22023';
  end if;
  execute format(
    'select count(*) from public.%I t
      where t.firm_id = $1 and not coalesce(t.row_deleted, false)
        and ($2::timestamptz is null or t.%I >= $2)
        and ($3::timestamptz is null or t.%I < $3)',
    p_table, v_date_col, v_date_col)
  into v_count
  using v_firm, p_from, p_to;
  return v_count;
end;
$$;

-- Case statistics for the Cases screens, which must show the firm's real
-- totals although only part of the cases is on the device. [p_advocate_ids]
-- narrows to cases where one of these users is the applicant's or the
-- respondent's advocate (an employee who may only see their own and their
-- team's cases); null counts every case the caller can read.
create or replace function public.case_counts(p_advocate_ids uuid[] default null)
returns table (total bigint, ongoing bigint, closed bigint)
language sql
stable
security invoker
set search_path = public
as $$
  select count(*),
         count(*) filter (where c.case_status is distinct from 'Closed'),
         count(*) filter (where c.case_status = 'Closed')
  from public.cases c
  where c.firm_id = app.my_firm()
    and not coalesce(c.row_deleted, false)
    and (p_advocate_ids is null
         or c.applicant_advocate_id = any (p_advocate_ids)
         or c.respondent_advocate_id = any (p_advocate_ids));
$$;

-- Ongoing cases with no hearing today or later (India calendar): the
-- "No next date" filter and the dashboard card. Same rule as the app's
-- caseIdsNeedingNextDate.
create or replace function public.case_ids_needing_next_date(
  p_advocate_ids uuid[] default null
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
    and c.case_status is distinct from 'Closed'
    and (p_advocate_ids is null
         or c.applicant_advocate_id = any (p_advocate_ids)
         or c.respondent_advocate_id = any (p_advocate_ids))
    and not exists (
      select 1 from public.hearing_date h
      where h.case_id = c.id
        and not coalesce(h.row_deleted, false)
        and h.date is not null
        and (h.date at time zone 'Asia/Kolkata')::date
            >= (now() at time zone 'Asia/Kolkata')::date);
$$;

-- Cases whose number, CNR, diary number, party names or client names
-- contain [p_query] (case-insensitive), newest first. The app then filters
-- the returned cases with its own rules, so this may match a little more.
create or replace function public.search_case_ids(
  p_query text,
  p_limit int default 100
)
returns setof uuid
language sql
stable
security invoker
set search_path = public
as $$
  with q as (
    select '%' || replace(replace(replace(btrim(coalesce(p_query, '')),
             '\', '\\'), '%', '\%'), '_', '\_') || '%' as pattern
  )
  select c.id
  from public.cases c, q
  where c.firm_id = app.my_firm()
    and not coalesce(c.row_deleted, false)
    and length(btrim(coalesce(p_query, ''))) > 0
    and (c.case_number ilike q.pattern
         or c.cnr_number ilike q.pattern
         or c.diary_no ilike q.pattern
         or c.applicant_name ilike q.pattern
         or c.respondent_name ilike q.pattern
         or exists (select 1 from public.clients cl
                    where cl.id in (c.applicant_client_id, c.respondent_client_id)
                      and cl.name ilike q.pattern))
  order by c.created_at desc
  limit least(greatest(coalesce(p_limit, 100), 1), 500);
$$;

revoke all on function public.sync_scope_bounds() from public, anon;
revoke all on function public.sync_scope_ids(text) from public, anon;
revoke all on function public.sync_scoped_rows(text, uuid, int) from public, anon;
revoke all on function public._sync_scope_where(text) from public, anon;
revoke all on function public.case_counts(uuid[]) from public, anon;
revoke all on function public.case_ids_needing_next_date(uuid[]) from public, anon;
revoke all on function public.search_case_ids(text, int) from public, anon;
revoke all on function public.sync_count(text, timestamptz, timestamptz) from public, anon;
grant execute on function public.sync_scope_bounds() to authenticated;
grant execute on function public.sync_scope_ids(text) to authenticated;
grant execute on function public.sync_scoped_rows(text, uuid, int) to authenticated;
grant execute on function public._sync_scope_where(text) to authenticated;
grant execute on function public.case_counts(uuid[]) to authenticated;
grant execute on function public.case_ids_needing_next_date(uuid[]) to authenticated;
grant execute on function public.search_case_ids(text, int) to authenticated;
grant execute on function public.sync_count(text, timestamptz, timestamptz) to authenticated;

-- Date columns the scope and on-demand fetches filter on.
create index if not exists hearing_date_firm_date_idx on public.hearing_date (firm_id, date);
create index if not exists hearing_date_case_idx on public.hearing_date (case_id);
create index if not exists appointments_firm_date_idx on public.appointments (firm_id, appointment_date);
create index if not exists tasks_firm_due_idx on public.tasks (firm_id, due_date);
create index if not exists tasks_case_idx on public.tasks (case_id);
create index if not exists assigned_task_task_idx on public.assigned_task (task_id);
create index if not exists attendance_firm_date_idx on public.attendance (firm_id, date);
create index if not exists cases_firm_created_idx on public.cases (firm_id, created_at desc);
-- Keyset paging of one firm's rows in id order.
create index if not exists cases_firm_id_id_idx on public.cases (firm_id, id);
create index if not exists hearing_date_firm_id_id_idx on public.hearing_date (firm_id, id);
create index if not exists tasks_firm_id_id_idx on public.tasks (firm_id, id);
create index if not exists assigned_task_firm_id_id_idx on public.assigned_task (firm_id, id);
create index if not exists appointments_firm_id_id_idx on public.appointments (firm_id, id);
create index if not exists attendance_firm_id_id_idx on public.attendance (firm_id, id);
