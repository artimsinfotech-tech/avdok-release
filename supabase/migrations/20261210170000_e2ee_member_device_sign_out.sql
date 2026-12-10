-- Member Approvals: an admin (or a user allowed to approve logins for that
-- member) can sign a member's device out.
--
-- * e2ee_member_devices now also returns the session ids behind each
--   device row (one device can hold several sessions), so the app can end
--   exactly those.
-- * e2ee_sign_out_member_device ends them after re-checking the caller's own
--   password (verify_my_password: 5 wrong tries lock it for 15 minutes).
--   Same who-may-act rule as listing the devices. Returns 'ok', 'wrong',
--   'locked', 'forbidden' or 'none' (nothing left to sign out), instead of
--   raising, so a wrong try is counted.

drop function if exists public.e2ee_member_devices(uuid);
create function public.e2ee_member_devices(p_user uuid)
returns table (device_name text, device_type text, platform text,
               last_active_at timestamptz, session_ids uuid[])
language sql stable security definer
set search_path = ''
as $$
  select coalesce(d.device_name, 'Avdok app'), d.device_type, d.platform,
         max(coalesce(s.refreshed_at at time zone 'utc', s.updated_at,
                      s.created_at)),
         array_agg(s.id)
  from auth.sessions s
  left join public.session_devices d on d.session_id = s.id
  where s.user_id = p_user
    and (s.not_after is null or s.not_after > now())
    and (app.is_admin() or app.e2ee_can_approve(auth.uid(), p_user))
    and exists (select 1 from public.users a, public.users b
                where a.user_id = auth.uid() and b.user_id = p_user
                  and a.firm_id = b.firm_id)
  group by 1, 2, 3
  order by 4 desc;
$$;
revoke all on function public.e2ee_member_devices(uuid) from public, anon;
grant execute on function public.e2ee_member_devices(uuid) to authenticated;

create or replace function public.e2ee_sign_out_member_device(
  p_user uuid, p_session_ids uuid[], p_login_secret text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_check text;
  v_deleted int;
begin
  if auth.uid() is null or p_user is null or p_user = auth.uid()
     or coalesce(array_length(p_session_ids, 1), 0) = 0 then
    return 'forbidden';
  end if;
  if not (app.is_admin() or app.e2ee_can_approve(auth.uid(), p_user))
     or not exists (select 1 from public.users a, public.users b
                    where a.user_id = auth.uid() and b.user_id = p_user
                      and a.firm_id = b.firm_id) then
    return 'forbidden';
  end if;

  v_check := public.verify_my_password(p_login_secret);
  if v_check <> 'ok' then
    return v_check;
  end if;

  -- refresh tokens and session_devices go with the session row.
  delete from auth.sessions
  where user_id = p_user and id = any (p_session_ids);
  get diagnostics v_deleted = row_count;
  return case when v_deleted > 0 then 'ok' else 'none' end;
end;
$$;
revoke all on function public.e2ee_sign_out_member_device(uuid, uuid[], text)
  from public, anon;
grant execute on function public.e2ee_sign_out_member_device(uuid, uuid[], text)
  to authenticated;

notify pgrst, 'reload schema';
