-- search_case_ids_scoped (20261209130000_case_search_scoped.sql).
-- Plain firm f1 (state off): cases inserted as the admin.
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
insert into public.clients (id, firm_id, name, balance) values
  ('e2ee0000-0000-4000-8000-0000000000c3', 'e2ee0000-0000-4000-8000-0000000000f1', 'Referred Person', '0');
insert into public.cases (id, firm_id, case_status, case_number, applicant_name, applicant_client_id, applicant_advocate_id, created_at) values
  ('e2ee0000-0000-4000-8000-000000000501', 'e2ee0000-0000-4000-8000-0000000000f1', 'Ongoing', 'OS 1/2020', 'Rahul Sharma', null, 'e2ee0000-0000-4000-8000-0000000000b2', now() - interval '3 years'),
  ('e2ee0000-0000-4000-8000-000000000502', 'e2ee0000-0000-4000-8000-0000000000f1', 'Ongoing', 'OS 2/2026', 'Rahul Verma',  null, 'e2ee0000-0000-4000-8000-0000000000b1', now()),
  ('e2ee0000-0000-4000-8000-000000000503', 'e2ee0000-0000-4000-8000-0000000000f1', 'Ongoing', 'OS 3/2026', 'Someone',      'e2ee0000-0000-4000-8000-0000000000c3', 'e2ee0000-0000-4000-8000-0000000000b1', now() - interval '1 day'),
  ('e2ee0000-0000-4000-8000-000000000504', 'e2ee0000-0000-4000-8000-0000000000f1', 'Ongoing', 'OS 4/2026', 'Other',        'e2ee0000-0000-4000-8000-0000000000c1', null, now() - interval '2 days');

-- Plain text: newest first, party names, case numbers, client names, '%' literal.
select pg_temp.check((select array_agg(i) from public.search_case_ids_scoped('rahul', null, null, null, 10) i)
  = array['e2ee0000-0000-4000-8000-000000000502', 'e2ee0000-0000-4000-8000-000000000501']::uuid[], 'party name, newest first');
select pg_temp.check((select count(*) from public.search_case_ids_scoped('OS 4/', null, null, null, 10)) = 1, 'case number');
select pg_temp.check((select count(*) from public.search_case_ids_scoped('t client', null, null, null, 10)) = 1, 'client name on the server');
select pg_temp.check((select count(*) from public.search_case_ids_scoped('%', null, null, null, 10)) = 0, 'percent is literal');
select pg_temp.check((select count(*) from public.search_case_ids_scoped('', null, null, null, 10)) = 0, 'empty: nothing');
-- Client ids the device matched (e.g. by referring firm).
select pg_temp.check((select array_agg(i) from public.search_case_ids_scoped('zzz', null, array['e2ee0000-0000-4000-8000-0000000000c3']::uuid[], null, 10) i)
  = array['e2ee0000-0000-4000-8000-000000000503']::uuid[], 'device-matched client ids');
-- Limit keeps the newest: with limit 1 the old case is cut...
select pg_temp.check((select array_agg(i) from public.search_case_ids_scoped('rahul', null, null, null, 1) i)
  = array['e2ee0000-0000-4000-8000-000000000502']::uuid[], 'limit cuts the old case');
-- ...but narrowed to the member's advocates it is found.
select pg_temp.check((select array_agg(i) from public.search_case_ids_scoped('rahul', null, null, array['e2ee0000-0000-4000-8000-0000000000b2']::uuid[], 1) i)
  = array['e2ee0000-0000-4000-8000-000000000501']::uuid[], 'advocate scope finds own old case');
select pg_temp.check((select count(*) from public.search_case_ids_scoped('rahul', null, null, '{}'::uuid[], 10)) = 0, 'empty advocate list: nothing');

-- Encrypted rows: tokens.
select pg_temp.as_owner();
update public.cases set search_tokens = array['tA', 'tB'] where id = 'e2ee0000-0000-4000-8000-000000000501';
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a1');
select pg_temp.check((select count(*) from public.search_case_ids_scoped(null, array['tA', 'tB'], null, null, 10)) = 1, 'tokens match');
select pg_temp.check((select count(*) from public.search_case_ids_scoped(null, array['tA', 'tZ'], null, null, 10)) = 0, 'all tokens needed');
select pg_temp.check((select count(*) from public.search_case_ids_scoped(null, '{}', null, null, 10)) = 0, 'no tokens: nothing');

-- Other firm sees none of these.
select pg_temp.act_as('e2ee0000-0000-4000-8000-0000000000a3');
select pg_temp.check((select count(*) from public.search_case_ids_scoped('rahul', null, array['e2ee0000-0000-4000-8000-0000000000c3']::uuid[], null, 10)) = 0, 'other firm: nothing');
