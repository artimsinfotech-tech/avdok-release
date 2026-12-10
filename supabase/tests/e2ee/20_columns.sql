-- Encrypted columns, guard, server computations, search, migration support
-- (20261209110000_e2ee_columns.sql, 20261209230000_e2ee_per_column.sql,
-- 20261209235000_e2ee_drop_format1.sql: one ciphertext per column;
-- 'e2.1.AAA…' below stands for one).

-- Registry is complete and every table got its columns and guard.
select pg_temp.check((select count(distinct table_name) from public.e2ee_encrypted_columns) = 9, '9 encrypted tables');
select pg_temp.check((select count(*) from information_schema.columns where table_schema = 'public' and column_name = 'enc') = 0, 'old format column gone');
select pg_temp.check(to_regprocedure('public.e2ee_firm_legacy_rows()') is null and to_regprocedure('public.e2ee_notify_waiting()') is null, 'old functions gone');
select pg_temp.check((select count(*) from pg_trigger where tgname = 'zz_e2ee_guard_biu') = 9, 'guard on 9 tables');
select pg_temp.check(not exists (select 1 from public.e2ee_encrypted_columns where (table_name, column_name) in (
  ('invoice','grand_total'), ('invoice','receipt_amount'), ('receipt_payment','payment_amount'),
  ('receipt_payment','per_invoice_payment'), ('expenses','payment_amount'), ('expenses','credit_payment_history'))
  or table_name in ('recurring_expense_header', 'clients')), 'server-computed columns stay plaintext');
select pg_temp.check((select count(*) from public.e2ee_encrypted_columns c
  where not exists (select 1 from information_schema.columns i
    where i.table_schema = 'public' and i.table_name = c.table_name and i.column_name = c.column_name)) = 0,
  'every registered column exists');
select pg_temp.check((select command from cron.job where jobname = 'Recuring Expence') like '%to_jsonb(reh.recuring_amount)%', 'cron writes expence_amount as jsonb');
select pg_temp.check((select string_agg(data_type, ',' order by column_name) from information_schema.columns
  where table_schema = 'public' and ((table_name = 'cases' and column_name in ('case_filling_date', 'decision_date'))
    or (table_name = 'invoice' and column_name = 'tds_percentage') or (table_name = 'expenses' and column_name = 'expence_amount')))
  = 'jsonb,jsonb,jsonb,jsonb', 'non-text encrypted columns are jsonb');

-- ── Firm not encrypted: everything as before ──
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
insert into public.invoice (id, firm_id, client_id, invoice_number, invoice_date, grand_total, items, subject)
  values ('e2ee0000-0000-4000-8000-000000000101', 'e2ee0000-0000-4000-8000-0000000000f1',
          'e2ee0000-0000-4000-8000-0000000000c1', 'T-1', now(), 1000, '[]', 'Fees');
select pg_temp.as_owner();
select pg_temp.check((select balance::numeric from public.clients where id = 'e2ee0000-0000-4000-8000-0000000000c1') = 1000, 'balance computed (off)');
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
insert into public.receipt_payment (id, firm_id, client_id, payment_date, payment_amount, per_invoice_payment, summary)
  values ('e2ee0000-0000-4000-8000-000000000201', 'e2ee0000-0000-4000-8000-0000000000f1',
          'e2ee0000-0000-4000-8000-0000000000c1', now(), 400,
          '[{"invoice_id":"e2ee0000-0000-4000-8000-000000000101","amount":400}]', 'Cheque');
select pg_temp.as_owner();
select pg_temp.check((select receipt_amount from public.invoice where id = 'e2ee0000-0000-4000-8000-000000000101') = 400, 'receipt amount computed (off)');
select pg_temp.check((select balance::numeric from public.clients where id = 'e2ee0000-0000-4000-8000-0000000000c1') = 600, 'balance after receipt (off)');
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
insert into public.expenses (id, firm_id, date, purchase_type, expence_amount, credit_payment_history)
  values ('e2ee0000-0000-4000-8000-000000000301', 'e2ee0000-0000-4000-8000-0000000000f1', now(), 'Credit', '500',
          '[{"amount":120}]');
-- (the credit trigger runs on update only)
update public.expenses set credit_payment_history = '[{"amount":120},{"amount":30}]'
  where id = 'e2ee0000-0000-4000-8000-000000000301';
select pg_temp.as_owner();
select pg_temp.check((select payment_amount from public.expenses where id = 'e2ee0000-0000-4000-8000-000000000301') = 150, 'credit paid computed (off)');

insert into public.cases (id, firm_id, case_status, case_number, applicant_name)
  values ('e2ee0000-0000-4000-8000-000000000400', 'e2ee0000-0000-4000-8000-0000000000f1', 'Ongoing', 'OS 9/2020', 'Old Party');

-- ── Admin turns encryption on (migrating) ──
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
insert into public.e2ee_user_keys (user_id, public_key, wrapped_private_key, kdf)
  values ('e2ee0000-0000-4000-8000-0000000000a1', 'pkA', 'wA', '{"alg":"argon2id"}');
select public.e2ee_create_firm_key(1, 'sealedA1', 'recov1');
select public.e2ee_set_state('migrating');

-- An admin can replace the recovery key; a member cannot touch it.
update public.e2ee_recovery set wrapped_key = 'recov1-new', created_by = 'e2ee0000-0000-4000-8000-0000000000a1'
  where firm_id = 'e2ee0000-0000-4000-8000-0000000000f1' and key_version = 1;
insert into public.e2ee_recovery (firm_id, key_version, wrapped_key, created_by)
  values ('e2ee0000-0000-4000-8000-0000000000f1', 1, 'recov1-newer', 'e2ee0000-0000-4000-8000-0000000000a1')
  on conflict (firm_id, key_version) do update set wrapped_key = excluded.wrapped_key, created_by = excluded.created_by;
select pg_temp.check((select wrapped_key from public.e2ee_recovery where firm_id = 'e2ee0000-0000-4000-8000-0000000000f1') = 'recov1-newer', 'admin replaced recovery key');
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a2');
select pg_temp.check((select count(*) from public.e2ee_recovery) = 0, 'member cannot read recovery');
update public.e2ee_recovery set wrapped_key = 'evil';
select pg_temp.as_owner();
select pg_temp.check((select wrapped_key from public.e2ee_recovery where firm_id = 'e2ee0000-0000-4000-8000-0000000000f1') = 'recov1-newer', 'member cannot change recovery');
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');

-- Plaintext is refused, ciphertext columns are accepted.
select pg_temp.expect_error($q$insert into public.invoice (id, firm_id, client_id, invoice_number, invoice_date, grand_total, subject)
  values ('e2ee0000-0000-4000-8000-000000000102', 'e2ee0000-0000-4000-8000-0000000000f1', 'e2ee0000-0000-4000-8000-0000000000c1', 'T-2', now(), 5, 'Secret')$q$,
  '%e2ee_plaintext_rejected%invoice.subject%');
-- Something that only looks like ciphertext is plaintext.
select pg_temp.expect_error($q$insert into public.invoice (id, firm_id, client_id, invoice_number, invoice_date, grand_total, subject)
  values ('e2ee0000-0000-4000-8000-000000000102', 'e2ee0000-0000-4000-8000-0000000000f1', 'e2ee0000-0000-4000-8000-0000000000c1', 'T-2', now(), 5, 'e2.1.short')$q$,
  '%e2ee_plaintext_rejected%invoice.subject%');
-- jsonb columns: a JSON number is plaintext, a JSON string of ciphertext is not.
select pg_temp.expect_error($q$insert into public.invoice (id, firm_id, client_id, invoice_number, invoice_date, grand_total, tds_percentage)
  values ('e2ee0000-0000-4000-8000-000000000102', 'e2ee0000-0000-4000-8000-0000000000f1', 'e2ee0000-0000-4000-8000-0000000000c1', 'T-2', now(), 5, '10')$q$,
  '%e2ee_plaintext_rejected%invoice.tds_percentage%');
-- Amounts stay plaintext next to the encrypted columns: the server keeps computing.
insert into public.invoice (id, firm_id, client_id, invoice_number, invoice_date, grand_total, subject, items, tds_percentage)
  values ('e2ee0000-0000-4000-8000-000000000102', 'e2ee0000-0000-4000-8000-0000000000f1',
          'e2ee0000-0000-4000-8000-0000000000c1', 'T-2', now(), 50, 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA', '"e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"', '"e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"');
select pg_temp.as_owner();
select pg_temp.check((select balance::numeric from public.clients where id = 'e2ee0000-0000-4000-8000-0000000000c1') = 650, 'balance computed (encrypted)');
select pg_temp.check((select jsonb_typeof(items) = 'string' and app.e2ee_is_cipher(items) from public.invoice where id = 'e2ee0000-0000-4000-8000-000000000102'), 'jsonb column holds ciphertext as a JSON string');
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
insert into public.receipt_payment (id, firm_id, client_id, payment_date, payment_amount, per_invoice_payment, summary)
  values ('e2ee0000-0000-4000-8000-000000000202', 'e2ee0000-0000-4000-8000-0000000000f1',
          'e2ee0000-0000-4000-8000-0000000000c1', now(), 50,
          '[{"invoice_id":"e2ee0000-0000-4000-8000-000000000102","amount":50}]', 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA');
select pg_temp.as_owner();
select pg_temp.check((select receipt_amount from public.invoice where id = 'e2ee0000-0000-4000-8000-000000000102') = 50, 'receipt amount computed (encrypted)');
select pg_temp.check((select balance::numeric from public.clients where id = 'e2ee0000-0000-4000-8000-0000000000c1') = 600, 'balance after receipt (encrypted)');
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
insert into public.expenses (id, firm_id, date, purchase_type, credit_payment_history, expence_details)
  values ('e2ee0000-0000-4000-8000-000000000302', 'e2ee0000-0000-4000-8000-0000000000f1', now(), 'Credit',
          '[{"amount":10}]', 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA');
-- A save carries only the fields it changes; the other ciphertext stays.
update public.expenses set credit_payment_history = '[{"amount":10},{"amount":5}]', expence_amount = '"e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAB"'
  where id = 'e2ee0000-0000-4000-8000-000000000302';
select pg_temp.as_owner();
select pg_temp.check((select payment_amount from public.expenses where id = 'e2ee0000-0000-4000-8000-000000000302') = 15, 'credit paid computed (encrypted)');
select pg_temp.check((select expence_details = 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA' and expence_amount = '"e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAB"'::jsonb from public.expenses where id = 'e2ee0000-0000-4000-8000-000000000302'), 'partial save kept the other column');
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');

-- An old plaintext row may still be soft-deleted / touched without changing plaintext …
update public.expenses set row_deleted = false where id = 'e2ee0000-0000-4000-8000-000000000301';
-- … but its sensitive plaintext may not be changed by an app user.
select pg_temp.expect_error($q$update public.expenses set expence_amount = '999' where id = 'e2ee0000-0000-4000-8000-000000000301'$q$, '%e2ee_plaintext_rejected%expenses.expence_amount%');
select pg_temp.expect_error($q$insert into public.logs (id, firm_id, action, description) values (gen_random_uuid(), 'e2ee0000-0000-4000-8000-0000000000f1', 'x', 'secret')$q$, '%e2ee_plaintext_rejected%');
insert into public.logs (id, firm_id, action, table_name, description, error_message) values (gen_random_uuid(), 'e2ee0000-0000-4000-8000-0000000000f1', 'x', 'invoice', 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA', 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA');

-- The recurring-expense cron (a server job, no signed-in user) still
-- creates plaintext expenses for an encrypted firm (amount as jsonb).
select pg_temp.as_owner();
insert into public.recurring_expense_header (id, firm_id, recuring_name, recuring_amount, recurring_type, recuring_expence_renew_day_of_month)
  values ('e2ee0000-0000-4000-8000-000000000601', 'e2ee0000-0000-4000-8000-0000000000f1', 'Office rent', 15000, 'Monthly', 1);
insert into public.expenses (id, firm_id, expence_details, expence_amount, date, purchase_type, recurring_expense_header_id, payment_amount)
  select 'e2ee0000-0000-4000-8000-000000000303', 'e2ee0000-0000-4000-8000-0000000000f1', reh.recuring_name, to_jsonb(reh.recuring_amount),
         now(), 'Cash', reh.id, reh.recuring_amount
  from public.recurring_expense_header reh where reh.id = 'e2ee0000-0000-4000-8000-000000000601';
select pg_temp.check((select expence_details = 'Office rent' and expence_amount = '15000'::jsonb from public.expenses where id = 'e2ee0000-0000-4000-8000-000000000303'), 'server job writes plaintext');
-- An app user may edit the recurring header in plaintext.
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
update public.recurring_expense_header set recuring_amount = 16000 where id = 'e2ee0000-0000-4000-8000-000000000601';
-- An app save of the cron's expense encrypts the fields it saves.
update public.expenses set expence_details = 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA', expence_amount = '"e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"'
  where id = 'e2ee0000-0000-4000-8000-000000000303';
select pg_temp.as_owner();
select pg_temp.check((select app.e2ee_is_cipher(to_jsonb(expence_details)) and payment_amount = 15000
  from public.expenses where id = 'e2ee0000-0000-4000-8000-000000000303'), 'app edit of cron expense encrypted');
delete from public.expenses where id = 'e2ee0000-0000-4000-8000-000000000303';

-- Another firm is not affected.
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a3');
insert into public.invoice (id, firm_id, client_id, invoice_number, invoice_date, grand_total, subject)
  values ('e2ee0000-0000-4000-8000-000000000199', 'e2ee0000-0000-4000-8000-0000000000f2',
          'e2ee0000-0000-4000-8000-0000000000c2', 'O-1', now(), 77, 'Plain');
select pg_temp.as_owner();
select pg_temp.check((select balance::numeric from public.clients where id = 'e2ee0000-0000-4000-8000-0000000000c2') = 77, 'other firm balance still computed');
-- A plaintext firm keeps reading the same JSON values from the (now jsonb)
-- columns, written the way the app writes them.
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a3');
select public.apply_sync_batch(jsonb_build_array(
  jsonb_build_object('table', 'invoice', 'type', 'update', 'data', jsonb_build_object(
    'id', 'e2ee0000-0000-4000-8000-000000000199', 'tds_percentage', 18)),
  jsonb_build_object('table', 'cases', 'type', 'insert', 'data', jsonb_build_object(
    'id', 'e2ee0000-0000-4000-8000-000000000499', 'firm_id', 'e2ee0000-0000-4000-8000-0000000000f2',
    'case_status', 'Ongoing', 'case_number', 'OS 5/2025', 'case_filling_date', '2025-03-05T00:00:00.000Z'))));
select pg_temp.as_owner();
select pg_temp.check((select to_jsonb(i.tds_percentage) = '18'::jsonb from public.invoice i where id = 'e2ee0000-0000-4000-8000-000000000199'), 'plaintext tds stays a JSON number');
select pg_temp.check((select (case_filling_date #>> '{}')::timestamptz = '2025-03-05T00:00:00Z' from public.cases where id = 'e2ee0000-0000-4000-8000-000000000499'), 'plaintext date stays an ISO string');

-- ── Migration support ──
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
select pg_temp.check((select count(*) from public.e2ee_rows_to_migrate('invoice')) = 1, 'one invoice to migrate');
select pg_temp.check((select count(*) from public.e2ee_rows_to_migrate('expenses')) = 1, 'one expense to migrate');
select pg_temp.check((select count(*) from public.e2ee_rows_to_migrate('receipt_payment')) = 1, 'one receipt to migrate');
select pg_temp.check((select count(*) from public.e2ee_rows_to_migrate('cases')) = 1, 'one case to migrate');
select pg_temp.check((select public.e2ee_firm_unencrypted_rows()) = 4, '4 rows left to migrate');
select pg_temp.expect_error($q$select public.e2ee_rows_to_migrate('clients')$q$, '%not encrypted%');
select pg_temp.expect_error($q$select public.e2ee_set_state('on')$q$, '%not encrypted yet%');
select pg_temp.expect_error($q$select public.e2ee_set_state('off')$q$, '%cannot be turned off%');
-- The migrator: only an admin of a migrating / on firm may write.
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a2');
select pg_temp.expect_error($q$select public.e2ee_migrate_rows('invoice', '[]')$q$, '%Only a firm admin%');
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a3');
select pg_temp.expect_error($q$select public.e2ee_migrate_rows('invoice', '[]')$q$, '%not being set up%');
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
select pg_temp.expect_error($q$select public.e2ee_migrate_rows('clients', '[]')$q$, '%not encrypted%');
-- Only ciphertext, only of registered columns.
select pg_temp.expect_error($q$select public.e2ee_migrate_rows('invoice', '[{"id":"e2ee0000-0000-4000-8000-000000000101","cols":{"subject":"Fees"}}]')$q$, '%not ciphertext%');
select pg_temp.expect_error($q$select public.e2ee_migrate_rows('invoice', '[{"id":"e2ee0000-0000-4000-8000-000000000101","cols":{"grand_total":"e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"}}]')$q$, '%not encrypted%');
-- A row saved since it was read (other updated_at) is skipped, met again next pass.
select pg_temp.check(public.e2ee_migrate_rows('invoice', jsonb_build_array(jsonb_build_object(
  'id', 'e2ee0000-0000-4000-8000-000000000101', 'updated_at_was', '2000-01-01T00:00:00Z',
  'cols', jsonb_build_object('subject', 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA', 'items', 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA')))) = 0, 'stale read skipped');
select pg_temp.check(public.e2ee_migrate_rows('invoice', (select jsonb_agg(jsonb_build_object(
  'id', r ->> 'id', 'updated_at_was', r ->> 'updated_at',
  'cols', jsonb_build_object('subject', 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA', 'items', 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA', 'tds_percentage', 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'))) from public.e2ee_rows_to_migrate('invoice') r)) = 1, 'invoice migrated');
select pg_temp.check(public.e2ee_migrate_rows('receipt_payment', (select jsonb_agg(jsonb_build_object(
  'id', r ->> 'id', 'updated_at_was', r ->> 'updated_at',
  'cols', jsonb_build_object('summary', 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'))) from public.e2ee_rows_to_migrate('receipt_payment') r)) = 1, 'receipt migrated');
select pg_temp.check(public.e2ee_migrate_rows('expenses', (select jsonb_agg(jsonb_build_object(
  'id', r ->> 'id', 'updated_at_was', r ->> 'updated_at',
  'cols', jsonb_build_object('expence_amount', 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA', 'expence_details', 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'))) from public.e2ee_rows_to_migrate('expenses') r)) = 1, 'expense migrated');
select pg_temp.check(public.e2ee_migrate_rows('cases', (select jsonb_agg(jsonb_build_object(
  'id', r ->> 'id', 'updated_at_was', r ->> 'updated_at', 'search_tokens', jsonb_build_array('t1', 't2'),
  'cols', jsonb_build_object('case_number', 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA', 'applicant_name', 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA', 'case_filling_date', 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'))) from public.e2ee_rows_to_migrate('cases') r)) = 1, 'case migrated');
-- Rows of another firm are never touched.
select pg_temp.check(public.e2ee_migrate_rows('invoice', '[{"id":"e2ee0000-0000-4000-8000-000000000199","cols":{"subject":"e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"}}]') = 0, 'other firm row untouched');
select pg_temp.as_owner();
select pg_temp.check((select subject = 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA' and items = '"e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"'::jsonb and grand_total = 1000 and receipt_amount = 400
  from public.invoice where id = 'e2ee0000-0000-4000-8000-000000000101'), 'invoice: columns encrypted, amounts kept');
select pg_temp.check((select app.e2ee_is_cipher(expence_amount) and payment_amount = 150
  and credit_payment_history = '[{"amount":120},{"amount":30}]'::jsonb
  from public.expenses where id = 'e2ee0000-0000-4000-8000-000000000301'), 'expense: amount encrypted, credit kept');
select pg_temp.check((select receipt_amount = 400 and payment_amount = 400 from public.invoice i, public.receipt_payment r
  where i.id = 'e2ee0000-0000-4000-8000-000000000101' and r.id = 'e2ee0000-0000-4000-8000-000000000201'), 'migrating keeps server computations');
select pg_temp.check((select balance::numeric from public.clients where id = 'e2ee0000-0000-4000-8000-0000000000c1') = 600, 'balance unchanged by migration');
select pg_temp.check((select subject = 'Plain' from public.invoice where id = 'e2ee0000-0000-4000-8000-000000000199'), 'other firm plaintext intact');
select pg_temp.check((select case_number = 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA' and search_tokens = array['t1','t2']
  and case_status = 'Ongoing' from public.cases where id = 'e2ee0000-0000-4000-8000-000000000400'), 'case: tokens set, skeleton kept');
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
select pg_temp.check((select public.e2ee_firm_unencrypted_rows()) = 0, 'nothing left to migrate');
select public.e2ee_set_state('on');
select pg_temp.as_owner();
select pg_temp.check((select e2ee_state from public.firms where id = 'e2ee0000-0000-4000-8000-0000000000f1') = 'on', 'firm is on');

-- ── Firm on: plaintext a server job wrote is encrypted by the admin's app ──
select pg_temp.as_owner();
insert into public.tasks (id, firm_id, task_details)
  values ('e2ee0000-0000-4000-8000-000000000701', 'e2ee0000-0000-4000-8000-0000000000f1', 'Written by a server job');
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
select pg_temp.check(public.e2ee_firm_unencrypted_rows() = 1, 'server-written plaintext is pending');
select pg_temp.check(public.e2ee_migrate_rows('tasks', jsonb_build_array(jsonb_build_object(
  'id', 'e2ee0000-0000-4000-8000-000000000701',
  'updated_at_was', (select updated_at from public.tasks where id = 'e2ee0000-0000-4000-8000-000000000701'),
  'cols', jsonb_build_object('task_details', 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA')))) = 1, 'leftover encrypted while on');
select pg_temp.as_owner();
select pg_temp.check((select task_details = 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA' from public.tasks where id = 'e2ee0000-0000-4000-8000-000000000701'), 'leftover is ciphertext');
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
select pg_temp.check(public.e2ee_firm_unencrypted_rows() = 0, 'nothing pending');
select pg_temp.check(public.e2ee_firm_encrypted_rows() > 0, 'encrypted rows counted');

-- Another firm's admin cannot see firm 1's pending rows.
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a3');
select pg_temp.check((select count(*) from public.e2ee_rows_to_migrate('invoice')) = 1, 'other admin sees only own firm rows');

-- ── Search over tokens ──
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
insert into public.cases (id, firm_id, case_status, applicant_client_id, case_number, search_tokens)
  values ('e2ee0000-0000-4000-8000-000000000401', 'e2ee0000-0000-4000-8000-0000000000f1', 'Ongoing',
          'e2ee0000-0000-4000-8000-0000000000c1', 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA', array['tokA', 'tokB', 'tokC']);
select pg_temp.check((select count(*) from public.search_case_ids(null, 10, array['tokA', 'tokC'], '{}')) = 1, 'tokens match');
select pg_temp.check((select count(*) from public.search_case_ids(null, 10, array['tokA', 'tokZ'], '{}')) = 0, 'missing token: no match');
select pg_temp.check((select count(*) from public.search_case_ids(null, 10, '{}', array['e2ee0000-0000-4000-8000-0000000000c1']::uuid[])) = 1, 'client id match');
select pg_temp.check((select count(*) from public.search_case_ids(null, 10, '{}', '{}')) = 0, 'empty search: nothing');
select pg_temp.expect_error($q$insert into public.cases (id, firm_id, case_number) values (gen_random_uuid(), 'e2ee0000-0000-4000-8000-0000000000f1', 'OS 1/2024')$q$, '%e2ee_plaintext_rejected%');

-- The app's real write path: apply_sync_batch carries each column's
-- ciphertext (JSON strings into jsonb columns) and the search tokens.
select public.apply_sync_batch(jsonb_build_array(
  jsonb_build_object('table', 'cases', 'type', 'insert', 'data', jsonb_build_object(
    'id', 'e2ee0000-0000-4000-8000-000000000402', 'firm_id', 'e2ee0000-0000-4000-8000-0000000000f1',
    'case_status', 'Ongoing', 'search_tokens', jsonb_build_array('tX', 'tY'),
    'case_number', 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA', 'applicant_name', 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA', 'case_filling_date', 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA', 'applicant_advocate_logs', 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA')),
  jsonb_build_object('table', 'invoice', 'type', 'insert', 'data', jsonb_build_object(
    'id', 'e2ee0000-0000-4000-8000-000000000103', 'firm_id', 'e2ee0000-0000-4000-8000-0000000000f1',
    'client_id', 'e2ee0000-0000-4000-8000-0000000000c1', 'invoice_number', 'T-3', 'invoice_date', now(),
    'grand_total', 25, 'items', 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA', 'tds_percentage', 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA', 'subject', 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'))));
select pg_temp.check((select search_tokens = array['tX','tY'] and case_number = 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
  and case_filling_date = '"e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"'::jsonb and applicant_advocate_logs = '"e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"'::jsonb
  from public.cases where id = 'e2ee0000-0000-4000-8000-000000000402'), 'batch insert stores ciphertext and tokens');
select pg_temp.check((select count(*) from public.search_case_ids(null, 10, array['tX'], '{}')) = 1, 'batch case searchable');
-- An update carries only its fields: the others stay.
select public.apply_sync_batch(jsonb_build_array(
  jsonb_build_object('table', 'cases', 'type', 'update', 'data', jsonb_build_object(
    'id', 'e2ee0000-0000-4000-8000-000000000402', 'search_tokens', jsonb_build_array('tZ'),
    'case_number', 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAZ'))));
select pg_temp.check((select search_tokens = array['tZ'] and case_number = 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAZ' and applicant_name = 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
  from public.cases where id = 'e2ee0000-0000-4000-8000-000000000402'), 'batch update changes only its fields');
select pg_temp.expect_error($q$select public.apply_sync_batch(jsonb_build_array(
  jsonb_build_object('table', 'cases', 'type', 'update', 'data', jsonb_build_object(
    'id', 'e2ee0000-0000-4000-8000-000000000402', 'case_number', 'leak'))))$q$, '%e2ee_plaintext_rejected%');
select pg_temp.as_owner();
select pg_temp.check((select balance::numeric from public.clients where id = 'e2ee0000-0000-4000-8000-0000000000c1') = 625, 'balance includes batch invoice');
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a2');

-- Termination still auto-denies requests (denied_reason is plaintext).
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a2');
insert into public.global_approval (id, firm_id, action_by, status, table_name, description, new_data)
  values ('e2ee0000-0000-4000-8000-000000000501', 'e2ee0000-0000-4000-8000-0000000000f1',
          'e2ee0000-0000-4000-8000-0000000000b2', 'Pending', 'invoice', 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA', 'e2.1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA');
select pg_temp.as_owner();
update public.users set terminated = true where id = 'e2ee0000-0000-4000-8000-0000000000b2';
select pg_temp.check((select status from public.global_approval where id = 'e2ee0000-0000-4000-8000-000000000501') = 'Denied', 'termination auto-denies');
