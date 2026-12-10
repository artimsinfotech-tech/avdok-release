-- Migration: Add client_id to receipt_payment table
-- Date: 2026-06-02
-- Description: Adds a client_id foreign key column to receipt_payment referencing clients.id.

ALTER TABLE public.receipt_payment
ADD COLUMN IF NOT EXISTS client_id UUID REFERENCES public.clients(id) ON DELETE SET NULL;
