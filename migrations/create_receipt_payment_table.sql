-- Migration: Create receipt_payment table
-- Date: 2026-06-02
-- Description: Creates the receipt_payment table for tracking receipt and payment entries.

CREATE TABLE IF NOT EXISTS public.receipt_payment (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    created_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT now(),
    row_deleted BOOLEAN DEFAULT false,
    firm_id UUID REFERENCES public.firms(id) ON DELETE CASCADE,
    payment_date TIMESTAMP WITH TIME ZONE,
    transaction_type TEXT,
    summary TEXT,
    payment_amount DOUBLE PRECISION,
    payment_number TEXT
);

-- Enable RLS
ALTER TABLE public.receipt_payment ENABLE ROW LEVEL SECURITY;

-- Create policy for ALL actions
CREATE POLICY "All" ON public.receipt_payment FOR ALL TO public USING (true) WITH CHECK (true);

-- Add table to the supabase_realtime publication
ALTER PUBLICATION supabase_realtime ADD TABLE receipt_payment;
