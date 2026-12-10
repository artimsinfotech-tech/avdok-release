-- Stored files (20261209120000_e2ee_files.sql). Objects are inserted the
-- way the storage API writes them: owner = uploader, firm stamped by trigger.
select pg_temp.as_owner();
insert into storage.objects (bucket_id, name, owner_id, user_metadata) values
  ('avdok-files', 'fileManager/e2ee-f1/a.pdf', 'e2ee0000-0000-4000-8000-0000000000a1', null),
  ('avdok-files', 'fileManager/e2ee-f1/b.png', 'e2ee0000-0000-4000-8000-0000000000a1', '{"e2ee":"1"}'),
  ('avdok-files', 'expenses/e2ee-f1/c.jpg',    'e2ee0000-0000-4000-8000-0000000000a2', null),
  ('avdok-files', 'fileManager/e2ee-f2/d.pdf', 'e2ee0000-0000-4000-8000-0000000000a3', null);
select pg_temp.check((select user_metadata->>'firm_id' from storage.objects where name = 'fileManager/e2ee-f1/b.png') = 'e2ee0000-0000-4000-8000-0000000000f1'
  and (select user_metadata->>'e2ee' from storage.objects where name = 'fileManager/e2ee-f1/b.png') = '1', 'stamp keeps the e2ee mark next to firm_id');

-- Admin of firm 1 sees its two plain files, in name order, paged.
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
select pg_temp.check((select array_agg(n) from public.e2ee_files_to_migrate(null, 10) n)
  = array['expenses/e2ee-f1/c.jpg', 'fileManager/e2ee-f1/a.pdf'], 'plain files of my firm');
select pg_temp.check((select array_agg(n) from public.e2ee_files_to_migrate('expenses/e2ee-f1/c.jpg', 10) n)
  = array['fileManager/e2ee-f1/a.pdf'], 'paging after a name');
select pg_temp.check(public.e2ee_firm_unencrypted_rows() >= 2, 'files count as unfinished');
-- A member gets nothing; another firm's admin only its own.
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a2');
select pg_temp.check((select count(*) from public.e2ee_files_to_migrate(null, 10)) = 0, 'member: no list');
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a3');
select pg_temp.check((select array_agg(n) from public.e2ee_files_to_migrate(null, 10) n) = array['fileManager/e2ee-f2/d.pdf'], 'other firm: own files only');

-- Re-uploading encrypted (the app sends metadata e2ee=1): done, firm kept.
select pg_temp.as_owner();
update storage.objects set user_metadata = '{"e2ee":"1"}'
  where name in ('fileManager/e2ee-f1/a.pdf', 'expenses/e2ee-f1/c.jpg');
select pg_temp.check((select count(*) from storage.objects where name like '%/e2ee-f1/%'
  and user_metadata->>'firm_id' = 'e2ee0000-0000-4000-8000-0000000000f1') = 3, 'firm kept on re-upload');
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
select pg_temp.check((select count(*) from public.e2ee_files_to_migrate(null, 10)) = 0, 'nothing left after encrypting');
select pg_temp.as_owner();
select pg_temp.check(app.e2ee_firm_plain_files('e2ee0000-0000-4000-8000-0000000000f1') = 0, 'firm 1 files all encrypted');
