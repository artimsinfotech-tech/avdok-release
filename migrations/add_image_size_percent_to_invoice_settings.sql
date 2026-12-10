-- Migration: Adjustable image sizes on the invoice layout
-- Date: 2026-12-02
-- Description: Per-image display size (percent of the default size, 100 = default)
--              for the firm logo, the signature image and the payment QR code,
--              used by the layout preview and the generated invoice PDF.

ALTER TABLE public.invoice_settings
ADD COLUMN IF NOT EXISTS logo_size_percent INTEGER DEFAULT 100,
ADD COLUMN IF NOT EXISTS signature_size_percent INTEGER DEFAULT 100,
ADD COLUMN IF NOT EXISTS payment_qr_size_percent INTEGER DEFAULT 100;

-- Sanity bounds (the app allows 50-200); added separately so re-running is safe.
DO $do$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'invoice_settings_image_size_percent_chk') THEN
    ALTER TABLE public.invoice_settings
      ADD CONSTRAINT invoice_settings_image_size_percent_chk CHECK (
        COALESCE(logo_size_percent, 100) BETWEEN 10 AND 400 AND
        COALESCE(signature_size_percent, 100) BETWEEN 10 AND 400 AND
        COALESCE(payment_qr_size_percent, 100) BETWEEN 10 AND 400
      );
  END IF;
END
$do$;
