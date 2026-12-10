-- Migration: Add per_invoice_payment to receipt_payment table
-- Date: 2026-06-02
-- Description: Adds a per_invoice_payment (JSONB) column to receipt_payment for storing per-invoice payment breakdown.

ALTER TABLE public.receipt_payment
ADD COLUMN IF NOT EXISTS per_invoice_payment JSONB;
