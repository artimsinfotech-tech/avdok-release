-- Migration: Add gst_number, pan_number, and show_pan_number to invoice_settings table
-- Date: 2026-05-31
-- Description: Add gst_number, pan_number, and show_pan_number columns to invoice_settings.

ALTER TABLE public.invoice_settings
ADD COLUMN IF NOT EXISTS gst_number TEXT,
ADD COLUMN IF NOT EXISTS pan_number TEXT,
ADD COLUMN IF NOT EXISTS show_pan_number BOOLEAN DEFAULT false,
ADD COLUMN IF NOT EXISTS gst_number_source TEXT,
ADD COLUMN IF NOT EXISTS pan_no_source TEXT;
