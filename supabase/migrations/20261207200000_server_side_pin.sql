-- ─────────────────────────────────────────────────────────────────────────────
-- Server-side PIN lock (web, macOS, Windows).
--
-- Before: users.pin held the 4-digit PIN in plain text. Every client that
-- could read the row (the user, and their firm's admins and members) received
-- it, and the app compared it locally, so DevTools showed the PIN. The email
-- codes that guard "change PIN" / "remove PIN" were generated and checked in
-- the app as well.
--
-- After:
--   * public.user_pins keeps a bcrypt hash of the PIN. RLS is on with no
--     policies and no grants: no client can read or write it.
--   * users.pin is always NULL (a trigger blanks it, so builds that still
--     write it change nothing). users.pin_enabled says whether a PIN is set;
--     the same trigger derives it from user_pins, so clients cannot fake it.
--   * verify_my_pin: checks a PIN; 5 wrong tries lock it for 10 minutes.
--   * set_my_pin / remove_my_pin: need a 6-digit email code, issued and
--     emailed by the pin_otp edge function (issue_pin_otp, service role only)
--     and checked here: 10 minutes, 5 tries, single use.
--
-- Existing PINs are carried over (left-padded: users.pin was an integer, so
-- "0123" had been stored as 123). Plain-text PINs cannot be restored after
-- this migration; rolling back means users set their PIN again.
-- ─────────────────────────────────────────────────────────────────────────────

create table if not exists public.user_pins (
  user_id uuid primary key references auth.users (id) on delete cascade,
  pin_hash text,
  failed_attempts integer not null default 0,
  locked_until timestamptz,
  otp_hash text,
  otp_purpose text,
  otp_expires_at timestamptz,
  otp_attempts integer not null default 0,
  otp_sent_at timestamptz,
  updated_at timestamptz not null default now()
);

alter table public.user_pins enable row level security;
revoke all on public.user_pins from public, anon, authenticated;

alter table public.users
  add column if not exists pin_enabled boolean not null default false;

-- ── Carry existing PINs over ──────────────────────────────────────────────
insert into public.user_pins (user_id, pin_hash)
select distinct on (u.user_id)
  u.user_id,
  extensions.crypt(
    case when length(u.pin::text) < 4 then lpad(u.pin::text, 4, '0')
         else u.pin::text end,
    extensions.gen_salt('bf', 10)
  )
from public.users u
join auth.users a on a.id = u.user_id
where u.pin is not null
order by u.user_id, u.updated_at desc nulls last
on conflict (user_id) do update set pin_hash = excluded.pin_hash,
                                    updated_at = now();

-- ── users.pin is never stored; users.pin_enabled mirrors user_pins ───────
create or replace function public.users_guard_pin()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  new.pin := null;
  new.pin_enabled := new.user_id is not null and exists (
    select 1 from public.user_pins p
    where p.user_id = new.user_id and p.pin_hash is not null
  );
  return new;
end;
$$;

revoke all on function public.users_guard_pin() from public, anon, authenticated;

drop trigger if exists users_guard_pin on public.users;
create trigger users_guard_pin
  before insert or update on public.users
  for each row execute function public.users_guard_pin();

-- Blank the plain-text PINs. Touching updated_at also makes incremental sync
-- carry pin = NULL / pin_enabled to every device's local copy.
update public.users
set updated_at = now()
where pin is not null
   or user_id in (select user_id from public.user_pins where pin_hash is not null);

-- ── Helpers ──────────────────────────────────────────────────────────────

-- Marks every profile row of [p_user] changed (the trigger re-derives
-- pin_enabled) and optionally sets screen_timeout.
create or replace function public._pin_touch_users(
  p_user uuid,
  p_screen_timeout integer,
  p_set_timeout boolean
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_set_timeout then
    update public.users
    set screen_timeout = p_screen_timeout, updated_at = now()
    where user_id = p_user;
  else
    update public.users set updated_at = now() where user_id = p_user;
  end if;
end;
$$;

-- Checks and consumes the email code for [p_purpose] ('set' | 'remove').
-- Returns NULL when valid, else an error code. Never raises, so the attempt
-- counter it updates is kept.
create or replace function public._consume_pin_otp(
  p_user uuid,
  p_purpose text,
  p_otp text
)
returns text
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  r public.user_pins%rowtype;
begin
  select * into r from public.user_pins where user_id = p_user for update;
  if not found or r.otp_hash is null or r.otp_purpose is distinct from p_purpose then
    return 'OTP_NOT_REQUESTED';
  end if;
  if r.otp_expires_at is null or r.otp_expires_at < now() then
    update public.user_pins
    set otp_hash = null, otp_purpose = null, otp_expires_at = null,
        otp_attempts = 0, updated_at = now()
    where user_id = p_user;
    return 'OTP_EXPIRED';
  end if;
  if coalesce(p_otp, '') !~ '^\d{6}$'
     or extensions.crypt(p_otp, r.otp_hash) <> r.otp_hash then
    if r.otp_attempts + 1 >= 5 then
      update public.user_pins
      set otp_hash = null, otp_purpose = null, otp_expires_at = null,
          otp_attempts = 0, updated_at = now()
      where user_id = p_user;
      return 'OTP_TOO_MANY_ATTEMPTS';
    end if;
    update public.user_pins
    set otp_attempts = otp_attempts + 1, updated_at = now()
    where user_id = p_user;
    return 'OTP_INVALID';
  end if;
  update public.user_pins
  set otp_hash = null, otp_purpose = null, otp_expires_at = null,
      otp_attempts = 0, updated_at = now()
  where user_id = p_user;
  return null;
end;
$$;

revoke all on function public._pin_touch_users(uuid, integer, boolean) from public, anon, authenticated;
revoke all on function public._consume_pin_otp(uuid, text, text) from public, anon, authenticated;

-- ── Called by the pin_otp edge function (service role) ───────────────────
-- Issues a fresh 6-digit code for [p_user] and returns it (once) so the
-- function can email it. One code per 30 seconds.
create or replace function public.issue_pin_otp(p_user uuid, p_purpose text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  b bytea;
  code text;
  last_sent timestamptz;
begin
  if p_user is null or p_purpose not in ('set', 'remove') then
    return jsonb_build_object('ok', false, 'error', 'INVALID_REQUEST');
  end if;
  select otp_sent_at into last_sent from public.user_pins where user_id = p_user;
  if last_sent is not null and last_sent > now() - interval '30 seconds' then
    return jsonb_build_object(
      'ok', false, 'error', 'OTP_TOO_SOON',
      'retry_after_seconds',
      ceil(extract(epoch from (last_sent + interval '30 seconds' - now())))::int
    );
  end if;
  b := extensions.gen_random_bytes(3);
  code := lpad(
    (((get_byte(b, 0) << 16) | (get_byte(b, 1) << 8) | get_byte(b, 2)) % 1000000)::text,
    6, '0'
  );
  insert into public.user_pins (user_id, otp_hash, otp_purpose, otp_expires_at,
                                otp_attempts, otp_sent_at, updated_at)
  values (p_user, extensions.crypt(code, extensions.gen_salt('bf', 8)), p_purpose,
          now() + interval '10 minutes', 0, now(), now())
  on conflict (user_id) do update
    set otp_hash = excluded.otp_hash,
        otp_purpose = excluded.otp_purpose,
        otp_expires_at = excluded.otp_expires_at,
        otp_attempts = 0,
        otp_sent_at = excluded.otp_sent_at,
        updated_at = now();
  return jsonb_build_object('ok', true, 'code', code);
end;
$$;

revoke all on function public.issue_pin_otp(uuid, text) from public, anon, authenticated;
grant execute on function public.issue_pin_otp(uuid, text) to service_role;

-- ── Called by the app (signed-in user, own PIN only) ─────────────────────

-- { ok: true } or { ok: false, error: NO_PIN | WRONG_PIN (attempts_left)
--   | LOCKED (retry_after_seconds) | UNAUTHORIZED }
create or replace function public.verify_my_pin(p_pin text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid uuid := auth.uid();
  r public.user_pins%rowtype;
begin
  if v_uid is null then
    return jsonb_build_object('ok', false, 'error', 'UNAUTHORIZED');
  end if;
  select * into r from public.user_pins where user_id = v_uid for update;
  if not found or r.pin_hash is null then
    return jsonb_build_object('ok', false, 'error', 'NO_PIN');
  end if;
  if r.locked_until is not null and r.locked_until > now() then
    return jsonb_build_object(
      'ok', false, 'error', 'LOCKED',
      'retry_after_seconds',
      ceil(extract(epoch from (r.locked_until - now())))::int
    );
  end if;
  if coalesce(p_pin, '') ~ '^\d{4}$'
     and extensions.crypt(p_pin, r.pin_hash) = r.pin_hash then
    update public.user_pins
    set failed_attempts = 0, locked_until = null, updated_at = now()
    where user_id = v_uid;
    return jsonb_build_object('ok', true);
  end if;
  if r.failed_attempts + 1 >= 5 then
    update public.user_pins
    set failed_attempts = 0, locked_until = now() + interval '10 minutes',
        updated_at = now()
    where user_id = v_uid;
    return jsonb_build_object('ok', false, 'error', 'LOCKED',
                              'retry_after_seconds', 600);
  end if;
  update public.user_pins
  set failed_attempts = failed_attempts + 1, updated_at = now()
  where user_id = v_uid;
  return jsonb_build_object('ok', false, 'error', 'WRONG_PIN',
                            'attempts_left', 5 - (r.failed_attempts + 1));
end;
$$;

-- Sets or changes the PIN; needs the email code issued for 'set'.
-- { ok: true, pin_enabled: true, screen_timeout } or { ok: false, error }
create or replace function public.set_my_pin(p_pin text, p_otp text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid uuid := auth.uid();
  v_err text;
begin
  if v_uid is null then
    return jsonb_build_object('ok', false, 'error', 'UNAUTHORIZED');
  end if;
  if coalesce(p_pin, '') !~ '^\d{4}$' then
    return jsonb_build_object('ok', false, 'error', 'INVALID_PIN');
  end if;
  v_err := public._consume_pin_otp(v_uid, 'set', p_otp);
  if v_err is not null then
    return jsonb_build_object('ok', false, 'error', v_err);
  end if;
  update public.user_pins
  set pin_hash = extensions.crypt(p_pin, extensions.gen_salt('bf', 10)),
      failed_attempts = 0, locked_until = null, updated_at = now()
  where user_id = v_uid;
  -- Same default the app always applied when saving a PIN.
  perform public._pin_touch_users(v_uid, 15, true);
  return jsonb_build_object('ok', true, 'pin_enabled', true, 'screen_timeout', 15);
end;
$$;

-- Removes the PIN; needs the email code issued for 'remove'.
create or replace function public.remove_my_pin(p_otp text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid uuid := auth.uid();
  v_err text;
begin
  if v_uid is null then
    return jsonb_build_object('ok', false, 'error', 'UNAUTHORIZED');
  end if;
  v_err := public._consume_pin_otp(v_uid, 'remove', p_otp);
  if v_err is not null then
    return jsonb_build_object('ok', false, 'error', v_err);
  end if;
  update public.user_pins
  set pin_hash = null, failed_attempts = 0, locked_until = null,
      updated_at = now()
  where user_id = v_uid;
  perform public._pin_touch_users(v_uid, null, true);
  return jsonb_build_object('ok', true, 'pin_enabled', false);
end;
$$;

revoke all on function public.verify_my_pin(text) from public, anon;
revoke all on function public.set_my_pin(text, text) from public, anon;
revoke all on function public.remove_my_pin(text) from public, anon;
grant execute on function public.verify_my_pin(text) to authenticated;
grant execute on function public.set_my_pin(text, text) to authenticated;
grant execute on function public.remove_my_pin(text) to authenticated;
