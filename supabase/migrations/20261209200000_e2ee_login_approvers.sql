-- Login approval by chosen approvers (owner's decision, 2026-12-09).
--
-- * Permission "Login Approval" (tab id 'login_approval' in
--   permissions.manages_approval), per designation or per employee, off by
--   default. Admins can always approve.
-- * Who may approve whom: an admin approves any member; a member with the
--   permission approves the non-admin members BELOW them in the designation
--   tree (designation.reports_to: their manager's manager, and so on up).
--   Admins are approved by admins only.
-- * A waiting member picks ONE approver from that list; only that person is
--   told (push + email, edge function e2ee-approval-email). No broadcast to
--   every admin any more: the trigger that did it is dropped.
-- * e2ee_firm_members() also serves approvers (their scope only) and shows
--   who approved each member and whom a waiting member asked.
-- * Shares (the approval itself) may be written by admins, or by an
--   approver for a member they may approve.

-- ── Permission ──────────────────────────────────────────────────────────────

-- Resolved like app.can(): the employee's own permissions row replaces the
-- designation row; admins always.
create or replace function app.e2ee_can_approve_logins(p_uid uuid)
returns boolean
language plpgsql stable security definer
set search_path = public, pg_temp
as $$
declare
  u public.users%rowtype;
  r public.permissions%rowtype;
begin
  select * into u
  from public.users
  where user_id = p_uid
    and not coalesce(row_deleted, false)
    and not coalesce(terminated, false)
  order by created_at
  limit 1;
  if not found or u.firm_id is null then
    return false;
  end if;
  if coalesce(u.admin, false) or coalesce(u.admin_advocate, false)
     or u.designation_id is null then
    return true;
  end if;

  select p.* into r
  from public.permissions p
  where p.dsg_id = u.designation_id
    and not coalesce(p.row_deleted, false)
    and (p.emp_id is null or p.emp_id = p_uid)
  order by (p.emp_id is not null) desc,
           p.updated_at desc nulls last,
           p.created_at desc nulls last
  limit 1;
  if not found then
    return false;
  end if;
  return 'login_approval' = any (coalesce(r.manages_approval, '{}'));
end;
$$;

-- True when p_approver may approve p_member (both auth uids).
create or replace function app.e2ee_can_approve(p_approver uuid, p_member uuid)
returns boolean
language plpgsql stable security definer
set search_path = public, pg_temp
as $$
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

  -- The approver's designation is above the member's (any level up).
  -- UNION (not UNION ALL) stops at a cycle in reports_to.
  return exists (
    with recursive up(id) as (
      select d.reports_to from public.designation d
      where d.id = m.designation_id and d.reports_to is not null
      union
      select d.reports_to from public.designation d
      join up on d.id = up.id
      where d.reports_to is not null
    )
    select 1 from up where up.id = a.designation_id
  ) and a.designation_id is distinct from m.designation_id;
end;
$$;

-- The member holds the firm's current key (approved).
create or replace function app.e2ee_has_current_share(p_uid uuid)
returns boolean
language sql stable security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
    from public.users u
    join public.firms f on f.id = u.firm_id
    join public.e2ee_key_shares s
      on s.firm_id = u.firm_id and s.user_id = u.user_id
     and s.key_version = f.e2ee_key_version
    where u.user_id = p_uid
      and not coalesce(u.row_deleted, false)
  );
$$;

-- ── Requests ────────────────────────────────────────────────────────────────

-- The approver a waiting member chose, for the key they wait with. Written
-- by the edge function only (service role).
create table if not exists public.e2ee_approval_requests (
  user_id      uuid primary key references auth.users (id) on delete cascade,
  firm_id      uuid not null references public.firms (id) on delete cascade,
  public_key   text not null,
  approver_id  uuid not null references auth.users (id) on delete cascade,
  requested_at timestamptz not null default now()
);
alter table public.e2ee_approval_requests enable row level security;
-- No policies: clients read through the functions below.
revoke all on public.e2ee_approval_requests from anon, authenticated;

-- ── For the waiting member ──────────────────────────────────────────────────

-- Who the caller may ask: admins, and approvers above them, who are
-- approved themselves (an approver passes on the firm key they hold).
create or replace function public.e2ee_my_approvers()
returns table (user_id uuid, name text, email text, is_admin boolean)
language sql stable security definer
set search_path = public, pg_temp
as $$
  select distinct on (u.user_id)
         u.user_id, u.name, u.email,
         coalesce(u.admin, false) or coalesce(u.admin_advocate, false)
           or u.designation_id is null
  from public.users u
  where u.firm_id = app.my_firm()
    and u.user_id is not null
    and u.user_id <> auth.uid()
    and not coalesce(u.row_deleted, false)
    and not coalesce(u.terminated, false)
    and app.e2ee_can_approve(u.user_id, auth.uid())
    and app.e2ee_has_current_share(u.user_id)
  order by u.user_id, u.created_at;
$$;

-- The caller's current request (for their current key), if any.
create or replace function public.e2ee_my_approval_request()
returns table (approver_id uuid, approver_name text, requested_at timestamptz)
language sql stable security definer
set search_path = public, pg_temp
as $$
  select r.approver_id,
         (select a.name from public.users a
          where a.user_id = r.approver_id
            and not coalesce(a.row_deleted, false)
          order by a.created_at limit 1),
         r.requested_at
  from public.e2ee_approval_requests r
  join public.e2ee_user_keys k
    on k.user_id = r.user_id and k.public_key = r.public_key
  where r.user_id = auth.uid();
$$;

-- For the edge function (service role only): may p_approver be asked by
-- p_member now?
create or replace function public.e2ee_check_approver(p_member uuid, p_approver uuid)
returns boolean
language sql stable security definer
set search_path = public, pg_temp
as $$
  select app.e2ee_can_approve(p_approver, p_member)
     and app.e2ee_has_current_share(p_approver);
$$;
revoke all on function public.e2ee_check_approver(uuid, uuid) from public, anon, authenticated;
grant execute on function public.e2ee_check_approver(uuid, uuid) to service_role;

-- ── For admins and approvers ────────────────────────────────────────────────

drop function if exists public.e2ee_firm_members();
create function public.e2ee_firm_members()
returns table (
  member_id uuid, user_id uuid, name text, email text, is_admin boolean,
  public_key text, key_updated_at timestamptz, has_current_key boolean,
  approved_by uuid, approved_by_name text, approved_at timestamptz,
  requested_approver uuid, requested_approver_name text,
  requested_at timestamptz
)
language sql stable security definer
set search_path = public, pg_temp
as $$
  with me as (
    select app.is_admin() as admin, app.my_firm() as firm
  )
  select u.id, u.user_id, u.name, u.email,
         coalesce(u.admin, false) or coalesce(u.admin_advocate, false)
           or u.designation_id is null,
         k.public_key, k.updated_at,
         s.user_id is not null,
         s.granted_by,
         (select g.name from public.users g
          where g.user_id = s.granted_by order by g.created_at limit 1),
         s.created_at,
         r.approver_id,
         (select q.name from public.users q
          where q.user_id = r.approver_id order by q.created_at limit 1),
         r.requested_at
  from me
  join public.users u on u.firm_id = me.firm
  join public.firms f on f.id = u.firm_id
  left join public.e2ee_user_keys k on k.user_id = u.user_id
  left join public.e2ee_key_shares s
    on s.firm_id = u.firm_id and s.user_id = u.user_id
   and s.key_version = f.e2ee_key_version
  left join public.e2ee_approval_requests r
    on r.user_id = u.user_id and r.public_key = k.public_key
  where u.user_id is not null
    and not coalesce(u.row_deleted, false)
    and not coalesce(u.terminated, false)
    and (me.admin or app.e2ee_can_approve(auth.uid(), u.user_id))
  order by u.name;
$$;
grant execute on function public.e2ee_firm_members() to authenticated;

-- ── Approving ───────────────────────────────────────────────────────────────

drop policy if exists e2ee_key_shares_write on public.e2ee_key_shares;
create policy e2ee_key_shares_write on public.e2ee_key_shares
  for insert
  with check (
    firm_id = (select app.my_firm())
    and granted_by = auth.uid()
    and app.e2ee_is_member(firm_id, user_id)
    and ((select app.is_admin()) or app.e2ee_can_approve(auth.uid(), user_id))
  );

-- ── No broadcast to all admins on a new key ─────────────────────────────────

drop trigger if exists e2ee_user_keys_notify on public.e2ee_user_keys;
