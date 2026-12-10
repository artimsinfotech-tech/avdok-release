-- Sign-up asks, before sending the verification code, whether the email
-- already has a confirmed account (then the app opens Log in instead).
-- An account that was never confirmed does not count: its owner can verify
-- again. Callable before signing in, so anon may run it.
create or replace function public.email_is_registered(p_email text)
returns boolean
language sql
security definer
set search_path = public, auth
stable
as $$
  select exists (
    select 1
    from auth.users
    where lower(email) = lower(trim(p_email))
      and email_confirmed_at is not null
      and deleted_at is null
  );
$$;

revoke all on function public.email_is_registered(text) from public;
grant execute on function public.email_is_registered(text) to anon, authenticated;
