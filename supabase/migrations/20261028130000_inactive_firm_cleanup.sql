-- Inactive-firm cleanup support (used by send-subscription-email,
-- type = 'inactivity_sweep').
--
-- A firm is inactive when NONE of its users has used the app for 90 days.
-- 7 days before that (day 83) the admin gets a warning mail; once 90 days have
-- passed AND the warning is at least 7 days old AND the firm still has no
-- active paid subscription, the firm and all its data are deleted.

-- 1. New mail kind for the warning (ref = '<firm_id>:<last_active_date>').
alter table public.subscription_email_log
  drop constraint if exists subscription_email_log_kind_check;
alter table public.subscription_email_log
  add constraint subscription_email_log_kind_check
  check (kind in ('purchase_success', 'subscription_expired', 'inactivity_warning'));

-- 2. Permanent record of every automatic deletion. No FK to firms: the firm
--    row is gone by the time this is written.
create table if not exists public.inactive_firm_deletion_log (
  id uuid primary key default gen_random_uuid(),
  deleted_at timestamptz not null default now(),
  firm_id uuid not null,
  firm_name text,
  admin_email text,
  last_active timestamptz,
  warned_at timestamptz,
  result jsonb
);
alter table public.inactive_firm_deletion_log enable row level security;

-- 3. Last activity per firm.
--    Activity of a user = latest of auth.users.last_sign_in_at and the
--    session timestamps in auth.sessions (refreshed whenever the app is opened
--    with a saved login, which last_sign_in_at alone would miss).
--    Terminated / deleted users are ignored. A firm nobody ever used is
--    measured from its creation date.
create or replace function public.firm_last_activity()
returns table (
  firm_id uuid,
  firm_name text,
  owner_id uuid,
  paid_upto_date date,
  is_free boolean,
  last_active timestamptz
)
language sql
stable
security definer
set search_path = public, auth
as $$
  select
    f.id,
    f.firm_name,
    f.owner_id,
    f.paid_upto_date,
    coalesce(s.monthly_price_without_gst = 0 and s.yearly_price_without_gst = 0, false),
    greatest(
      f.created_at,
      max(greatest(
        a.last_sign_in_at,
        se.updated_at,
        se.refreshed_at at time zone 'UTC'
      ))
    )
  from public.firms f
  left join public.subscriptions s on s.id = f.subscription_id
  left join public.users u
    on u.firm_id = f.id
   and coalesce(u.terminated, false) = false
   and coalesce(u.row_deleted, false) = false
  left join auth.users a on a.id = u.user_id
  left join auth.sessions se on se.user_id = a.id
  where coalesce(f.row_deleted, false) = false
  group by f.id, s.id;
$$;

revoke all on function public.firm_last_activity() from public, anon, authenticated;
grant execute on function public.firm_last_activity() to service_role;
