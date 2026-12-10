-- Migration: Payment QR / UPI settings move into each bank account
-- Date: 2026-12-02
--
-- Each entry of invoice_settings.bank_accounts now also carries:
--   upi_id, show_upi, show_qr, qr_url, qr_size_percent
-- and the frozen copy on each invoice (invoice.bank_details) carries the same
-- keys, so the QR / UPI printed on a bill follows the bank account chosen for
-- it. The old firm-wide columns (upi_id, show_payment_upi, show_payment_qr,
-- payment_qr_url, payment_qr_size_percent) stay and are kept equal to the
-- default account by the app.
--
-- Data only (no schema change). Idempotent: entries that already have the
-- keys are left alone.

-- 1. The firm-wide QR/UPI become the default account's; other accounts start empty.
UPDATE public.invoice_settings s
SET bank_accounts = (
  SELECT jsonb_agg(
           CASE
             WHEN e ? 'show_upi' THEN e
             WHEN COALESCE((e ->> 'is_default')::boolean, false) THEN e || jsonb_build_object(
               'upi_id', COALESCE(s.upi_id, ''),
               'show_upi', COALESCE(s.show_payment_upi, false),
               'show_qr', COALESCE(s.show_payment_qr, false),
               'qr_url', s.payment_qr_url,
               'qr_size_percent', COALESCE(s.payment_qr_size_percent, 100))
             ELSE e || jsonb_build_object(
               'upi_id', '', 'show_upi', false, 'show_qr', false,
               'qr_url', NULL, 'qr_size_percent', 100)
           END
           ORDER BY t.ord)
  FROM jsonb_array_elements(s.bank_accounts::jsonb) WITH ORDINALITY AS t(e, ord)
)::text
WHERE s.bank_accounts IS NOT NULL
  AND jsonb_typeof(s.bank_accounts::jsonb) = 'array'
  AND jsonb_array_length(s.bank_accounts::jsonb) > 0;

-- 2. Invoices already issued keep printing the QR/UPI they showed before.
UPDATE public.invoice i
SET bank_details = (i.bank_details::jsonb || jsonb_build_object(
      'upi_id', COALESCE(s.upi_id, ''),
      'show_upi', COALESCE(s.show_payment_upi, false),
      'show_qr', COALESCE(s.show_payment_qr, false),
      'qr_url', s.payment_qr_url,
      'qr_size_percent', COALESCE(s.payment_qr_size_percent, 100)))::text
FROM public.invoice_settings s
WHERE i.bank_details IS NOT NULL
  AND NOT (i.bank_details::jsonb ? 'show_upi')
  AND s.firm_id = i.firm_id
  AND COALESCE(s.row_deleted, false) = false;
