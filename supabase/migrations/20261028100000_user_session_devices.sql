-- Active-sessions list for Settings → Account.
--
-- auth.sessions is not reachable from the client, so the app talks to three
-- security-definer RPCs that only ever act on the caller's own sessions.
-- Native builds report a useless "Dart/x.y (dart:io)" user agent, so each
-- device registers its own name/type here, keyed by the JWT's session_id.

create table if not exists public.session_devices (
  session_id uuid primary key references auth.sessions (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  device_name text not null,
  device_type text not null check (device_type in ('mobile', 'tablet', 'desktop', 'laptop', 'web')),
  platform text,
  updated_at timestamptz not null default now()
);

create index if not exists session_devices_user_id_idx
  on public.session_devices (user_id);

-- No policies: the table is only ever touched through the functions below.
alter table public.session_devices enable row level security;

create or replace function public.register_session_device(
  p_device_name text,
  p_device_type text,
  p_platform text default null
) returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session uuid := nullif(auth.jwt() ->> 'session_id', '')::uuid;
begin
  if auth.uid() is null or v_session is null then
    return;
  end if;

  -- The session must belong to the caller (and still exist for the FK).
  if not exists (
    select 1 from auth.sessions s
    where s.id = v_session and s.user_id = auth.uid()
  ) then
    return;
  end if;

  insert into public.session_devices (session_id, user_id, device_name, device_type, platform)
  values (
    v_session,
    auth.uid(),
    left(coalesce(nullif(trim(p_device_name), ''), 'Unknown device'), 120),
    case when p_device_type in ('mobile', 'tablet', 'desktop', 'laptop', 'web')
         then p_device_type else 'desktop' end,
    left(p_platform, 60)
  )
  on conflict (session_id) do update
    set device_name = excluded.device_name,
        device_type = excluded.device_type,
        platform = excluded.platform,
        updated_at = now();
end;
$$;

create or replace function public.list_my_sessions()
returns table (
  session_id uuid,
  ip text,
  user_agent text,
  device_name text,
  device_type text,
  platform text,
  created_at timestamptz,
  last_active_at timestamptz,
  is_current boolean
)
language sql
stable
security definer
set search_path = ''
as $$
  select
    s.id,
    host(s.ip),
    s.user_agent,
    d.device_name,
    d.device_type,
    d.platform,
    s.created_at,
    coalesce(s.refreshed_at at time zone 'utc', s.updated_at, s.created_at),
    s.id = nullif(auth.jwt() ->> 'session_id', '')::uuid
  from auth.sessions s
  left join public.session_devices d on d.session_id = s.id
  where s.user_id = auth.uid()
    and (s.not_after is null or s.not_after > now())
  order by 9 desc, 8 desc;
$$;

create or replace function public.revoke_my_session(p_session_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_deleted int;
begin
  if auth.uid() is null then
    return false;
  end if;

  -- The current session signs out through the normal auth.signOut() path.
  if p_session_id = nullif(auth.jwt() ->> 'session_id', '')::uuid then
    return false;
  end if;

  -- refresh_tokens and session_devices cascade from the session row.
  delete from auth.sessions
  where id = p_session_id and user_id = auth.uid();

  get diagnostics v_deleted = row_count;
  return v_deleted > 0;
end;
$$;

revoke all on function public.register_session_device(text, text, text) from public, anon;
revoke all on function public.list_my_sessions() from public, anon;
revoke all on function public.revoke_my_session(uuid) from public, anon;
grant execute on function public.register_session_device(text, text, text) to authenticated;
grant execute on function public.list_my_sessions() to authenticated;
grant execute on function public.revoke_my_session(uuid) to authenticated;
