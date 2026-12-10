-- Migration: Create invoice_settings table
-- Date: 2026-05-26
-- Description: Create a new invoice_settings table with RLS, realtime publication, and foreign keys.

CREATE TABLE IF NOT EXISTS public.invoice_settings (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    created_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT now(),
    row_deleted BOOLEAN DEFAULT false,
    firm_id UUID REFERENCES public.firms(id) ON DELETE CASCADE,
    template_type TEXT,
    color TEXT,
    font TEXT,
    show_firm_logo BOOLEAN,
    logo_source TEXT,
    custom_logo_url TEXT,
    firm_name_source TEXT,
    custom_firm_name TEXT,
    firm_address_source TEXT,
    custom_firm_address TEXT,
    firm_email_source TEXT,
    custom_firm_email TEXT,
    firm_phone_number_source TEXT,
    custom_firm_phone_number TEXT,
    show_terms_and_condition BOOLEAN,
    terms_and_condition_data TEXT,
    show_bank_details BOOLEAN,
    bank_name TEXT,
    account_holder_name TEXT,
    account_number TEXT,
    ifsc_code TEXT,
    upi_id TEXT,
    show_signature_area BOOLEAN,
    signatory_titel TEXT,
    show_image_signature BOOLEAN,
    signature_url TEXT
);

-- Enable RLS
ALTER TABLE public.invoice_settings ENABLE ROW LEVEL SECURITY;

-- Create policy for ALL actions
CREATE POLICY "All" ON public.invoice_settings FOR ALL TO public USING (true) WITH CHECK (true);

-- Add invoice_settings table to the supabase_realtime publication
ALTER PUBLICATION supabase_realtime ADD TABLE invoice_settings;
