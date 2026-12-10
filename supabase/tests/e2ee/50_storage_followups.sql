-- 20261209140000_e2ee_storage_followups.sql
select pg_temp.as_owner();
insert into storage.objects (bucket_id, name, owner_id, user_metadata) values
  ('avdok-files', 'fileManager/e2ee-f1/old.pdf', 'e2ee0000-0000-4000-8000-0000000000a2', null),
  ('avdok-files', 'fileManager/e2ee-f2/theirs.pdf', 'e2ee0000-0000-4000-8000-0000000000a3', null);
select pg_temp.check((select roles::text from pg_policies where schemaname = 'storage' and policyname = 'avdok-files insert') = '{authenticated}', 'insert rule still for signed-in users');

-- Firm with room: uploads as before.
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
insert into storage.objects (bucket_id, name, owner_id) values ('avdok-files', 'fileManager/e2ee-f1/new1.pdf', 'e2ee0000-0000-4000-8000-0000000000a1');
select pg_temp.check(true, 'upload with room works');

-- Firm over its storage limit.
select pg_temp.as_owner();
update public.firms set allocated_storage = 1, used_storage = 999999 where id = 'e2ee0000-0000-4000-8000-0000000000f1';
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
select pg_temp.check(not app.storage_can_upload(), 'over the limit');
-- New files still refused, encrypted or not.
select pg_temp.expect_error($q$insert into storage.objects (bucket_id, name, owner_id) values ('avdok-files', 'fileManager/e2ee-f1/new2.pdf', 'e2ee0000-0000-4000-8000-0000000000a1')$q$, '%row-level security%');
select pg_temp.expect_error($q$insert into storage.objects (bucket_id, name, owner_id, user_metadata) values ('avdok-files', 'fileManager/e2ee-f1/new3.pdf', 'e2ee0000-0000-4000-8000-0000000000a1', '{"e2ee":"1"}')$q$, '%row-level security%');
-- Replacing an existing firm file with its encrypted version is allowed...
select pg_temp.check(app.storage_replaces_with_encrypted('avdok-files', 'fileManager/e2ee-f1/old.pdf', '{"e2ee":"1"}'), 'encrypted replace of own file');
-- ...but not as plaintext, not a missing file, not another firm's file.
select pg_temp.check(not app.storage_replaces_with_encrypted('avdok-files', 'fileManager/e2ee-f1/old.pdf', '{}'), 'plain replace refused');
select pg_temp.check(not app.storage_replaces_with_encrypted('avdok-files', 'fileManager/e2ee-f1/nope.pdf', '{"e2ee":"1"}'), 'missing file refused');
select pg_temp.check(not app.storage_replaces_with_encrypted('avdok-files', 'fileManager/e2ee-f2/theirs.pdf', '{"e2ee":"1"}'), 'other firm file refused');
select pg_temp.check(not app.storage_replaces_with_encrypted('main', 'fileManager/e2ee-f1/old.pdf', '{"e2ee":"1"}'), 'other bucket refused');

-- firm_object_keys: server only, lists exactly the firm's stamped files.
select pg_temp.expect_error($q$select public.firm_object_keys('e2ee0000-0000-4000-8000-0000000000f1')$q$, '%permission denied%');
select pg_temp.as_owner();
select pg_temp.check((select array_agg(k order by k) from public.firm_object_keys('e2ee0000-0000-4000-8000-0000000000f1') k)
  = array['fileManager/e2ee-f1/new1.pdf', 'fileManager/e2ee-f1/old.pdf'], 'firm files listed');
select pg_temp.check(has_function_privilege('service_role', 'public.firm_object_keys(uuid)', 'execute'), 'service role may call it');

-- Nightly orphan cleanup skips encrypted firms and encrypted files.
select pg_temp.as_owner();
insert into storage.objects (bucket_id, name, owner_id, user_metadata, created_at, updated_at) values
  ('avdok-files', 'expenses/e2ee-f1/pending-receipt.jpg', 'e2ee0000-0000-4000-8000-0000000000a2', null, now() - interval '10 days', now() - interval '10 days'),
  ('avdok-files', 'expenses/e2ee-f2/orphan.jpg', 'e2ee0000-0000-4000-8000-0000000000a3', null, now() - interval '10 days', now() - interval '10 days'),
  ('avdok-files', 'expenses/e2ee-f2/sealed.jpg', 'e2ee0000-0000-4000-8000-0000000000a3', '{"e2ee":"1"}', now() - interval '10 days', now() - interval '10 days');
-- Firm 1 not encrypted yet: an unreferenced file is an orphan, as before.
select pg_temp.check(exists (select 1 from public.find_orphan_storage_objects('avdok-files', '3 days', 100000) o where o.name = 'expenses/e2ee-f1/pending-receipt.jpg'), 'plain firm: orphan found as before');
select pg_temp.check(exists (select 1 from public.find_orphan_storage_objects('avdok-files', '3 days', 100000) o where o.name = 'expenses/e2ee-f2/orphan.jpg'), 'other plain firm: orphan found');
select pg_temp.check(not exists (select 1 from public.find_orphan_storage_objects('avdok-files', '3 days', 100000) o where o.name = 'expenses/e2ee-f2/sealed.jpg'), 'encrypted file never an orphan');
-- Firm 1 starts encrypting: its files are left alone.
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
insert into public.e2ee_user_keys (user_id, public_key, wrapped_private_key, kdf)
  values ('e2ee0000-0000-4000-8000-0000000000a1', 'pkA', 'wA', '{"alg":"argon2id"}');
select public.e2ee_create_firm_key(1, 'sealedA1', 'recov1');
select public.e2ee_set_state('migrating');
select pg_temp.as_owner();
select pg_temp.check(not exists (select 1 from public.find_orphan_storage_objects('avdok-files', '3 days', 100000) o where o.name = 'expenses/e2ee-f1/pending-receipt.jpg'), 'encrypted firm: files never orphans');
select pg_temp.check(exists (select 1 from public.find_orphan_storage_objects('avdok-files', '3 days', 100000) o where o.name = 'expenses/e2ee-f2/orphan.jpg'), 'other firms unaffected');
select pg_temp.check(not has_function_privilege('authenticated', 'public.find_orphan_storage_objects(text, interval, integer)', 'execute'), 'cleanup still not callable by app users');
