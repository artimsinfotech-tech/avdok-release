-- Migration: Create services table
-- Date: 2026-05-20
-- Description: Create a new services table with RLS, realtime publication, and foreign keys.

CREATE TABLE IF NOT EXISTS public.services (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    created_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT now(),
    row_deleted BOOLEAN DEFAULT false,
    firm_id UUID REFERENCES public.firms(id) ON DELETE CASCADE,
    service_name TEXT,
    amount DOUBLE PRECISION
);

-- Enable RLS
ALTER TABLE public.services ENABLE ROW LEVEL SECURITY;

-- Create policy for ALL actions
CREATE POLICY "All" ON public.services FOR ALL TO public USING (true) WITH CHECK (true);

-- Add services table to the supabase_realtime publication
ALTER PUBLICATION supabase_realtime ADD TABLE services;
