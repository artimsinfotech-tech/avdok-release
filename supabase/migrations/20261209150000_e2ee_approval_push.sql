-- Push the firm's admins when a member waits for encryption approval.
--
-- A member's key pair is created (or replaced) by the app as soon as they
-- sign in with their password. When their firm is secured (e2ee_state
-- migrating/on) and they hold no share of the current firm key, every admin
-- of the firm gets a notification (public.notifications → send-notification
-- edge function → FCM), opening Settings → Encryption. Replaces the
-- client-side notification of the old data-passphrase screen.
--
-- Members who signed in before their firm was secured are not pushed here:
-- the admin securing the firm sees them in the members list right away.

create or replace function public.e2ee_notify_waiting()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  m record;
  admins uuid[];
begin
  if tg_op = 'UPDATE' and new.public_key is not distinct from old.public_key then
    return null;
  end if;

  select u.firm_id, u.name, f.e2ee_state, f.e2ee_key_version,
         coalesce(u.admin, false) or coalesce(u.admin_advocate, false)
           or u.designation_id is null as is_admin
    into m
    from public.users u
    join public.firms f on f.id = u.firm_id
   where u.user_id = new.user_id
     and not coalesce(u.row_deleted, false)
     and not coalesce(u.terminated, false)
   order by u.created_at
   limit 1;

  if not found or m.is_admin or m.e2ee_state not in ('migrating', 'on') then
    return null;
  end if;
  if exists (
    select 1 from public.e2ee_key_shares s
     where s.firm_id = m.firm_id and s.user_id = new.user_id
       and s.key_version = m.e2ee_key_version
  ) then
    return null;
  end if;

  select array_agg(distinct a.user_id) into admins
    from public.users a
   where a.firm_id = m.firm_id
     and a.user_id is not null
     and a.user_id <> new.user_id
     and not coalesce(a.row_deleted, false)
     and not coalesce(a.terminated, false)
     and (coalesce(a.admin, false) or coalesce(a.admin_advocate, false)
          or a.designation_id is null);
  if admins is null then
    return null;
  end if;

  insert into public.notifications (title, text, route_page, with_sound, send_to)
  values (
    'Encryption approval',
    coalesce(nullif(trim(m.name), ''), 'A team member')
      || ' signed in and is waiting for your approval to open the firm''s data.',
    'e2ee_approvals',
    true,
    admins
  );
  return null;
exception when others then
  -- A notification must never block saving the member's keys.
  raise warning 'e2ee_notify_waiting: %', sqlerrm;
  return null;
end;
$$;

revoke all on function public.e2ee_notify_waiting() from public, anon, authenticated;

drop trigger if exists e2ee_user_keys_notify on public.e2ee_user_keys;
create trigger e2ee_user_keys_notify
  after insert or update of public_key on public.e2ee_user_keys
  for each row execute function public.e2ee_notify_waiting();
