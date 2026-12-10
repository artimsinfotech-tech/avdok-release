-- Approval push AND email for a waiting member, sent by the
-- e2ee-approval-email edge function (it waits a few seconds, checks the
-- member is still waiting, then pushes and emails every admin with the
-- member's safety code; once per key and admin).
--
-- Replaces the notification insert of 20261209150000: the trigger now only
-- queues the call (pg_net, sent after commit). Admins are included: an
-- admin who reset their password and asks another admin for access waits
-- like a member (an admin restoring access with the recovery key gets a
-- share within seconds, so the function finds nothing to send).

create or replace function public.e2ee_notify_waiting()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  st text;
begin
  if tg_op = 'UPDATE' and new.public_key is not distinct from old.public_key then
    return null;
  end if;
  select f.e2ee_state into st
    from public.users u
    join public.firms f on f.id = u.firm_id
   where u.user_id = new.user_id
     and not coalesce(u.row_deleted, false)
     and not coalesce(u.terminated, false)
   order by u.created_at
   limit 1;
  if st is null or st not in ('migrating', 'on') then
    return null;
  end if;
  perform net.http_post(
    url := 'https://ivsqcyizadybkkhqzpwp.supabase.co/functions/v1/e2ee-approval-email',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Iml2c3FjeWl6YWR5YmtraHF6cHdwIiwicm9sZSI6ImFub24iLCJpYXQiOjE3NDYwMzEzNTMsImV4cCI6MjA2MTYwNzM1M30.cjmIIxNOiOmfcgn7ZHrYoS5Vx5CKCXOI7Y5IRd_U_hc'
    ),
    body := jsonb_build_object('user_id', new.user_id, 'public_key', new.public_key)
  );
  return null;
exception when others then
  -- A notification must never block saving the member's keys.
  raise warning 'e2ee_notify_waiting: %', sqlerrm;
  return null;
end;
$$;

revoke all on function public.e2ee_notify_waiting() from public, anon, authenticated;
