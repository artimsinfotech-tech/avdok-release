-- Invoice: optional case tag + more than one reference-details card.
--
--  * invoice.case_id            optional case the bill is for (set null when
--                               the case is deleted).
--  * invoice.reference_details  JSON text: the reference cards AFTER the first
--                               one (file number, sourcing person, sourcing
--                               person phone, loan account number). The first
--                               card stays in the existing file_number,
--                               sourcing_person_name, ... columns so reports,
--                               older app versions and the layout settings keep
--                               working. Encrypted like those columns.

alter table public.invoice
  add column if not exists case_id uuid references public.cases(id) on delete set null,
  add column if not exists reference_details text;

create index if not exists invoice_case_id_idx on public.invoice (case_id)
  where case_id is not null;

-- E2EE registry: reference_details is ciphertext for encrypted firms (must
-- match lib/services/e2ee/e2ee_fields.dart).
insert into public.e2ee_encrypted_columns (table_name, column_name) values
  ('invoice', 'reference_details')
on conflict do nothing;
