-- Subscription hardening: close the ways a signed-in user could skip the plan
-- by talking to the API directly instead of using the app.
--
-- 1. payment_history was writable by the firm admin (INSERT / UPDATE policies).
--    razorpay-webhook activates whatever plan (subscription_id) and end date
--    (billing_end) the row holds when a payment is captured, so an admin could
--    pay for the cheapest plan, edit the row to Ultra / year 2099 and get it
--    activated. Only edge functions (service role) write it; the app only reads.
-- 2. firms.used_storage could be set to 0 by the owner, which resets the
--    storage limit check. It is now written only by the recompute triggers.
-- 3. Writes to the day-to-day work tables are refused unless the firm has a
--    paid plan or a running trial (the dialogs in the app were the only gate).
--    Reads are not blocked: an expired firm can still see and export its data.
-- 4. The file bucket had no size cap per object.
--
-- Rollback: supabase/rollback/20261207170000_subscription_hardening_down.sql

-- ── 1. payment_history: read-only for the app ────────────────────────────────
DROP POLICY IF EXISTS rls_insert ON public.payment_history;
DROP POLICY IF EXISTS rls_update ON public.payment_history;

-- ── 2. used_storage / allocated_storage are server-owned ─────────────────────
CREATE OR REPLACE FUNCTION public.trg_firms_protect_system_fields()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
    -- Trusted server-side callers (Supabase edge functions running with the
    -- service role, and admin/SECURITY DEFINER paths) may update system
    -- fields. The Flutter app connects as 'authenticated' and remains
    -- blocked, preserving the original intent of this trigger.
    IF current_user IN ('service_role', 'postgres', 'supabase_admin') THEN
        RETURN NEW;
    END IF;

    IF NEW.subscription_id IS DISTINCT FROM OLD.subscription_id THEN
        RAISE EXCEPTION 'subscription_id cannot be updated directly.';
    END IF;

    IF NEW.paid_upto_date IS DISTINCT FROM OLD.paid_upto_date THEN
        RAISE EXCEPTION 'paid_upto_date cannot be updated directly.';
    END IF;

    IF NEW.trial_ends_at IS DISTINCT FROM OLD.trial_ends_at THEN
        RAISE EXCEPTION 'trial_ends_at cannot be updated directly.';
    END IF;

    IF NEW.owner_id IS DISTINCT FROM OLD.owner_id THEN
        RAISE EXCEPTION 'owner_id cannot be updated directly.';
    END IF;

    IF NEW.allocated_storage IS DISTINCT FROM OLD.allocated_storage THEN
        RAISE EXCEPTION 'allocated_storage cannot be updated directly.';
    END IF;

    IF NEW.used_storage IS DISTINCT FROM OLD.used_storage THEN
        RAISE EXCEPTION 'used_storage cannot be updated directly.';
    END IF;

    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.trg_firms_no_plan_on_insert()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  IF current_user IN ('service_role', 'postgres', 'supabase_admin') THEN
    RETURN NEW;
  END IF;
  NEW.subscription_id := NULL;
  NEW.paid_upto_date := NULL;
  NEW.trial_ends_at := NULL;
  NEW.allocated_storage := 0;
  NEW.used_storage := 0;
  RETURN NEW;
END;
$function$;

-- ── 3. No plan, no writes ────────────────────────────────────────────────────
-- Same states as lib/services/plan_access.dart and app.plan_block_reason:
--   paid_upto_date set      -> active until that IST date (inclusive)
--   else trial_ends_at set  -> active until then
--   else                    -> no plan chosen yet
-- Only direct API writes are refused:
--   * pg_cron, edge functions (service role) and the owner are not limited;
--   * rows written by another trigger (pg_trigger_depth() > 1), e.g. the
--     defaults created when a firm is set up, are not limited either.
-- Setup / configuration tables (designations, permissions, leave types,
-- holidays, settings, users, firms, logs) are left out on purpose: they carry
-- no usage, and signing up has to write some of them before a plan is picked.
CREATE OR REPLACE FUNCTION app.enforce_plan_active()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_paid  date;
  v_trial timestamptz;
BEGIN
  IF COALESCE(auth.role(), '') NOT IN ('authenticated', 'anon')
     OR pg_trigger_depth() > 1 THEN
    RETURN NEW;
  END IF;
  IF NEW.firm_id IS NULL THEN
    RETURN NEW;
  END IF;

  SELECT f.paid_upto_date, f.trial_ends_at INTO v_paid, v_trial
  FROM public.firms f WHERE f.id = NEW.firm_id;
  IF NOT FOUND THEN
    RETURN NEW;  -- foreign keys / RLS deal with an unknown firm
  END IF;

  IF v_paid IS NOT NULL THEN
    IF (now() AT TIME ZONE 'Asia/Kolkata')::date > v_paid THEN
      RAISE EXCEPTION 'Your plan has expired. Please renew your subscription to continue.'
        USING ERRCODE = 'P0001', HINT = 'subscription_limit';
    END IF;
  ELSIF v_trial IS NULL THEN
    RAISE EXCEPTION 'Please choose a plan to start your free trial.'
      USING ERRCODE = 'P0001', HINT = 'subscription_limit';
  ELSIF now() >= v_trial THEN
    RAISE EXCEPTION 'Your free trial has ended. Please subscribe to a plan to continue.'
      USING ERRCODE = 'P0001', HINT = 'subscription_limit';
  END IF;

  RETURN NEW;
END
$$;

REVOKE ALL ON FUNCTION app.enforce_plan_active() FROM PUBLIC, anon, authenticated;

DO $do$
DECLARE
  t text;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'cases', 'hearing_date', 'clients', 'invoice', 'expenses',
    'receipt_payment', 'recurring_expense_header', 'tasks', 'assigned_task',
    'appointments', 'file_manager', 'attendance', 'leaves', 'loan',
    'payslip_list', 'per_emp_salary', 'emp_payroll_addition',
    'emp_payroll_deduction', 'services', 'global_approval'
  ] LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS plan_active_biu ON public.%I', t);
    EXECUTE format(
      'CREATE TRIGGER plan_active_biu BEFORE INSERT OR UPDATE ON public.%I '
      'FOR EACH ROW EXECUTE FUNCTION app.enforce_plan_active()', t);
  END LOOP;
END
$do$;

-- ── 4. Upload size cap ───────────────────────────────────────────────────────
-- The largest file the app accepts is 100 MB (file manager, web).
UPDATE storage.buckets SET file_size_limit = 104857600 WHERE id = 'avdok-files';
