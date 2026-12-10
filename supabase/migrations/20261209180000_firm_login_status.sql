-- Admins: which members of their firm still have the starting password
-- (user metadata must_change_password, set by create_user and by the
-- 2026-12-09 switch to password sign-in) or have never signed in. Shown as
-- a tag on the employee. Reads auth.users, so security definer, limited to
-- the caller's own firm and to admins.
create or replace function public.firm_login_status()
returns table (user_id uuid, never_signed_in boolean, starting_password boolean)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select au.id,
         au.last_sign_in_at is null,
         coalesce((au.raw_user_meta_data ->> 'must_change_password')::boolean, false)
    from public.users u
    join auth.users au on au.id = u.user_id
   where app.is_admin()
     and u.firm_id = app.my_firm()
     and not coalesce(u.row_deleted, false);
$$;

revoke all on function public.firm_login_status() from public, anon;
grant execute on function public.firm_login_status() to authenticated;
