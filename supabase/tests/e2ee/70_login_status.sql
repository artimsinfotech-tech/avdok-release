-- firm_login_status (20261209180000_firm_login_status.sql).
update auth.users set raw_user_meta_data = '{"must_change_password": true}', last_sign_in_at = null
 where id = 'e2ee0000-0000-4000-8000-0000000000a2';
update auth.users set raw_user_meta_data = '{}', last_sign_in_at = now()
 where id = 'e2ee0000-0000-4000-8000-0000000000a1';

select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
select pg_temp.check((select count(*) from public.firm_login_status()) = 3, 'admin sees own firm members (incl. terminated row, not the other firm)');
select pg_temp.check((select starting_password and never_signed_in from public.firm_login_status() where user_id = 'e2ee0000-0000-4000-8000-0000000000a2'), 'member flagged');
select pg_temp.check((select not starting_password and not never_signed_in from public.firm_login_status() where user_id = 'e2ee0000-0000-4000-8000-0000000000a1'), 'admin not flagged');

select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a2');
select pg_temp.check((select count(*) from public.firm_login_status()) = 0, 'members see nothing');
select pg_temp.as_owner();
