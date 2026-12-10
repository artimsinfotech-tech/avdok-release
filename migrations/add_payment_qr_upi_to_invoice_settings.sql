-- Migration: Add payment QR / UPI display settings to invoice_settings
-- Date: 2026-11-28
-- Description: Optional "Payment QR / UPI" block shown beside the bank details
--              on the invoice (layout preview and generated PDF). The UPI ID
--              itself stays in the existing upi_id column.

ALTER TABLE public.invoice_settings
ADD COLUMN IF NOT EXISTS show_payment_qr BOOLEAN DEFAULT false,
ADD COLUMN IF NOT EXISTS payment_qr_url TEXT,
ADD COLUMN IF NOT EXISTS show_payment_upi BOOLEAN DEFAULT false;

-- The UPI ID used to be printed inside the bank details block; keep showing it.
UPDATE public.invoice_settings
SET show_payment_upi = true
WHERE COALESCE(show_bank_details, false) = true
  AND COALESCE(upi_id, '') <> '';
