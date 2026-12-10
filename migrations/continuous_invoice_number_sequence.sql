-- Migration: Invoice numbers continue across format changes
-- Date: 2026-12-03
-- Description: The server-side fallback (used only when an invoice is inserted
--              without a number) now matches the app: the running number is
--              the highest trailing number of the firm's live invoices + 1,
--              whatever prefix / separator / financial-year format they used,
--              and whatever the invoice date. The number is built with the
--              firm's saved invoice_settings format (default INV-YY-YY-0001).

CREATE OR REPLACE FUNCTION public.generate_invoice_number_for_firm(p_firm_id uuid, p_invoice_date date)
RETURNS text
LANGUAGE plpgsql
AS $function$
DECLARE
  v_month int;
  v_prefix text := 'INV';
  v_sep text := '-';
  v_show_fy boolean := true;
  v_fy_sep text := '-';
  v_fy text;
  v_serial bigint;
BEGIN
  IF p_firm_id IS NULL OR p_invoice_date IS NULL THEN
    RETURN NULL;
  END IF;

  SELECT COALESCE(NULLIF(s.invoice_number_prefix, ''), 'INV'),
         COALESCE(s.invoice_number_separator, '-'),
         COALESCE(s.invoice_number_show_fy, true),
         CASE WHEN s.invoice_number_fy_format = 'YY/YY' THEN '/' ELSE '-' END
  INTO v_prefix, v_sep, v_show_fy, v_fy_sep
  FROM public.invoice_settings s
  WHERE s.firm_id = p_firm_id AND COALESCE(s.row_deleted, false) = false
  LIMIT 1;

  IF NOT FOUND THEN
    v_prefix := 'INV'; v_sep := '-'; v_show_fy := true; v_fy_sep := '-';
  END IF;

  -- One continuous counter per firm: last running number + 1.
  SELECT COALESCE(MAX(substring(i.invoice_number FROM '(?:^|[^0-9])([0-9]+)$')::bigint), 0)
  INTO v_serial
  FROM public.invoice i
  WHERE i.firm_id = p_firm_id
    AND COALESCE(i.row_deleted, false) = false;

  IF v_show_fy THEN
    v_month := public.fy_start_month_of(p_firm_id);
    v_fy := replace(public.fy_short_label(public.fy_start_date(p_invoice_date, v_month)), '-', v_fy_sep);
    RETURN v_prefix || v_sep || v_fy || v_sep || lpad((v_serial + 1)::text, 4, '0');
  END IF;

  RETURN v_prefix || v_sep || lpad((v_serial + 1)::text, 4, '0');
END;
$function$;
