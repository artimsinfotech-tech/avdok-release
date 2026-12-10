-- Pause a member (Employees → employee → User Settings → Pause User).
--
-- A paused member is signed out of every device, cannot sign in again
-- (their login is banned) and sees no firm data, until an admin resumes
-- them. The `pause_member` edge function does the work: it checks the
-- caller is an admin of the member's firm and re-checks the admin's
-- password (verify_my_password below), bans / unbans the login through
-- the auth admin API, then calls member_set_paused (service role only).
--
-- Paused members are left out of app.my_firm() and app.is_admin(), so an
-- access token issued before the pause (valid up to an hour) reads and
-- writes nothing of the firm. Their own users row stays readable
-- (user_id = auth.uid()), which is how their app learns it was paused.

alter table public.users
  add column if not exists paused boolean not null default false,
  add column if not exists paused_at timestamptz;

-- Only the edge function (service role) may change the pause.
create or replace function app.users_guard_paused()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if auth.uid() is not null
     and current_user not in ('service_role', 'postgres', 'supabase_admin')
     and (new.paused is distinct from old.paused
          or new.paused_at is distinct from old.paused_at) then
    raise exception 'Use Pause User to change this.' using errcode = '42501';
  end if;
  return new;
end;
$$;

drop trigger if exists users_guard_paused on public.users;
create trigger users_guard_paused
  before update on public.users
  for each row execute function app.users_guard_paused();

-- New rows start active, whoever inserts them.
create or replace function app.users_insert_unpaused()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if auth.uid() is not null
     and current_user not in ('service_role', 'postgres', 'supabase_admin') then
    new.paused := false;
    new.paused_at := null;
  end if;
  return new;
end;
$$;

drop trigger if exists users_insert_unpaused on public.users;
create trigger users_insert_unpaused
  before insert on public.users
  for each row execute function app.users_insert_unpaused();

-- ── Paused members are outside their firm ───────────────────────────────
create or replace function app.my_firm()
 returns uuid
 language sql
 stable security definer
 set search_path to 'public', 'pg_temp'
as $function$
  SELECT u.firm_id
  FROM public.users u
  WHERE u.user_id = auth.uid()
    AND COALESCE(u.row_deleted, false) = false
    AND NOT u.paused
  ORDER BY u.created_at
  LIMIT 1
$function$;

create or replace function app.is_admin()
 returns boolean
 language sql
 stable security definer
 set search_path to 'public', 'pg_temp'
as $function$
  SELECT COALESCE((
    SELECT u.firm_id IS NOT NULL
       AND NOT u.paused
       AND (COALESCE(u.admin, false)
            OR COALESCE(u.admin_advocate, false)
            OR u.designation_id IS NULL)
    FROM public.users u
    WHERE u.user_id = auth.uid()
      AND COALESCE(u.row_deleted, false) = false
    ORDER BY u.created_at
    LIMIT 1
  ), false)
$function$;

-- ── Password re-check (Pause / Resume / Terminate) ──────────────────────
-- The app sends the login secret it derives from the typed password (the
-- same value it signs in with, see E2eeLoginKdf); it is compared with the
-- login's bcrypt hash. Five wrong tries lock the check for 15 minutes.
-- Returns 'ok', 'wrong' or 'locked' instead of raising, so a wrong try is
-- counted (an exception would roll the count back).
create table if not exists app.password_checks (
  user_id uuid primary key references auth.users (id) on delete cascade,
  failures int not null default 0,
  first_failed_at timestamptz not null default now()
);
revoke all on app.password_checks from public, anon, authenticated;

create or replace function public.verify_my_password(p_login_secret text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_hash text;
  v_check app.password_checks;
begin
  if v_uid is null then
    return 'wrong';
  end if;

  select * into v_check from app.password_checks where user_id = v_uid;
  if found and v_check.failures >= 5
     and v_check.first_failed_at > now() - interval '15 minutes' then
    return 'locked';
  end if;

  select u.encrypted_password into v_hash from auth.users u where u.id = v_uid;
  if coalesce(p_login_secret, '') <> '' and coalesce(v_hash, '') <> ''
     and extensions.crypt(p_login_secret, v_hash) = v_hash then
    delete from app.password_checks where user_id = v_uid;
    return 'ok';
  end if;

  insert into app.password_checks as c (user_id, failures, first_failed_at)
  values (v_uid, 1, now())
  on conflict (user_id) do update set
    failures = case when c.first_failed_at > now() - interval '15 minutes'
                    then c.failures + 1 else 1 end,
    first_failed_at = case when c.first_failed_at > now() - interval '15 minutes'
                           then c.first_failed_at else now() end;
  return 'wrong';
end;
$$;

revoke all on function public.verify_my_password(text) from public, anon;
grant execute on function public.verify_my_password(text) to authenticated;

-- ── The pause itself (service role only: the edge function) ─────────────
-- Sets the flag and, when pausing, ends every session of the login
-- (refresh tokens go with them). Returns false when the member is not
-- found.
create or replace function public.member_set_paused(p_member uuid, p_paused boolean)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_auth uuid;
begin
  update public.users
     set paused = p_paused,
         paused_at = case when p_paused then now() end
   where id = p_member
  returning user_id into v_auth;
  if not found then
    return false;
  end if;
  if p_paused and v_auth is not null then
    delete from auth.sessions where user_id = v_auth;
  end if;
  return true;
end;
$$;

revoke all on function public.member_set_paused(uuid, boolean) from public, anon, authenticated;
grant execute on function public.member_set_paused(uuid, boolean) to service_role;

notify pgrst, 'reload schema';
