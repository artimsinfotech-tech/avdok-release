-- Rolls back 20261207200000_server_side_pin.sql.
--
-- The plain-text PINs it replaced cannot be restored (only bcrypt hashes were
-- kept): after this, every user has no PIN and must set it again, and the app
-- must be a build from before the server-side PIN change.

drop trigger if exists users_guard_pin on public.users;
drop function if exists public.users_guard_pin();
drop function if exists public.verify_my_pin(text);
drop function if exists public.set_my_pin(text, text);
drop function if exists public.remove_my_pin(text);
drop function if exists public.issue_pin_otp(uuid, text);
drop function if exists public._consume_pin_otp(uuid, text, text);
drop function if exists public._pin_touch_users(uuid, integer, boolean);
update public.users set screen_timeout = null, updated_at = now() where pin_enabled;
alter table public.users drop column if exists pin_enabled;
drop table if exists public.user_pins;
