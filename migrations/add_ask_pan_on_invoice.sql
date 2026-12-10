-- "Ask whether to show the PAN number on each invoice".
--  * invoice_settings.ask_pan_on_invoice: when true (and show_pan_number is on),
--    saving an invoice asks whether to print the PAN on that bill.
--  * invoice.show_pan_number: the answer for that invoice (NULL = follow the
--    layout's show_pan_number setting).
ALTER TABLE public.invoice_settings
  ADD COLUMN IF NOT EXISTS ask_pan_on_invoice boolean DEFAULT false;
ALTER TABLE public.invoice
  ADD COLUMN IF NOT EXISTS show_pan_number boolean;
