-- Migration: Create expenses and recurring expense header tables
-- Date: 2026-05-29
-- Description: Redesign expenses tables with header-detail relationship.

CREATE TABLE IF NOT EXISTS public.recuring_expence_header (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    created_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT now(),
    row_deleted BOOLEAN DEFAULT false,
    firm_id UUID REFERENCES public.firms(id) ON DELETE CASCADE,
    recuring_name TEXT,
    recuring_expence_renew_day_of_month INTEGER,
    recuring_expence_stop_date TIMESTAMP WITH TIME ZONE,
    recuring_expence_details TEXT,
    recuring_amount DOUBLE PRECISION,
    file_upload_url TEXT,
    recurring_type TEXT,
    recuring_expence_renew_day_of_week TEXT[],
    transaction_type TEXT
);

CREATE TABLE IF NOT EXISTS public.expenses (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    created_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT now(),
    row_deleted BOOLEAN DEFAULT false,
    firm_id UUID REFERENCES public.firms(id) ON DELETE CASCADE,
    expence_details TEXT,
    expence_amount DOUBLE PRECISION,
    expence_number TEXT,
    date TIMESTAMP WITH TIME ZONE,
    purchase_type TEXT,
    recuring_expence_header_id UUID REFERENCES public.recuring_expence_header(id) ON DELETE SET NULL,
    payment_amount DOUBLE PRECISION,
    transaction_type TEXT,
    expence_file_url TEXT
);

-- Enable RLS
ALTER TABLE public.recuring_expence_header ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.expenses ENABLE ROW LEVEL SECURITY;

-- Create policy for ALL actions
CREATE POLICY "All" ON public.recuring_expence_header FOR ALL TO public USING (true) WITH CHECK (true);
CREATE POLICY "All" ON public.expenses FOR ALL TO public USING (true) WITH CHECK (true);

-- Add tables to the supabase_realtime publication
ALTER PUBLICATION supabase_realtime ADD TABLE recuring_expence_header;
ALTER PUBLICATION supabase_realtime ADD TABLE expenses;
