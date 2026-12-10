-- Multi-parent hierarchy.
--
-- Two trees become many-parent graphs:
--   * designation.reports_to  uuid -> uuid[]  (a designation reports to one
--     or more designations; drives approvals and the E2EE login approvers)
--   * users.assigned_to       uuid -> uuid[]  (an employee reports to one or
--     more employees; drives "my team" visibility in the app)
--
-- Existing data is kept: every single value becomes a one-element array,
-- NULL becomes '{}'. (Some users.assigned_to values point at employee rows
-- that were hard-deleted; they are carried over unchanged.)
--
-- Integrity (an FK cannot cover an array):
--   * BEFORE trigger normalises the array: no NULL elements, no self
--     reference, no duplicates, never NULL.
--   * DEFERRED constraint trigger checks, at commit, that every parent
--     exists in the same firm (or is a global designation) and that the row
--     is not its own ancestor. Deferred, so one apply_sync_batch may re-wire
--     several rows (insert a manager and move people under it) and only the
--     final state is checked.

-- ─── designation.reports_to ────────────────────────────────────────────
alter table public.designation drop constraint if exists designation_reports_to_fkey;

alter table public.designation
  alter column reports_to type uuid[]
  using case when reports_to is null then '{}'::uuid[] else array[reports_to] end;

alter table public.designation
  alter column reports_to set default '{}'::uuid[],
  alter column reports_to set not null;

-- ─── users.assigned_to ─────────────────────────────────────────────────
alter table public.users
  alter column assigned_to type uuid[]
  using case when assigned_to is null then '{}'::uuid[] else array[assigned_to] end;

alter table public.users
  alter column assigned_to set default '{}'::uuid[],
  alter column assigned_to set not null;

-- ─── normalisation ─────────────────────────────────────────────────────
create or replace function app.normalize_parent_ids(p_ids uuid[], p_self uuid)
returns uuid[]
language sql
immutable
set search_path = public, pg_temp
as $$
  select coalesce(array_agg(x order by first_pos), '{}'::uuid[])
  from (
    select x, min(pos) as first_pos
    from unnest(coalesce(p_ids, '{}'::uuid[])) with ordinality as t(x, pos)
    where x is not null and x is distinct from p_self
    group by x
  ) s;
$$;

create or replace function app.designation_normalize_reports_to()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  new.reports_to := app.normalize_parent_ids(new.reports_to, new.id);
  return new;
end;
$$;

drop trigger if exists designation_normalize_reports_to on public.designation;
create trigger designation_normalize_reports_to
  before insert or update of reports_to on public.designation
  for each row execute function app.designation_normalize_reports_to();

create or replace function app.users_normalize_assigned_to()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  new.assigned_to := app.normalize_parent_ids(new.assigned_to, new.id);
  return new;
end;
$$;

drop trigger if exists users_normalize_assigned_to on public.users;
create trigger users_normalize_assigned_to
  before insert or update of assigned_to on public.users
  for each row execute function app.users_normalize_assigned_to();

-- ─── validation (deferred to commit) ───────────────────────────────────
create or replace function app.designation_check_reports_to()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  r public.designation%rowtype;
  v_bad uuid;
begin
  -- Re-read: the row may have changed again later in the transaction.
  select * into r from public.designation where id = new.id;
  if not found or cardinality(r.reports_to) = 0 then
    return null;
  end if;

  -- Only parents added by this change are checked: rows that already point
  -- at a since-removed designation stay editable.
  select p into v_bad
  from unnest(r.reports_to) p
  where (tg_op = 'INSERT' or p <> all(coalesce(old.reports_to, '{}'::uuid[])))
    and not exists (
    select 1 from public.designation d
    where d.id = p
      and (d.firm_id is not distinct from r.firm_id
           or coalesce(d.show_to_all, false)
           or d.firm_id is null)
  )
  limit 1;
  if v_bad is not null then
    raise exception 'designation %: reports_to % is not a designation of this firm', r.id, v_bad
      using errcode = '23503';
  end if;

  if exists (
    with recursive up(id) as (
      select p from unnest(r.reports_to) p
      union
      select p from public.designation d
      join up on d.id = up.id
      cross join lateral unnest(d.reports_to) p
    )
    select 1 from up where up.id = r.id
  ) then
    raise exception 'designation %: reports_to would make a loop in the hierarchy', r.id
      using errcode = '23514';
  end if;

  return null;
end;
$$;

drop trigger if exists designation_check_reports_to on public.designation;
create constraint trigger designation_check_reports_to
  after insert or update of reports_to on public.designation
  deferrable initially deferred
  for each row execute function app.designation_check_reports_to();

create or replace function app.users_check_assigned_to()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  r public.users%rowtype;
  v_bad uuid;
begin
  select * into r from public.users where id = new.id;
  if not found or cardinality(r.assigned_to) = 0 then
    return null;
  end if;

  -- Only managers added by this change are checked: employees whose old
  -- manager row was hard-deleted stay editable.
  select p into v_bad
  from unnest(r.assigned_to) p
  where (tg_op = 'INSERT' or p <> all(coalesce(old.assigned_to, '{}'::uuid[])))
    and not exists (
    select 1 from public.users u
    where u.id = p and u.firm_id is not distinct from r.firm_id
  )
  limit 1;
  if v_bad is not null then
    raise exception 'user %: assigned_to % is not an employee of this firm', r.id, v_bad
      using errcode = '23503';
  end if;

  if exists (
    with recursive up(id) as (
      select p from unnest(r.assigned_to) p
      union
      select p from public.users u
      join up on u.id = up.id
      cross join lateral unnest(u.assigned_to) p
    )
    select 1 from up where up.id = r.id
  ) then
    raise exception 'user %: assigned_to would make a loop in the reporting chain', r.id
      using errcode = '23514';
  end if;

  return null;
end;
$$;

drop trigger if exists users_check_assigned_to on public.users;
create constraint trigger users_check_assigned_to
  after insert or update of assigned_to on public.users
  deferrable initially deferred
  for each row execute function app.users_check_assigned_to();

revoke all on function app.normalize_parent_ids(uuid[], uuid) from public;
revoke all on function app.designation_check_reports_to() from public;
revoke all on function app.users_check_assigned_to() from public;

-- ─── E2EE login approvers: walk every parent ───────────────────────────
create or replace function app.e2ee_can_approve(p_approver uuid, p_member uuid)
 returns boolean
 language plpgsql
 stable security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare
  a public.users%rowtype;
  m public.users%rowtype;
begin
  if p_approver is null or p_member is null or p_approver = p_member then
    return false;
  end if;
  select * into a from public.users
  where user_id = p_approver
    and not coalesce(row_deleted, false) and not coalesce(terminated, false)
  order by created_at limit 1;
  if not found or a.firm_id is null then return false; end if;
  select * into m from public.users
  where user_id = p_member
    and not coalesce(row_deleted, false) and not coalesce(terminated, false)
  order by created_at limit 1;
  if not found or m.firm_id is distinct from a.firm_id then return false; end if;

  -- Admins approve anyone of their firm.
  if coalesce(a.admin, false) or coalesce(a.admin_advocate, false)
     or a.designation_id is null then
    return true;
  end if;
  -- Admins are approved by admins only.
  if coalesce(m.admin, false) or coalesce(m.admin_advocate, false)
     or m.designation_id is null then
    return false;
  end if;
  if not app.e2ee_can_approve_logins(p_approver) then
    return false;
  end if;

  -- The approver's designation is above the member's (any level up, through
  -- any of the parents). UNION (not UNION ALL) stops at a cycle.
  return exists (
    with recursive up(id) as (
      select p from public.designation d
      cross join lateral unnest(d.reports_to) p
      where d.id = m.designation_id
      union
      select p from public.designation d
      join up on d.id = up.id
      cross join lateral unnest(d.reports_to) p
    )
    select 1 from up where up.id = a.designation_id
  ) and a.designation_id is distinct from m.designation_id;
end;
$function$;

