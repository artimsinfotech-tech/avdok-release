-- Migration: Create invoice table
-- Date: 2026-05-21
-- Description: Create a new invoice table with RLS, realtime publication, and foreign keys.

CREATE TABLE IF NOT EXISTS public.invoice (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    created_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT now(),
    row_deleted BOOLEAN DEFAULT false,
    invoice_number TEXT,
    invoice_date TIMESTAMP WITH TIME ZONE,
    client_id UUID REFERENCES public.clients(id) ON DELETE CASCADE,
    items JSONB,
    grand_total DOUBLE PRECISION,
    tds_percentage INTEGER,
    receipt_amount DOUBLE PRECISION,
    firm_id UUID REFERENCES public.firms(id) ON DELETE CASCADE
);

-- Enable RLS
ALTER TABLE public.invoice ENABLE ROW LEVEL SECURITY;

-- Create policy for ALL actions
CREATE POLICY "All" ON public.invoice FOR ALL TO public USING (true) WITH CHECK (true);

-- Add invoice table to the supabase_realtime publication
ALTER PUBLICATION supabase_realtime ADD TABLE invoice;
