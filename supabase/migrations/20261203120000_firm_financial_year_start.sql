-- Per-organization financial year start.
--
-- firms.fy_start_month (1 = January ... 12 = December, default 4 = April) is
-- picked when the organization is created and can be changed in organization
-- settings. A year starting in April runs 1 Apr 2026 -> 31 Mar 2027 ("26-27");
-- one starting in January runs 1 Jan 2026 -> 31 Dec 2026 ("26").
--
-- The app has the same rules in lib/Global/functions/financial_year.dart.
-- Everything here that splits data by financial year uses the helpers below:
--   * expense numbers   (EXP-26-27-001) - set_expence_number_on_expenses_insert
--   * receipt numbers   (PAY-26-27-001) - set_payment_number_on_receipt_payment_insert
--   * generate_invoice_number_for_firm (legacy; the app numbers invoices itself)
--   * plan limits / FY data retention (20261108120000 / 20261108130000) use
--     the same helpers.

ALTER TABLE public.firms
  ADD COLUMN IF NOT EXISTS fy_start_month smallint NOT NULL DEFAULT 4;

DO $do$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'firms_fy_start_month_chk') THEN
    ALTER TABLE public.firms
      ADD CONSTRAINT firms_fy_start_month_chk CHECK (fy_start_month BETWEEN 1 AND 12);
  END IF;
END
$do$;

-- ── Helpers ──────────────────────────────────────────────────────────────────

-- The month a firm's financial year starts in (4 when unknown).
CREATE OR REPLACE FUNCTION public.fy_start_month_of(p_firm uuid)
RETURNS integer
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT COALESCE((SELECT f.fy_start_month::int FROM public.firms f WHERE f.id = p_firm), 4);
$$;

-- First day of the financial year (starting in month p_start_month) that
-- contains p_date.
CREATE OR REPLACE FUNCTION public.fy_start_date(p_date date, p_start_month integer)
RETURNS date
LANGUAGE sql IMMUTABLE
AS $$
  SELECT make_date(
    CASE WHEN extract(month FROM p_date)::int >= p_start_month
         THEN extract(year FROM p_date)::int
         ELSE extract(year FROM p_date)::int - 1 END,
    p_start_month,
    1
  );
$$;

-- Short label of the financial year starting on p_fy_start: '26-27', or '26'
-- when it starts in January (a single calendar year).
CREATE OR REPLACE FUNCTION public.fy_short_label(p_fy_start date)
RETURNS text
LANGUAGE sql IMMUTABLE
AS $$
  SELECT CASE WHEN extract(month FROM p_fy_start)::int = 1
              THEN right(extract(year FROM p_fy_start)::int::text, 2)
              ELSE right(extract(year FROM p_fy_start)::int::text, 2) || '-' ||
                   right((extract(year FROM p_fy_start)::int + 1)::text, 2) END;
$$;

REVOKE ALL ON FUNCTION public.fy_start_month_of(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.fy_start_month_of(uuid) TO authenticated, service_role;

-- ── Expense numbers: EXP-<fy>-NNN, restarting every financial year ───────────

CREATE OR REPLACE FUNCTION public.set_expence_number_on_expenses_insert()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_exp_date date;
  v_prefix text;
  v_seq int;
BEGIN
  -- If already provided, keep it
  IF COALESCE(BTRIM(NEW.expence_number), '') <> '' THEN
    RETURN NEW;
  END IF;

  IF NEW.firm_id IS NULL THEN
    RAISE EXCEPTION 'firm_id cannot be null';
  END IF;

  -- Use expense date, fallback to current date
  v_exp_date := COALESCE(NEW.date::date, CURRENT_DATE);

  v_prefix := 'EXP-' || public.fy_short_label(
    public.fy_start_date(v_exp_date, public.fy_start_month_of(NEW.firm_id))
  ) || '-';

  -- Highest sequence for this firm and FY (the part after the prefix)
  SELECT COALESCE(MAX(substr(expence_number, length(v_prefix) + 1)::int), 0)
  INTO v_seq
  FROM public.expenses
  WHERE firm_id = NEW.firm_id
    AND COALESCE(row_deleted, false) = false
    AND expence_number LIKE v_prefix || '%'
    AND substr(expence_number, length(v_prefix) + 1) ~ '^[0-9]+$';

  NEW.expence_number := v_prefix || LPAD((v_seq + 1)::text, 3, '0');
  RETURN NEW;
END;
$function$;

-- ── Receipt numbers: PAY-<fy>-NNN, restarting every financial year ───────────

CREATE OR REPLACE FUNCTION public.set_payment_number_on_receipt_payment_insert()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_payment_date date;
  v_prefix text;
  v_seq int;
BEGIN
  -- Keep existing payment number if supplied
  IF COALESCE(BTRIM(NEW.payment_number), '') <> '' THEN
    RETURN NEW;
  END IF;

  IF NEW.firm_id IS NULL THEN
    RAISE EXCEPTION 'firm_id cannot be null';
  END IF;

  -- Use payment_date, fallback to current date
  v_payment_date := COALESCE(NEW.payment_date::date, CURRENT_DATE);

  v_prefix := 'PAY-' || public.fy_short_label(
    public.fy_start_date(v_payment_date, public.fy_start_month_of(NEW.firm_id))
  ) || '-';

  SELECT COALESCE(MAX(substr(payment_number, length(v_prefix) + 1)::int), 0)
  INTO v_seq
  FROM public.receipt_payment
  WHERE firm_id = NEW.firm_id
    AND COALESCE(row_deleted, false) = false
    AND payment_number LIKE v_prefix || '%'
    AND substr(payment_number, length(v_prefix) + 1) ~ '^[0-9]+$';

  NEW.payment_number := v_prefix || LPAD((v_seq + 1)::text, 3, '0');
  RETURN NEW;
END;
$function$;

-- ── Legacy server-side invoice number (not called by the app) ────────────────

CREATE OR REPLACE FUNCTION public.generate_invoice_number_for_firm(p_firm_id uuid, p_invoice_date date)
RETURNS text
LANGUAGE plpgsql
AS $function$
DECLARE
  v_month int;
  v_fy_start date;
  v_prefix text;
  v_serial int;
BEGIN
  IF p_firm_id IS NULL OR p_invoice_date IS NULL THEN
    RETURN NULL;
  END IF;

  v_month := public.fy_start_month_of(p_firm_id);
  v_fy_start := public.fy_start_date(p_invoice_date, v_month);
  v_prefix := 'INV-' || public.fy_short_label(v_fy_start) || '-';

  SELECT COALESCE(MAX(substr(i.invoice_number, length(v_prefix) + 1)::int), 0)
  INTO v_serial
  FROM public.invoice i
  WHERE i.firm_id = p_firm_id
    AND i.row_deleted = false
    AND i.invoice_date IS NOT NULL
    AND public.fy_start_date(i.invoice_date::date, v_month) = v_fy_start
    AND i.invoice_number LIKE v_prefix || '%'
    AND substr(i.invoice_number, length(v_prefix) + 1) ~ '^[0-9]+$';

  RETURN v_prefix || lpad((v_serial + 1)::text, 4, '0');
END;
$function$;
