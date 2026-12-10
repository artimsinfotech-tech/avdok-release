-- Member Approvals cards (owner, 2026-12-10): the approver ("Approved by" /
-- "Asked ... to approve") shows with photo + designation, the signed-in user
-- is no longer listed, and each member's signed-in devices can be listed.

drop function if exists public.e2ee_firm_members();
create function public.e2ee_firm_members()
returns table (
  member_id uuid, user_id uuid, name text, email text, is_admin boolean,
  public_key text, key_updated_at timestamptz, has_current_key boolean,
  approved_by uuid, approved_by_name text, approved_at timestamptz,
  requested_approver uuid, requested_approver_name text,
  requested_at timestamptz, user_image text, designation_name text,
  approved_by_image text, approved_by_designation text,
  requested_approver_image text, requested_approver_designation text
)
language sql stable security definer
set search_path = public, pg_temp
as $$
  with me as (
    select app.is_admin() as admin, app.my_firm() as firm
  )
  select u.id, u.user_id, u.name, u.email,
         coalesce(u.admin, false) or coalesce(u.admin_advocate, false)
           or u.designation_id is null,
         k.public_key, k.updated_at,
         s.user_id is not null,
         s.granted_by,
         g.name,
         s.created_at,
         r.approver_id,
         q.name,
         r.requested_at,
         u.user_image,
         d.designation_name,
         g.user_image, gd.designation_name,
         q.user_image, qd.designation_name
  from me
  join public.users u on u.firm_id = me.firm
  join public.firms f on f.id = u.firm_id
  left join public.designation d on d.id = u.designation_id
  left join public.e2ee_user_keys k on k.user_id = u.user_id
  left join public.e2ee_key_shares s
    on s.firm_id = u.firm_id and s.user_id = u.user_id
   and s.key_version = f.e2ee_key_version
  left join public.e2ee_approval_requests r
    on r.user_id = u.user_id and r.public_key = k.public_key
  left join lateral (
    select x.name, x.user_image, x.designation_id from public.users x
    where x.user_id = s.granted_by order by x.created_at limit 1
  ) g on true
  left join public.designation gd on gd.id = g.designation_id
  left join lateral (
    select x.name, x.user_image, x.designation_id from public.users x
    where x.user_id = r.approver_id order by x.created_at limit 1
  ) q on true
  left join public.designation qd on qd.id = q.designation_id
  where u.user_id is not null
    and u.user_id <> auth.uid()
    and not coalesce(u.row_deleted, false)
    and not coalesce(u.terminated, false)
    and (me.admin or app.e2ee_can_approve(auth.uid(), u.user_id))
  order by u.name;
$$;
grant execute on function public.e2ee_firm_members() to authenticated;

-- Signed-in devices of one member, for the approver who may approve them.
create or replace function public.e2ee_member_devices(p_user uuid)
returns table (device_name text, device_type text, platform text,
               last_active_at timestamptz)
language sql stable security definer
set search_path = ''
as $$
  select coalesce(d.device_name, 'Avdok app'), d.device_type, d.platform,
         max(coalesce(s.refreshed_at at time zone 'utc', s.updated_at,
                      s.created_at))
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
grant execute on function public.e2ee_member_devices(uuid) to authenticated;
