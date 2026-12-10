-- Migration: per-invoice reference details + print settings
-- Applied to prod on 2026-12-03 (Drift schema v140).
--
-- invoice: values typed on the bill (file number, sourcing person, loan
-- account, phones). Printed in a "Reference Details" card above the items.
-- invoice_settings: whether that card is printed, and which fields
-- (comma-separated keys; NULL/empty = all fields).

ALTER TABLE public.invoice
  ADD COLUMN IF NOT EXISTS file_number text,
  ADD COLUMN IF NOT EXISTS sourcing_person_name text,
  ADD COLUMN IF NOT EXISTS loan_account_number text,
  ADD COLUMN IF NOT EXISTS customer_phone_number text,
  ADD COLUMN IF NOT EXISTS sourcing_person_phone_number text;

ALTER TABLE public.invoice_settings
  ADD COLUMN IF NOT EXISTS show_reference_details boolean DEFAULT true,
  ADD COLUMN IF NOT EXISTS reference_detail_fields text;
