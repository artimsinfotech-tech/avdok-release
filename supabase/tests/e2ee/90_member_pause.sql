-- Pause a member (20261209235500_member_pause.sql).
update auth.users set encrypted_password = extensions.crypt('admin-secret', extensions.gen_salt('bf'))
 where id = 'e2ee0000-0000-4000-8000-0000000000a1';
insert into auth.sessions (id, user_id, created_at, updated_at)
  values ('e2ee0000-0000-4000-8000-0000000005a2', 'e2ee0000-0000-4000-8000-0000000000a2', now(), now());

-- Password re-check: right, wrong, and locked after five wrong tries.
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
select pg_temp.check(public.verify_my_password('admin-secret') = 'ok', 'right password');
select pg_temp.check(public.verify_my_password('nope') = 'wrong', 'wrong password');
select pg_temp.check(public.verify_my_password('') = 'wrong', 'empty password');
select pg_temp.check(public.verify_my_password('admin-secret') = 'ok', 'right again resets');
select public.verify_my_password('x') from generate_series(1, 5);
select pg_temp.check(public.verify_my_password('admin-secret') = 'locked', 'locked after 5 wrong');
select pg_temp.as_owner();
delete from app.password_checks;

-- Nobody signed in can change the flag directly, not even an admin.
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
select pg_temp.expect_error($q$update public.users set paused = true where id = 'e2ee0000-0000-4000-8000-0000000000b2'$q$, '%Use Pause User%');
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a2');
select pg_temp.expect_error($q$update public.users set paused = true, paused_at = now() where user_id = auth.uid()$q$, '%Use Pause User%');
select pg_temp.check(not has_function_privilege('authenticated', 'public.member_set_paused(uuid, boolean)', 'execute'), 'members cannot call the pause');
select pg_temp.as_owner();

-- Ordinary edits of the row still work.
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
update public.users set city = 'Pune' where id = 'e2ee0000-0000-4000-8000-0000000000b2';
select pg_temp.as_owner();
select pg_temp.check((select city = 'Pune' from public.users where id = 'e2ee0000-0000-4000-8000-0000000000b2'), 'admin edit still works');

-- The member sees the firm before the pause.
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a2');
select pg_temp.check(app.my_firm() = 'e2ee0000-0000-4000-8000-0000000000f1', 'member in firm');
select pg_temp.as_owner();

-- Service role pauses: flag set, sessions gone.
set local role service_role;
select pg_temp.check(public.member_set_paused('e2ee0000-0000-4000-8000-0000000000b2', true), 'paused');
select pg_temp.check(not public.member_set_paused('e2ee0000-0000-4000-8000-0000000000ff', true), 'unknown member');
select pg_temp.as_owner();
select pg_temp.check((select paused and paused_at is not null from public.users where id = 'e2ee0000-0000-4000-8000-0000000000b2'), 'flag set');
select pg_temp.check((select count(*) from auth.sessions where user_id = 'e2ee0000-0000-4000-8000-0000000000a2') = 0, 'sessions ended');

-- Paused: outside the firm, own row still readable.
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a2');
select pg_temp.check(app.my_firm() is null, 'paused member has no firm');
select pg_temp.check((select count(*) from public.users where firm_id = 'e2ee0000-0000-4000-8000-0000000000f1') = 1, 'sees only own row');
select pg_temp.check((select paused from public.users where user_id = auth.uid()), 'sees own paused flag');
select pg_temp.as_owner();

-- Admin view is unchanged.
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
select pg_temp.check(app.is_admin() and app.my_firm() = 'e2ee0000-0000-4000-8000-0000000000f1', 'admin unaffected');
select pg_temp.check((select paused from public.users where id = 'e2ee0000-0000-4000-8000-0000000000b2'), 'admin sees paused');
select pg_temp.as_owner();

-- A paused admin is no admin.
update public.users set paused = true where id = 'e2ee0000-0000-4000-8000-0000000000b1';
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
select pg_temp.check(not app.is_admin() and app.my_firm() is null, 'paused admin has no rights');
select pg_temp.as_owner();
update public.users set paused = false where id = 'e2ee0000-0000-4000-8000-0000000000b1';

-- Resume.
set local role service_role;
select pg_temp.check(public.member_set_paused('e2ee0000-0000-4000-8000-0000000000b2', false), 'resumed');
select pg_temp.as_owner();
select pg_temp.check((select not paused and paused_at is null from public.users where id = 'e2ee0000-0000-4000-8000-0000000000b2'), 'flag cleared');
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a2');
select pg_temp.check(app.my_firm() = 'e2ee0000-0000-4000-8000-0000000000f1', 'member back in firm');
select pg_temp.as_owner();
