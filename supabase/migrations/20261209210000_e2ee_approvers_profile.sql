-- Photos and designations in the approval lists (owner, 2026-12-09):
-- the approver picker on the waiting screen and Member Approvals show each
-- person's profile image and designation. users.user_image is a storage
-- path read through the app's decrypting image helpers.

drop function if exists public.e2ee_my_approvers();
create function public.e2ee_my_approvers()
returns table (user_id uuid, name text, email text, is_admin boolean,
               user_image text, designation_name text)
language sql stable security definer
set search_path = public, pg_temp
as $$
  select distinct on (u.user_id)
         u.user_id, u.name, u.email,
         coalesce(u.admin, false) or coalesce(u.admin_advocate, false)
           or u.designation_id is null,
         u.user_image,
         d.designation_name
  from public.users u
  left join public.designation d on d.id = u.designation_id
  where u.firm_id = app.my_firm()
    and u.user_id is not null
    and u.user_id <> auth.uid()
    and not coalesce(u.row_deleted, false)
    and not coalesce(u.terminated, false)
    and app.e2ee_can_approve(u.user_id, auth.uid())
    and app.e2ee_has_current_share(u.user_id)
  order by u.user_id, u.created_at;
$$;
grant execute on function public.e2ee_my_approvers() to authenticated;

drop function if exists public.e2ee_firm_members();
create function public.e2ee_firm_members()
returns table (
  member_id uuid, user_id uuid, name text, email text, is_admin boolean,
  public_key text, key_updated_at timestamptz, has_current_key boolean,
  approved_by uuid, approved_by_name text, approved_at timestamptz,
  requested_approver uuid, requested_approver_name text,
  requested_at timestamptz, user_image text, designation_name text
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
         (select g.name from public.users g
          where g.user_id = s.granted_by order by g.created_at limit 1),
         s.created_at,
         r.approver_id,
         (select q.name from public.users q
          where q.user_id = r.approver_id order by q.created_at limit 1),
         r.requested_at,
         u.user_image,
         d.designation_name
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
  where u.user_id is not null
    and not coalesce(u.row_deleted, false)
    and not coalesce(u.terminated, false)
    and (me.admin or app.e2ee_can_approve(auth.uid(), u.user_id))
  order by u.name;
$$;
grant execute on function public.e2ee_firm_members() to authenticated;
