-- Workspace → Users: also return the IP of each user's newest session, so the
-- page can show an approximate location. Same rules as before: super admins
-- only. The return type changes, so the old function is dropped first.

drop function if exists public.admin_list_users(text, text, text, int, int);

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
  last_ip text,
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
      s.ip,
      coalesce(sc.n, 0)::int as active_sessions,
      (sa.user_id is not null) as is_super_admin
    from public.users u
    left join public.firms f on f.id = u.firm_id
    left join auth.users au on au.id = u.user_id
    left join public.super_admins sa on sa.user_id = u.user_id
    left join lateral (
      select
        greatest(ss.refreshed_at at time zone 'utc', ss.updated_at, ss.created_at, d.updated_at) as last_active_at,
        d.device_name, d.device_type, d.platform, ss.user_agent, host(ss.ip) as ip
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
         b.device_name, b.device_type, b.platform, b.user_agent, b.ip, b.active_sessions,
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

revoke all on function public.admin_list_users(text, text, text, int, int) from public, anon;
grant execute on function public.admin_list_users(text, text, text, int, int) to authenticated;
