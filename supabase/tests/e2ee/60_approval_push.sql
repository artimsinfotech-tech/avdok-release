-- A member's new key no longer tells every admin (20261209200000 drops the
-- trigger): the member chooses one approver instead (80_login_approvers).
set local session_replication_role = replica;
update public.firms set e2ee_state = 'on', e2ee_key_version = 1
 where id = 'e2ee0000-0000-4000-8000-0000000000f1';
set local session_replication_role = origin;

select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a2');
insert into public.e2ee_user_keys (user_id, public_key, wrapped_private_key, kdf)
  values ('e2ee0000-0000-4000-8000-0000000000a2', 'pkM0', 'wM', '{"alg":"login-v1"}');
select pg_temp.as_owner();
select pg_temp.check(
  (select count(*) from net.http_request_queue
    where url like '%/functions/v1/e2ee-approval-email'
      and convert_from(body, 'utf8')::jsonb ->> 'user_id' = 'e2ee0000-0000-4000-8000-0000000000a2') = 0,
  'no broadcast on a new key');
delete from public.e2ee_user_keys where user_id = 'e2ee0000-0000-4000-8000-0000000000a2';
