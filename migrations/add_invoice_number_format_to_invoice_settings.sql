-- Migration: Configurable invoice number format
-- Date: 2026-12-03
-- Description: Invoice numbers are built as
--                <prefix><separator>[<YY><separator><YY><separator>]<running number>
--              zero-padded to exactly 16 characters,
--              e.g. INV-26-27-000001, INV/26/27/000001, SB-000000000001.
--              Only the part before the running number is configurable
--              (Invoice Settings -> Invoice Number); the number auto-increments.
--              The financial year is always the short form, written 26-27
--              ('YY-YY') or 26/27 ('YY/YY') independently of the main
--              separator (so INV/26-27/0001 is possible).

ALTER TABLE public.invoice_settings
ADD COLUMN IF NOT EXISTS invoice_number_prefix TEXT DEFAULT 'INV',
ADD COLUMN IF NOT EXISTS invoice_number_separator TEXT DEFAULT '-',
ADD COLUMN IF NOT EXISTS invoice_number_show_fy BOOLEAN DEFAULT true,
ADD COLUMN IF NOT EXISTS invoice_number_fy_format TEXT DEFAULT 'YY-YY';

DO $do$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'invoice_settings_invoice_number_format_chk') THEN
    ALTER TABLE public.invoice_settings
      ADD CONSTRAINT invoice_settings_invoice_number_format_chk CHECK (
        (invoice_number_prefix IS NULL OR invoice_number_prefix ~ '^[A-Z0-9]{1,4}$') AND
        (invoice_number_separator IS NULL OR invoice_number_separator IN ('-', '/')) AND
        (invoice_number_fy_format IS NULL OR invoice_number_fy_format IN ('YY-YY', 'YY/YY'))
      );
  END IF;
END
$do$;
