-- Key management (20261209100000_e2ee_keys.sql).

-- Member sets up their own key pair; cannot write anyone else's.
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a2');
insert into public.e2ee_user_keys (user_id, public_key, wrapped_private_key, kdf)
  values ('e2ee0000-0000-4000-8000-0000000000a2', 'pkM', 'wM', '{"alg":"argon2id"}');
select pg_temp.expect_error($q$
  insert into public.e2ee_user_keys (user_id, public_key, wrapped_private_key, kdf)
  values ('e2ee0000-0000-4000-8000-0000000000a1', 'x', 'x', '{}')$q$, '%row-level security%');
select pg_temp.check((select count(*) from public.e2ee_user_keys) = 1, 'member sees only own key row');
-- A member cannot create the firm key.
select pg_temp.expect_error($q$select public.e2ee_create_firm_key(1, 's', 'r')$q$, '%Only a firm admin%');

-- Admin: key first, then the firm key.
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
select pg_temp.expect_error($q$select public.e2ee_create_firm_key(1, 's', 'r')$q$, '%set up your encryption keys first%');
insert into public.e2ee_user_keys (user_id, public_key, wrapped_private_key, kdf)
  values ('e2ee0000-0000-4000-8000-0000000000a1', 'pkA', 'wA', '{"alg":"argon2id"}');
select pg_temp.expect_error($q$select public.e2ee_create_firm_key(2, 's', 'r')$q$, '%e2ee_key_exists%');
select public.e2ee_create_firm_key(1, 'sealedA1', 'recov1');
select pg_temp.expect_error($q$select public.e2ee_create_firm_key(1, 's', 'r')$q$, '%e2ee_key_exists%');
select pg_temp.check((select e2ee_key_version from public.firms where id = 'e2ee0000-0000-4000-8000-0000000000f1') = 1, 'firm key version is 1');
select pg_temp.check((select count(*) from public.e2ee_key_shares) = 1, 'admin holds one share');
select pg_temp.check((select wrapped_key from public.e2ee_recovery) = 'recov1', 'admin reads recovery copy');
-- Direct writes to the registry are refused.
select pg_temp.expect_error($q$insert into public.e2ee_firm_keys (firm_id, key_version) values ('e2ee0000-0000-4000-8000-0000000000f1', 9)$q$, '%permission denied%');

-- Members list: current members with logins only, own firm only.
select pg_temp.check((select count(*) from public.e2ee_firm_members()) = 2, 'members list has admin + member (not terminated, not other firm)');
select pg_temp.check((select has_current_key from public.e2ee_firm_members() where user_id = 'e2ee0000-0000-4000-8000-0000000000a1'), 'admin has current key');
select pg_temp.check((select not has_current_key and public_key = 'pkM' from public.e2ee_firm_members() where user_id = 'e2ee0000-0000-4000-8000-0000000000a2'), 'member waits with public key');

-- Shares: admin grants to a current member only.
insert into public.e2ee_key_shares (firm_id, key_version, user_id, sealed_key)
  values ('e2ee0000-0000-4000-8000-0000000000f1', 1, 'e2ee0000-0000-4000-8000-0000000000a2', 'sealedM1');
select pg_temp.expect_error($q$insert into public.e2ee_key_shares (firm_id, key_version, user_id, sealed_key) values ('e2ee0000-0000-4000-8000-0000000000f1', 1, 'e2ee0000-0000-4000-8000-0000000000a4', 'x')$q$, '%row-level security%');
select pg_temp.expect_error($q$insert into public.e2ee_key_shares (firm_id, key_version, user_id, sealed_key) values ('e2ee0000-0000-4000-8000-0000000000f1', 1, 'e2ee0000-0000-4000-8000-0000000000a3', 'x')$q$, '%row-level security%');
select pg_temp.expect_error($q$insert into public.e2ee_key_shares (firm_id, key_version, user_id, sealed_key, granted_by) values ('e2ee0000-0000-4000-8000-0000000000f1', 1, 'e2ee0000-0000-4000-8000-0000000000a2', 'x', 'e2ee0000-0000-4000-8000-0000000000a2')$q$, '%');
select pg_temp.check((select has_current_key from public.e2ee_firm_members() where user_id = 'e2ee0000-0000-4000-8000-0000000000a2'), 'member now has current key');

-- Member: sees own share only, no recovery, no members list, cannot grant.
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a2');
select pg_temp.check((select count(*) from public.e2ee_key_shares) = 1, 'member sees one share');
select pg_temp.check((select sealed_key from public.e2ee_key_shares) = 'sealedM1', 'member sees own share');
select pg_temp.check((select count(*) from public.e2ee_recovery) = 0, 'member cannot read recovery');
select pg_temp.check((select count(*) from public.e2ee_firm_members()) = 0, 'member gets no members list');
select pg_temp.check((select count(*) from public.e2ee_firm_keys) = 1, 'member sees firm key registry');
select pg_temp.expect_error($q$insert into public.e2ee_key_shares (firm_id, key_version, user_id, sealed_key) values ('e2ee0000-0000-4000-8000-0000000000f1', 1, 'e2ee0000-0000-4000-8000-0000000000a2', 'x')$q$, '%');
select pg_temp.expect_error($q$select public.e2ee_set_state('migrating')$q$, '%Only a firm admin%');

-- Other firm's admin sees nothing of firm 1.
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a3');
select pg_temp.check((select count(*) from public.e2ee_key_shares) = 0, 'other firm sees no shares');
select pg_temp.check((select count(*) from public.e2ee_firm_keys) = 0, 'other firm sees no keys');
select pg_temp.check((select count(*) from public.e2ee_recovery) = 0, 'other firm sees no recovery');

-- A new key pair (forgotten password) drops the member's shares.
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a2');
update public.e2ee_user_keys set public_key = 'pkM2' where user_id = 'e2ee0000-0000-4000-8000-0000000000a2';
select pg_temp.check((select count(*) from public.e2ee_key_shares) = 0, 'new key pair drops shares');
-- Same key again (password change only) keeps shares.
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
insert into public.e2ee_key_shares (firm_id, key_version, user_id, sealed_key)
  values ('e2ee0000-0000-4000-8000-0000000000f1', 1, 'e2ee0000-0000-4000-8000-0000000000a2', 'sealedM2');
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a2');
update public.e2ee_user_keys set wrapped_private_key = 'wM3' where user_id = 'e2ee0000-0000-4000-8000-0000000000a2';
select pg_temp.check((select count(*) from public.e2ee_key_shares) = 1, 'password change keeps shares');

-- State changes only through e2ee_set_state; direct writes are ignored.
select pg_temp.as_owner();
update public.firms set e2ee_state = 'on', e2ee_key_version = 7 where id = 'e2ee0000-0000-4000-8000-0000000000f1';
select pg_temp.check((select e2ee_state = 'off' and e2ee_key_version = 1 from public.firms where id = 'e2ee0000-0000-4000-8000-0000000000f1'), 'direct state write ignored');
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
select pg_temp.expect_error($q$select public.e2ee_set_state('on')$q$, '%Cannot move encryption from off to on%');
select public.e2ee_set_state('migrating');
select pg_temp.as_owner();
select pg_temp.check((select e2ee_state from public.firms where id = 'e2ee0000-0000-4000-8000-0000000000f1') = 'migrating', 'state is migrating');
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
select public.e2ee_set_state('off');
select public.e2ee_set_state('migrating');

-- Terminating a member removes their access.
select pg_temp.as_owner();
update public.users set terminated = true where id = 'e2ee0000-0000-4000-8000-0000000000b2';
select pg_temp.check((select count(*) from public.e2ee_key_shares where user_id = 'e2ee0000-0000-4000-8000-0000000000a2') = 0, 'termination drops shares');

-- Kill switch: readable, not writable.
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
select pg_temp.check((select mode from public.e2ee_rollout) in ('paused', 'on'), 'rollout has a valid mode');
select pg_temp.expect_error($q$update public.e2ee_rollout set mode = 'on'$q$, '%permission denied%');
select pg_temp.as_owner();
