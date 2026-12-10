-- Monthly email limits per plan, the log they are counted from, and the usage
-- numbers shown in Settings -> Subscription.
--
-- Which emails count (decided in the send_email edge function, which writes
-- public.email_send_log):
--   * 'business'      - each recipient OUTSIDE the firm (clients: invoices,
--                       reports, appointment mails). Counts toward
--                       subscriptions.max_emails_per_month, per IST calendar
--                       month. 0 or less = no limit, like the other limits.
--   * 'internal'      - recipients who are users of the firm (payslips, PIN
--                       codes to yourself). Logged, never counted.
--   * 'verification'  - one-time codes to a new address (adding an employee,
--                       changing an email). Not counted toward the plan, so a
--                       firm out of emails can still add staff; capped at
--                       30 per firm per rolling 24 hours instead.
--
-- Limits (Resend Pro includes 50,000 a month across all firms, then about
-- Rs 0.08 an email): Plus 300, Pro 1,500, Ultra 4,000. Even fully used, every
-- plan stays profitable after its worst-case storage cost and coupons.
--
-- Rollback: supabase/rollback/20261207150000_email_limits_and_usage_down.sql

-- ── 1. Limit per plan ────────────────────────────────────────────────────────
ALTER TABLE public.subscriptions
  ADD COLUMN IF NOT EXISTS max_emails_per_month integer NOT NULL DEFAULT 0;

COMMENT ON COLUMN public.subscriptions.max_emails_per_month IS
  'Emails a firm may send to people outside the firm per IST calendar month; 0 = no limit.';

UPDATE public.subscriptions SET max_emails_per_month = 300  WHERE id = '5ec4089e-a882-492c-b73a-af92b9b97d64'; -- Plus
UPDATE public.subscriptions SET max_emails_per_month = 1500 WHERE id = 'be3d25d6-f19a-4ff3-b405-c0bd8e7cb505'; -- Pro
UPDATE public.subscriptions SET max_emails_per_month = 4000 WHERE id = 'ad766470-c2c1-4f22-941f-692f379e36e5'; -- Ultra

-- ── 2. Send log ──────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.email_send_log (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  firm_id uuid NOT NULL REFERENCES public.firms(id) ON DELETE CASCADE,
  sent_by uuid,                       -- auth.users id of the sender
  kind text NOT NULL CHECK (kind IN ('business', 'internal', 'verification')),
  recipients integer NOT NULL DEFAULT 1 CHECK (recipients >= 0),
  subject text
);

CREATE INDEX IF NOT EXISTS email_send_log_firm_created_idx
  ON public.email_send_log (firm_id, created_at);

-- Written and read only by the edge function (service role) and the
-- SECURITY DEFINER functions below.
ALTER TABLE public.email_send_log ENABLE ROW LEVEL SECURITY;

-- ── 3. Counting ──────────────────────────────────────────────────────────────
-- Start of the current IST calendar month, as an instant.
CREATE OR REPLACE FUNCTION public.ist_month_start()
RETURNS timestamptz
LANGUAGE sql STABLE
SET search_path TO 'public', 'pg_temp'
AS $$
  SELECT date_trunc('month', now() AT TIME ZONE 'Asia/Kolkata') AT TIME ZONE 'Asia/Kolkata'
$$;

-- Start of next IST month (when the monthly email count starts again). Added
-- in IST: adding a month to the UTC instant would land on the wrong day.
CREATE OR REPLACE FUNCTION public.ist_next_month_start()
RETURNS timestamptz
LANGUAGE sql STABLE
SET search_path TO 'public', 'pg_temp'
AS $$
  SELECT (date_trunc('month', now() AT TIME ZONE 'Asia/Kolkata') + interval '1 month')
         AT TIME ZONE 'Asia/Kolkata'
$$;

-- Business emails (recipients outside the firm) sent this IST month.
CREATE OR REPLACE FUNCTION public.firm_emails_used_this_month(p_firm uuid)
RETURNS integer
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
  SELECT COALESCE(sum(l.recipients), 0)::integer
  FROM public.email_send_log l
  WHERE l.firm_id = p_firm
    AND l.kind = 'business'
    AND l.created_at >= public.ist_month_start()
$$;

REVOKE ALL ON FUNCTION public.firm_emails_used_this_month(uuid) FROM public, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.firm_emails_used_this_month(uuid) TO service_role;

-- ── 4. Usage for Settings -> Subscription (admins only) ─────────────────────
-- Same counting rules as lib/services/subscription_guard.dart and the limit
-- triggers: active = not terminated and not deleted; invoices / expenses in
-- the firm's current financial year by their own date (IST).
CREATE OR REPLACE FUNCTION public.firm_usage()
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
  v_firm  uuid := app.my_firm();
  f       public.firms;
  s       public.subscriptions;
  v_today date := (now() AT TIME ZONE 'Asia/Kolkata')::date;
  v_fy    date;
  v_from  timestamptz;
  v_to    timestamptz;
BEGIN
  IF v_firm IS NULL OR NOT app.is_admin() THEN
    RAISE EXCEPTION 'Only the firm admin can see usage.' USING ERRCODE = 'P0001';
  END IF;

  SELECT * INTO f FROM public.firms WHERE id = v_firm;
  SELECT * INTO s FROM public.subscriptions WHERE id = f.subscription_id;

  v_fy   := public.fy_start_date(v_today, COALESCE(f.fy_start_month, 4));
  v_from := v_fy::timestamp AT TIME ZONE 'Asia/Kolkata';
  v_to   := (v_fy + interval '1 year')::timestamp AT TIME ZONE 'Asia/Kolkata';

  RETURN jsonb_build_object(
    'plan_name', s.subscription_name,
    'fy_start', v_fy,
    'fy_end', (v_fy + interval '1 year' - interval '1 day')::date,
    'emails_reset_at', public.ist_next_month_start(),
    'employees', jsonb_build_object(
      'used', (SELECT count(*) FROM public.users u
               WHERE u.firm_id = v_firm
                 AND NOT COALESCE(u.terminated, false)
                 AND NOT COALESCE(u.row_deleted, false)),
      'limit', COALESCE(s.max_active_employee_user, 0)),
    'cases', jsonb_build_object(
      'used', (SELECT count(*) FROM public.cases c
               WHERE c.firm_id = v_firm AND NOT COALESCE(c.row_deleted, false)),
      'limit', COALESCE(s.max_cases, 0)),
    'invoices', jsonb_build_object(
      'used', (SELECT count(*) FROM public.invoice i
               WHERE i.firm_id = v_firm AND NOT COALESCE(i.row_deleted, false)
                 AND i.invoice_date >= v_from AND i.invoice_date < v_to),
      'limit', COALESCE(s.max_invoice, 0)),
    'expenses', jsonb_build_object(
      'used', (SELECT count(*) FROM public.expenses e
               WHERE e.firm_id = v_firm AND NOT COALESCE(e.row_deleted, false)
                 AND e.date >= v_from AND e.date < v_to),
      'limit', COALESCE(s.max_expence_record, 0)),
    'storage', jsonb_build_object(
      'used', COALESCE(f.used_storage, 0),
      'limit', COALESCE(NULLIF(f.allocated_storage, 0), s.storage_size, 0)),
    'emails', jsonb_build_object(
      'used', public.firm_emails_used_this_month(v_firm),
      'limit', COALESCE(s.max_emails_per_month, 0))
  );
END;
$$;

REVOKE ALL ON FUNCTION public.firm_usage() FROM public, anon;
GRANT EXECUTE ON FUNCTION public.firm_usage() TO authenticated;
