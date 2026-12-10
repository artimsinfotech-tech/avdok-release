-- Migration: Add show_advok_add to invoice_settings table
-- Date: 2026-05-27
-- Description: Add show_advok_add column with default value true to invoice_settings.

ALTER TABLE public.invoice_settings
ADD COLUMN IF NOT EXISTS show_advok_add BOOLEAN DEFAULT true;
