-- Release feed (downloads + changelog) and the developer "super admin" used by
-- the Artim's Infotech Workspace (All Project Managment → avdok.html).
--
-- Same table shapes as the Qodart project, so both apps share one updater
-- design and one workspace UI:
--   * downloads: one row per released version, a link column per platform.
--     The app reads the highest *live* version for its platform and offers it.
--   * changelog: release notes per version, written in the workspace.
--   * projects: the FK target for both; Avdok is the single row below.
--
-- Super admins are developers of Avdok, not members of any firm. They are
-- listed in public.super_admins and can do everything on the release tables and
-- read every user / support ticket through the admin_* functions below. Firm
-- data stays behind the normal per-firm RLS.

-- ── projects ─────────────────────────────────────────────────────────────
create table if not exists public.projects (
  id uuid not null default gen_random_uuid(),
  created_at timestamptz not null default now(),
  name text not null,
  constraint projects_pkey primary key (id),
  constraint projects_name_key unique (name)
);

insert into public.projects (id, name)
values ('627ecc2d-ff64-4793-8961-8b4e37282adc', 'Avdok')
on conflict (id) do nothing;

alter table public.projects enable row level security;
drop policy if exists projects_read on public.projects;
create policy projects_read on public.projects
  for select to anon, authenticated using (true);

-- ── super admins ─────────────────────────────────────────────────────────
create table if not exists public.super_admins (
  user_id uuid not null references auth.users (id) on delete cascade,
  role text not null default 'developer',
  created_at timestamptz not null default now(),
  constraint super_admins_pkey primary key (user_id),
  constraint super_admins_role_check check (role in ('developer', 'super_admin'))
);

alter table public.super_admins enable row level security;
-- A signed-in user can only see whether they themselves are one.
drop policy if exists super_admins_self on public.super_admins;
create policy super_admins_self on public.super_admins
  for select to authenticated using (user_id = auth.uid());

create or replace function app.is_super_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.super_admins where user_id = auth.uid());
$$;
revoke all on function app.is_super_admin() from public, anon;
grant execute on function app.is_super_admin() to authenticated;

-- Only the developer admin may create / edit / delete releases.
create or replace function app.is_developer_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.super_admins where user_id = auth.uid() and role = 'developer');
$$;
revoke all on function app.is_developer_admin() from public, anon;
grant execute on function app.is_developer_admin() to authenticated;

-- ── downloads ────────────────────────────────────────────────────────────
create table if not exists public.downloads (
  id uuid not null default gen_random_uuid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz null,
  platform text null,
  download_link text null,
  project_id uuid null,
  version text null,
  status text not null default 'live'::text,
  macos_download_link text null,
  windows_download_link text null,
  constraint downloads_pkey primary key (id),
  constraint downloads_project_id_fkey foreign key (project_id)
    references public.projects (id) on update cascade on delete cascade,
  constraint downloads_status_check check (status = any (array['draft'::text, 'live'::text]))
);

create index if not exists downloads_project_platform_idx
  on public.downloads using btree (project_id, platform);
create index if not exists downloads_project_status_idx
  on public.downloads using btree (project_id, status);
create unique index if not exists downloads_project_version_key
  on public.downloads using btree (project_id, version);

alter table public.downloads enable row level security;
drop policy if exists downloads_read_live on public.downloads;
create policy downloads_read_live on public.downloads
  for select to anon, authenticated using (status = 'live');
-- Everyone (signed in or not) reads published rows; drafts and every write
-- belong to the developer admin.
drop policy if exists downloads_developer_admin on public.downloads;
create policy downloads_developer_admin on public.downloads
  for all to authenticated
  using ((select app.is_developer_admin()))
  with check ((select app.is_developer_admin()));

-- ── changelog ────────────────────────────────────────────────────────────
create table if not exists public.changelog (
  id uuid not null default gen_random_uuid(),
  created_at timestamptz not null default now(),
  version text null,
  heading text null,
  sub_heading text null,
  change_list json null,
  project_id uuid null,
  status text not null default 'live'::text,
  constraint changelogs_pkey primary key (id),
  constraint changelog_project_id_fkey foreign key (project_id)
    references public.projects (id) on update cascade on delete cascade,
  constraint changelog_status_check check (status = any (array['draft'::text, 'live'::text]))
);

create index if not exists changelog_project_created_idx
  on public.changelog using btree (project_id, created_at desc);
create index if not exists changelog_project_status_idx
  on public.changelog using btree (project_id, status, created_at desc);

alter table public.changelog enable row level security;
drop policy if exists changelog_read_live on public.changelog;
create policy changelog_read_live on public.changelog
  for select to anon, authenticated using (status = 'live');
-- Everyone (signed in or not) reads published rows; drafts and every write
-- belong to the developer admin.
drop policy if exists changelog_developer_admin on public.changelog;
create policy changelog_developer_admin on public.changelog
  for all to authenticated
  using ((select app.is_developer_admin()))
  with check ((select app.is_developer_admin()));

-- Realtime: the app's updater and the workspace both listen to these.
do $$
begin
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'downloads') then
    alter publication supabase_realtime add table public.downloads;
  end if;
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'changelog') then
    alter publication supabase_realtime add table public.changelog;
  end if;
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'support_tickets') then
    alter publication supabase_realtime add table public.support_tickets;
  end if;
end $$;

-- ── Workspace: users across every firm ───────────────────────────────────
-- Role: "owner" (owns the firm), "admin" (same rule as app.is_admin), or
-- "employee". Last device / last active come from the user's newest auth
-- session (refreshed about hourly while the app is open) and the device name
-- the native apps register for it; web sessions only have a user agent.
create or replace function public.admin_list_users(
  p_filter text default 'all',
  p_search text default null,
  p_sort text default 'active',
  p_limit int default 10,
  p_offset int default 0
)
returns table (
  id uuid,
  user_id uuid,
  name text,
  email text,
  image text,
  role text,
  firm_id uuid,
  firm_name text,
  terminated boolean,
  joined_at timestamptz,
  last_sign_in_at timestamptz,
  last_active_at timestamptz,
  last_device_name text,
  last_device_type text,
  last_platform text,
  last_user_agent text,
  active_sessions int,
  is_super_admin boolean
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not app.is_super_admin() then
    raise exception 'Only super admins can list users.' using errcode = '42501';
  end if;

  return query
  with base as (
    select
      u.id,
      u.user_id,
      nullif(trim(u.name), '') as name,
      coalesce(nullif(trim(u.email), ''), au.email::text) as email,
      u.user_image as image,
      case
        when f.owner_id is not null and f.owner_id = u.user_id then 'owner'
        when u.firm_id is not null and (coalesce(u.admin, false) or coalesce(u.admin_advocate, false) or u.designation_id is null) then 'admin'
        when u.firm_id is null then 'no_firm'
        else 'employee'
      end as role,
      u.firm_id,
      f.firm_name,
      coalesce(u.terminated, false) as terminated,
      coalesce(u.joining_date, u.created_at) as joined_at,
      au.last_sign_in_at,
      s.last_active_at,
      s.device_name,
      s.device_type,
      s.platform,
      s.user_agent,
      coalesce(sc.n, 0)::int as active_sessions,
      (sa.user_id is not null) as is_super_admin
    from public.users u
    left join public.firms f on f.id = u.firm_id
    left join auth.users au on au.id = u.user_id
    left join public.super_admins sa on sa.user_id = u.user_id
    left join lateral (
      select
        greatest(ss.refreshed_at at time zone 'utc', ss.updated_at, ss.created_at, d.updated_at) as last_active_at,
        d.device_name, d.device_type, d.platform, ss.user_agent
      from auth.sessions ss
      left join public.session_devices d on d.session_id = ss.id
      where ss.user_id = u.user_id
      order by 1 desc nulls last
      limit 1
    ) s on true
    left join lateral (
      select count(*) as n from auth.sessions ss
      where ss.user_id = u.user_id and (ss.not_after is null or ss.not_after > now())
    ) sc on true
    where coalesce(u.row_deleted, false) = false
  )
  select b.id, b.user_id, b.name, b.email, b.image, b.role, b.firm_id, b.firm_name,
         b.terminated, b.joined_at, b.last_sign_in_at, b.last_active_at,
         b.device_name, b.device_type, b.platform, b.user_agent, b.active_sessions,
         b.is_super_admin
  from base b
  where (p_filter = 'all'
         or (p_filter = 'admins' and b.role in ('owner', 'admin'))
         or (p_filter = 'employees' and b.role = 'employee')
         or (p_filter = 'no_firm' and b.role = 'no_firm')
         or (p_filter = 'online' and b.last_active_at > now() - interval '15 minutes'))
    and (coalesce(trim(p_search), '') = ''
         or b.name ilike '%' || trim(p_search) || '%'
         or b.email ilike '%' || trim(p_search) || '%'
         or b.firm_name ilike '%' || trim(p_search) || '%')
  order by
    case when p_sort = 'name' then lower(b.name) end asc nulls last,
    case when p_sort = 'firm' then lower(b.firm_name) end asc nulls last,
    case when p_sort = 'newest' then b.joined_at end desc nulls last,
    b.last_active_at desc nulls last,
    b.id
  limit greatest(1, least(coalesce(p_limit, 10), 100))
  offset greatest(0, coalesce(p_offset, 0));
end;
$$;

create or replace function public.admin_user_counts()
returns table (total int, admins int, employees int, no_firm int, firms int, active_today int)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not app.is_super_admin() then
    raise exception 'Only super admins can see user totals.' using errcode = '42501';
  end if;
  return query
  with u as (
    select
      case
        when f.owner_id is not null and f.owner_id = u.user_id then 'owner'
        when u.firm_id is not null and (coalesce(u.admin, false) or coalesce(u.admin_advocate, false) or u.designation_id is null) then 'admin'
        when u.firm_id is null then 'no_firm'
        else 'employee'
      end as role
    from public.users u
    left join public.firms f on f.id = u.firm_id
    where coalesce(u.row_deleted, false) = false
  )
  select
    count(*)::int,
    count(*) filter (where u.role in ('owner', 'admin'))::int,
    count(*) filter (where u.role = 'employee')::int,
    count(*) filter (where u.role = 'no_firm')::int,
    (select count(*) from public.firms f where coalesce(f.row_deleted, false) = false)::int,
    (select count(distinct ss.user_id) from auth.sessions ss
      where greatest(ss.refreshed_at at time zone 'utc', ss.updated_at) > now() - interval '24 hours')::int
  from u;
end;
$$;

-- ── Workspace: support tickets across every firm ─────────────────────────
-- Read access lets the workspace receive realtime events for new tickets
-- (realtime only delivers rows the listener may select).
drop policy if exists support_tickets_super_admin_read on public.support_tickets;
create policy support_tickets_super_admin_read on public.support_tickets
  for select to authenticated using ((select app.is_super_admin()));

-- support_tickets.user_id holds either the member id (users.id) or the auth
-- uid, depending on the app version that wrote it; both are matched.
create or replace function public.admin_list_support_tickets(
  p_status text default 'open',
  p_limit int default 10,
  p_offset int default 0
)
returns table (
  id uuid,
  subject text,
  description text,
  category text,
  priority text,
  status text,
  created_at timestamptz,
  updated_at timestamptz,
  user_name text,
  user_email text,
  firm_id uuid,
  firm_name text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not app.is_super_admin() then
    raise exception 'Only super admins can list support tickets.' using errcode = '42501';
  end if;
  return query
  select t.id, t.subject, t.description, t.category, t.priority,
         coalesce(t.status, 'open'), t.created_at, t.updated_at,
         nullif(trim(u.name), ''), coalesce(nullif(trim(u.email), ''), au.email::text),
         t.firm_id, f.firm_name
  from public.support_tickets t
  left join lateral (
    select uu.name, uu.email, uu.user_id from public.users uu
    where uu.id = t.user_id or uu.user_id = t.user_id
    order by (uu.firm_id = t.firm_id) desc nulls last
    limit 1
  ) u on true
  left join auth.users au on au.id = coalesce(u.user_id, t.user_id)
  left join public.firms f on f.id = t.firm_id
  where coalesce(t.row_deleted, false) = false
    and (p_status = 'all'
         or (p_status = 'open' and coalesce(t.status, 'open') in ('open', 'in_progress'))
         or (p_status = 'closed' and coalesce(t.status, 'open') in ('resolved', 'closed')))
  order by t.created_at desc, t.id desc
  limit greatest(1, least(coalesce(p_limit, 10), 100))
  offset greatest(0, coalesce(p_offset, 0));
end;
$$;

create or replace function public.admin_support_counts()
returns table (total int, open int, in_progress int, resolved int)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not app.is_super_admin() then
    raise exception 'Only super admins can see support totals.' using errcode = '42501';
  end if;
  return query
  select count(*)::int,
         count(*) filter (where coalesce(t.status, 'open') = 'open')::int,
         count(*) filter (where t.status = 'in_progress')::int,
         count(*) filter (where t.status in ('resolved', 'closed'))::int
  from public.support_tickets t
  where coalesce(t.row_deleted, false) = false;
end;
$$;

create or replace function public.admin_set_support_status(p_ticket_id uuid, p_status text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not app.is_super_admin() then
    raise exception 'Only super admins can change a ticket.' using errcode = '42501';
  end if;
  if p_status not in ('open', 'in_progress', 'resolved', 'closed') then
    raise exception 'Unknown ticket status: %', p_status using errcode = '22023';
  end if;
  update public.support_tickets
     set status = p_status, updated_at = now()
   where id = p_ticket_id;
  if not found then
    raise exception 'Ticket not found.' using errcode = 'P0002';
  end if;
end;
$$;

revoke all on function public.admin_list_users(text, text, text, int, int) from public, anon;
revoke all on function public.admin_user_counts() from public, anon;
revoke all on function public.admin_list_support_tickets(text, int, int) from public, anon;
revoke all on function public.admin_support_counts() from public, anon;
revoke all on function public.admin_set_support_status(uuid, text) from public, anon;
grant execute on function public.admin_list_users(text, text, text, int, int) to authenticated;
grant execute on function public.admin_user_counts() to authenticated;
grant execute on function public.admin_list_support_tickets(text, int, int) to authenticated;
grant execute on function public.admin_support_counts() to authenticated;
grant execute on function public.admin_set_support_status(uuid, text) to authenticated;

-- ── Developer accounts cannot use the Avdok app ──────────────────────────
-- The app calls this right after any sign-in (Google, Apple or email code).
-- True when the signed-in account is a developer / super admin, matched by
-- user id or by e-mail address, so the same address arriving through another
-- sign-in method is caught too. The app then signs the account out again.
create or replace function public.is_developer_login()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.super_admins sa
    join auth.users su on su.id = sa.user_id
    where sa.user_id = auth.uid()
       or (nullif(lower(auth.jwt() ->> 'email'), '') is not null
           and lower(su.email) = lower(auth.jwt() ->> 'email'))
  );
$$;
revoke all on function public.is_developer_login() from public, anon;
grant execute on function public.is_developer_login() to authenticated;
