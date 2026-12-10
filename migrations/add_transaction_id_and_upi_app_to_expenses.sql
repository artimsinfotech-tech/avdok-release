-- Migration: optional transaction ID + UPI app on expenses
-- Date: 2026-12-03
-- Description: expenses gets an optional bank/UPI reference (transaction_id)
-- and the UPI app used (upi_app, only meaningful when transaction_type = 'UPI').
-- Recurring headers only get upi_app.

ALTER TABLE public.expenses
  ADD COLUMN IF NOT EXISTS transaction_id TEXT,
  ADD COLUMN IF NOT EXISTS upi_app TEXT;

ALTER TABLE public.recurring_expense_header
  ADD COLUMN IF NOT EXISTS upi_app TEXT;
