-- Migration: Add show_qty_column and show_discount_column to invoice_settings table
-- Date: 2026-10-27
-- Description: Toggles for showing the Qty and Discount % columns in the invoice
--              line-item table (layout preview and generated PDF). Default true.

ALTER TABLE public.invoice_settings
ADD COLUMN IF NOT EXISTS show_qty_column BOOLEAN DEFAULT true,
ADD COLUMN IF NOT EXISTS show_discount_column BOOLEAN DEFAULT true;
