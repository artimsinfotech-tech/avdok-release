-- Migration: per-invoice subject line
-- Drift schema v142.
--
-- invoice.subject: free text typed on the bill (2+ lines). Printed below the
-- reference details only when it is not empty.

ALTER TABLE public.invoice
  ADD COLUMN IF NOT EXISTS subject text;
