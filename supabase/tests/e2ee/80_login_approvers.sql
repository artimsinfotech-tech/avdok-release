-- Login approvers (20261209200000_e2ee_login_approvers.sql).
--
-- Designations: d1 (member) reports to dM (manager) reports to dS (senior).
-- dP is a peer designation reporting to dS too.
--   a1 admin · a2 member (d1) · a5 manager (dM, permission ON)
--   a6 senior (dS, permission ON via an employee row) · a7 peer (dP, ON)
--   a8 another member in d1 (permission ON: same level, cannot approve a2)

insert into auth.users (id, instance_id, aud, role, email) values
  ('e2ee0000-0000-4000-8000-0000000000a5', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'e2ee-mgr@test.invalid'),
  ('e2ee0000-0000-4000-8000-0000000000a6', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'e2ee-snr@test.invalid'),
  ('e2ee0000-0000-4000-8000-0000000000a7', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'e2ee-peer@test.invalid'),
  ('e2ee0000-0000-4000-8000-0000000000a8', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'e2ee-same@test.invalid');
insert into public.designation (id, firm_id, reports_to) values
  ('e2ee0000-0000-4000-8000-00000000d0d5', 'e2ee0000-0000-4000-8000-0000000000f1', '{}'),
  ('e2ee0000-0000-4000-8000-00000000d0d4', 'e2ee0000-0000-4000-8000-0000000000f1', array['e2ee0000-0000-4000-8000-00000000d0d5']::uuid[]),
  ('e2ee0000-0000-4000-8000-00000000d0d6', 'e2ee0000-0000-4000-8000-0000000000f1', array['e2ee0000-0000-4000-8000-00000000d0d5']::uuid[]);
update public.designation set reports_to = array['e2ee0000-0000-4000-8000-00000000d0d4']::uuid[]
 where id = 'e2ee0000-0000-4000-8000-0000000000d1';
insert into public.users (id, firm_id, user_id, name, email, admin, "user", designation_id, terminated) values
  ('e2ee0000-0000-4000-8000-0000000000b5', 'e2ee0000-0000-4000-8000-0000000000f1', 'e2ee0000-0000-4000-8000-0000000000a5', 'T Manager', 'e2ee-mgr@test.invalid',  false, true, 'e2ee0000-0000-4000-8000-00000000d0d4', false),
  ('e2ee0000-0000-4000-8000-0000000000b6', 'e2ee0000-0000-4000-8000-0000000000f1', 'e2ee0000-0000-4000-8000-0000000000a6', 'T Senior',  'e2ee-snr@test.invalid',  false, true, 'e2ee0000-0000-4000-8000-00000000d0d5', false),
  ('e2ee0000-0000-4000-8000-0000000000b7', 'e2ee0000-0000-4000-8000-0000000000f1', 'e2ee0000-0000-4000-8000-0000000000a7', 'T Peer',    'e2ee-peer@test.invalid', false, true, 'e2ee0000-0000-4000-8000-00000000d0d6', false),
  ('e2ee0000-0000-4000-8000-0000000000b8', 'e2ee0000-0000-4000-8000-0000000000f1', 'e2ee0000-0000-4000-8000-0000000000a8', 'T Same',    'e2ee-same@test.invalid', false, true, 'e2ee0000-0000-4000-8000-0000000000d1', false);
-- Permissions: manager and peer by designation; senior's designation row
-- is OFF but their own employee row turns it ON; d1 has it ON (for a8).
insert into public.permissions (id, firm_id, dsg_id, emp_id, manages_approval) values
  (gen_random_uuid(), 'e2ee0000-0000-4000-8000-0000000000f1', 'e2ee0000-0000-4000-8000-00000000d0d4', null, '{login_approval}'),
  (gen_random_uuid(), 'e2ee0000-0000-4000-8000-0000000000f1', 'e2ee0000-0000-4000-8000-00000000d0d5', null, '{}'),
  (gen_random_uuid(), 'e2ee0000-0000-4000-8000-0000000000f1', 'e2ee0000-0000-4000-8000-00000000d0d5', 'e2ee0000-0000-4000-8000-0000000000a6', '{login_approval}'),
  (gen_random_uuid(), 'e2ee0000-0000-4000-8000-0000000000f1', 'e2ee0000-0000-4000-8000-00000000d0d6', null, '{login_approval}'),
  (gen_random_uuid(), 'e2ee0000-0000-4000-8000-0000000000f1', 'e2ee0000-0000-4000-8000-0000000000d1', null, '{login_approval}');

set local session_replication_role = replica;
update public.firms set e2ee_state = 'on', e2ee_key_version = 1
 where id = 'e2ee0000-0000-4000-8000-0000000000f1';
insert into public.e2ee_firm_keys (firm_id, key_version, created_by)
  values ('e2ee0000-0000-4000-8000-0000000000f1', 1, 'e2ee0000-0000-4000-8000-0000000000a1');
-- Approved already: admin, manager, peer, same-level. Senior is NOT yet.
insert into public.e2ee_key_shares (firm_id, key_version, user_id, sealed_key, granted_by)
select 'e2ee0000-0000-4000-8000-0000000000f1', 1, u, 'x', 'e2ee0000-0000-4000-8000-0000000000a1'
from unnest(array['e2ee0000-0000-4000-8000-0000000000a1','e2ee0000-0000-4000-8000-0000000000a5',
                  'e2ee0000-0000-4000-8000-0000000000a7','e2ee0000-0000-4000-8000-0000000000a8']::uuid[]) u;
set local session_replication_role = origin;

-- Who may approve whom.
select pg_temp.check(app.e2ee_can_approve('e2ee0000-0000-4000-8000-0000000000a1', 'e2ee0000-0000-4000-8000-0000000000a2'), 'admin approves member');
select pg_temp.check(app.e2ee_can_approve('e2ee0000-0000-4000-8000-0000000000a5', 'e2ee0000-0000-4000-8000-0000000000a2'), 'manager approves member below');
select pg_temp.check(app.e2ee_can_approve('e2ee0000-0000-4000-8000-0000000000a6', 'e2ee0000-0000-4000-8000-0000000000a2'), 'senior (employee row ON) approves two levels down');
select pg_temp.check(not app.e2ee_can_approve('e2ee0000-0000-4000-8000-0000000000a7', 'e2ee0000-0000-4000-8000-0000000000a2'), 'peer branch cannot');
select pg_temp.check(not app.e2ee_can_approve('e2ee0000-0000-4000-8000-0000000000a8', 'e2ee0000-0000-4000-8000-0000000000a2'), 'same designation cannot');
select pg_temp.check(not app.e2ee_can_approve('e2ee0000-0000-4000-8000-0000000000a2', 'e2ee0000-0000-4000-8000-0000000000a5'), 'below cannot approve above');
select pg_temp.check(not app.e2ee_can_approve('e2ee0000-0000-4000-8000-0000000000a5', 'e2ee0000-0000-4000-8000-0000000000a1'), 'nobody but admins approves an admin');
select pg_temp.check(not app.e2ee_can_approve('e2ee0000-0000-4000-8000-0000000000a5', 'e2ee0000-0000-4000-8000-0000000000a5'), 'not oneself');
select pg_temp.check(not app.e2ee_can_approve('e2ee0000-0000-4000-8000-0000000000a5', 'e2ee0000-0000-4000-8000-0000000000a3'), 'not another firm');

-- Permission OFF by an employee row overrides the designation's ON.
insert into public.permissions (id, firm_id, dsg_id, emp_id, manages_approval, updated_at) values
  (gen_random_uuid(), 'e2ee0000-0000-4000-8000-0000000000f1', 'e2ee0000-0000-4000-8000-00000000d0d4', 'e2ee0000-0000-4000-8000-0000000000a5', '{}', now());
select pg_temp.check(not app.e2ee_can_approve('e2ee0000-0000-4000-8000-0000000000a5', 'e2ee0000-0000-4000-8000-0000000000a2'), 'employee row OFF wins');
delete from public.permissions where emp_id = 'e2ee0000-0000-4000-8000-0000000000a5';

-- The waiting member's list: admin + manager (approved). Senior is above
-- with the permission but not approved yet, so not listed.
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a2');
select pg_temp.check(
  (select array_agg(user_id::text order by user_id) from public.e2ee_my_approvers())
    = array['e2ee0000-0000-4000-8000-0000000000a1','e2ee0000-0000-4000-8000-0000000000a5'],
  'member sees admin + approved manager only');
select pg_temp.expect_error('select * from public.e2ee_approval_requests', '%permission denied%');
select pg_temp.expect_error('select public.e2ee_check_approver(''e2ee0000-0000-4000-8000-0000000000a2'', ''e2ee0000-0000-4000-8000-0000000000a5'')', '%permission denied%');
select pg_temp.as_owner();

-- The member asks the manager (the edge function writes this).
insert into public.e2ee_user_keys (user_id, public_key, wrapped_private_key, kdf)
  values ('e2ee0000-0000-4000-8000-0000000000a2', 'pkM1', 'wM', '{"alg":"login-v1"}');
insert into public.e2ee_approval_requests (user_id, firm_id, public_key, approver_id)
  values ('e2ee0000-0000-4000-8000-0000000000a2', 'e2ee0000-0000-4000-8000-0000000000f1', 'pkM1', 'e2ee0000-0000-4000-8000-0000000000a5');
select pg_temp.check(public.e2ee_check_approver('e2ee0000-0000-4000-8000-0000000000a2', 'e2ee0000-0000-4000-8000-0000000000a5'), 'service check: manager ok');
select pg_temp.check(not public.e2ee_check_approver('e2ee0000-0000-4000-8000-0000000000a2', 'e2ee0000-0000-4000-8000-0000000000a6'), 'service check: unapproved senior refused');
select pg_temp.check(not public.e2ee_check_approver('e2ee0000-0000-4000-8000-0000000000a2', 'e2ee0000-0000-4000-8000-0000000000a7'), 'service check: peer refused');

select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a2');
select pg_temp.check((select approver_name from public.e2ee_my_approval_request()) = 'T Manager', 'member sees whom they asked');
select pg_temp.as_owner();

-- Manager's list: only the members below (a2 and a8), with the request.
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a5');
select pg_temp.check(
  (select array_agg(user_id::text order by user_id) from public.e2ee_firm_members())
    = array['e2ee0000-0000-4000-8000-0000000000a2','e2ee0000-0000-4000-8000-0000000000a8'],
  'manager sees only members below');
select pg_temp.check((select requested_approver_name from public.e2ee_firm_members() where user_id = 'e2ee0000-0000-4000-8000-0000000000a2') = 'T Manager', 'request shown to manager');
select pg_temp.check((select approved_by_name from public.e2ee_firm_members() where user_id = 'e2ee0000-0000-4000-8000-0000000000a8') = 'T Admin', 'approved by shown');

-- Manager approves a2 the way the app writes it (on conflict do nothing,
-- which needs the row visible: 20261209220000). Twice is harmless.
-- Approving the peer: refused.
insert into public.e2ee_key_shares (firm_id, key_version, user_id, sealed_key, granted_by)
  values ('e2ee0000-0000-4000-8000-0000000000f1', 1, 'e2ee0000-0000-4000-8000-0000000000a2', 'x', 'e2ee0000-0000-4000-8000-0000000000a5')
  on conflict (firm_id, key_version, user_id) do nothing;
insert into public.e2ee_key_shares (firm_id, key_version, user_id, sealed_key, granted_by)
  values ('e2ee0000-0000-4000-8000-0000000000f1', 1, 'e2ee0000-0000-4000-8000-0000000000a2', 'x', 'e2ee0000-0000-4000-8000-0000000000a5')
  on conflict (firm_id, key_version, user_id) do nothing;
select pg_temp.expect_error($q$insert into public.e2ee_key_shares (firm_id, key_version, user_id, sealed_key, granted_by)
  values ('e2ee0000-0000-4000-8000-0000000000f1', 1, 'e2ee0000-0000-4000-8000-0000000000a6', 'x', 'e2ee0000-0000-4000-8000-0000000000a5')$q$, '%row-level security%');
select pg_temp.as_owner();
select pg_temp.check((select granted_by from public.e2ee_key_shares where user_id = 'e2ee0000-0000-4000-8000-0000000000a2') = 'e2ee0000-0000-4000-8000-0000000000a5', 'approved by the manager');

-- A member without the permission sees nobody.
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a2');
select pg_temp.check((select count(*) from public.e2ee_firm_members()) = 0, 'no permission: empty list');
select pg_temp.as_owner();

-- Admin sees everyone of the firm, with who approved.
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
select pg_temp.check((select approved_by_name from public.e2ee_firm_members() where user_id = 'e2ee0000-0000-4000-8000-0000000000a2') = 'T Manager', 'admin sees approved by manager');
select pg_temp.as_owner();

-- Profile details in both lists (20261209210000).
update public.designation set designation_name = 'Manager' where id = 'e2ee0000-0000-4000-8000-00000000d0d4';
update public.users set user_image = 'users/mgr.jpg' where user_id = 'e2ee0000-0000-4000-8000-0000000000a5';
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
select pg_temp.check((select designation_name from public.e2ee_firm_members() where user_id = 'e2ee0000-0000-4000-8000-0000000000a5') = 'Manager', 'designation in member list');
select pg_temp.check((select user_image from public.e2ee_firm_members() where user_id = 'e2ee0000-0000-4000-8000-0000000000a5') = 'users/mgr.jpg', 'image in member list');
select pg_temp.as_owner();
