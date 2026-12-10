-- Migration: Multiple bank accounts on the invoice layout + per-invoice bank snapshot
-- Date: 2026-12-02
--
-- invoice_settings.bank_accounts          JSON text: [{"id","bank_name","account_holder_name",
--                                          "account_number","ifsc_code","is_default"}, ...]
-- invoice_settings.select_bank_on_invoice when true, the user picks the account in a pop-up
--                                          each time an invoice is saved; when false every
--                                          invoice shows the default account.
-- invoice.bank_details                    JSON text: the bank account an invoice was saved
--                                          with ({"account_id","bank_name","account_holder_name",
--                                          "account_number","ifsc_code"}). A frozen copy, so
--                                          editing/deleting an account later never changes a
--                                          bill that was already issued.
--
-- The legacy invoice_settings.bank_name / account_holder_name / account_number / ifsc_code
-- columns stay and are kept equal to the default account by the app.

ALTER TABLE public.invoice_settings
  ADD COLUMN IF NOT EXISTS bank_accounts TEXT,
  ADD COLUMN IF NOT EXISTS select_bank_on_invoice BOOLEAN DEFAULT false;

ALTER TABLE public.invoice
  ADD COLUMN IF NOT EXISTS bank_details TEXT;

-- Existing single account -> account #1 (the default).
UPDATE public.invoice_settings
SET bank_accounts = jsonb_build_array(jsonb_build_object(
      'id', gen_random_uuid()::text,
      'bank_name', COALESCE(bank_name, ''),
      'account_holder_name', COALESCE(account_holder_name, ''),
      'account_number', COALESCE(account_number, ''),
      'ifsc_code', COALESCE(ifsc_code, ''),
      'is_default', true
    ))::text
WHERE bank_accounts IS NULL
  AND (COALESCE(bank_name, '') <> '' OR COALESCE(account_number, '') <> '');

-- Freeze today's default account onto invoices that were issued before this change.
UPDATE public.invoice i
SET bank_details = jsonb_build_object(
      'account_id', (s.bank_accounts::jsonb -> 0 ->> 'id'),
      'bank_name', s.bank_name,
      'account_holder_name', s.account_holder_name,
      'account_number', s.account_number,
      'ifsc_code', s.ifsc_code
    )::text
FROM public.invoice_settings s
WHERE i.bank_details IS NULL
  AND s.firm_id = i.firm_id
  AND s.bank_accounts IS NOT NULL
  AND COALESCE(s.row_deleted, false) = false;
