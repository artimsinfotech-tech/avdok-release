-- Replace the forever-free plan with a 7-day free trial of a plan the firm
-- admin picks.
--
-- Firm lifecycle (paid_upto_date / trial_ends_at / subscription_id):
--   * new firm          -> NULL / NULL / NULL   the app shows a non-dismissable
--                                               "pick a plan for your free
--                                               trial" dialog until one is chosen
--   * on trial          -> NULL / now()+7 days / chosen plan
--   * trial over        -> NULL / in the past  / chosen plan   (blocked until
--                                               they subscribe)
--   * paid              -> date / (kept, ignored) / bought plan
--
-- A firm gets one trial: start_free_trial refuses once trial_ends_at or
-- paid_upto_date is set. Mirrors lib/services/plan_access.dart.
--
-- Rollback: supabase/rollback/20261207120000_free_trial_plan_selection_down.sql

-- ── 1. Trial column ──────────────────────────────────────────────────────────
ALTER TABLE public.firms ADD COLUMN IF NOT EXISTS trial_ends_at timestamptz;

COMMENT ON COLUMN public.firms.trial_ends_at IS
  'End of the firm''s free trial. Set once by public.start_free_trial; only '
  'used while paid_upto_date is NULL.';

-- ── 2. No default plan: a new firm has none until it starts its trial ──────
ALTER TABLE public.firms ALTER COLUMN subscription_id DROP DEFAULT;

-- The app can't hand itself a plan, a paid date or a trial when it creates a
-- firm. Trusted server roles (edge functions, SQL by the owner) may.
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
  RETURN NEW;
END;
$function$;

-- BEFORE triggers fire in name order; this one must run before
-- firms_set_allocated_storage_trg.
DROP TRIGGER IF EXISTS firms_0_no_plan_on_insert ON public.firms;
CREATE TRIGGER firms_0_no_plan_on_insert
  BEFORE INSERT ON public.firms
  FOR EACH ROW EXECUTE FUNCTION public.trg_firms_no_plan_on_insert();

-- ── 3. trial_ends_at joins the fields the app may not change directly ──────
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

    RETURN NEW;
END;
$function$;

-- ── 4. Start the trial ───────────────────────────────────────────────────────
-- Called by the firm's admin from the plan-picker dialog. Returns the updated
-- firm row. firms_set_allocated_storage_trg sets allocated_storage from the
-- chosen plan.
CREATE OR REPLACE FUNCTION public.start_free_trial(p_subscription_id uuid)
RETURNS SETOF public.firms
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_user public.users;
  v_firm public.firms;
  v_plan public.subscriptions;
BEGIN
  SELECT * INTO v_user FROM public.users u
  WHERE u.user_id = auth.uid()
    AND NOT COALESCE(u.row_deleted, false)
    AND NOT COALESCE(u.terminated, false)
  LIMIT 1;
  IF v_user.id IS NULL OR v_user.firm_id IS NULL THEN
    RAISE EXCEPTION 'You are not part of a firm.' USING ERRCODE = 'P0001';
  END IF;
  IF NOT (COALESCE(v_user.admin, false) OR COALESCE(v_user.admin_advocate, false)) THEN
    RAISE EXCEPTION 'Only the firm admin can start the free trial.' USING ERRCODE = 'P0001';
  END IF;

  SELECT * INTO v_firm FROM public.firms f
  WHERE f.id = v_user.firm_id AND NOT COALESCE(f.row_deleted, false)
  FOR UPDATE;
  IF v_firm.id IS NULL THEN
    RAISE EXCEPTION 'Firm not found.' USING ERRCODE = 'P0001';
  END IF;
  IF v_firm.trial_ends_at IS NOT NULL OR v_firm.paid_upto_date IS NOT NULL THEN
    RAISE EXCEPTION 'Your firm has already used its free trial.' USING ERRCODE = 'P0001';
  END IF;

  SELECT * INTO v_plan FROM public.subscriptions s WHERE s.id = p_subscription_id;
  IF v_plan.id IS NULL
     OR (COALESCE(v_plan.monthly_price_without_gst, 0) <= 0
         AND COALESCE(v_plan.yearly_price_without_gst, 0) <= 0) THEN
    RAISE EXCEPTION 'Please pick one of the listed plans.' USING ERRCODE = 'P0001';
  END IF;

  RETURN QUERY
  UPDATE public.firms f
     SET subscription_id = v_plan.id,
         trial_ends_at = now() + interval '7 days'
   WHERE f.id = v_firm.id
  RETURNING f.*;
END;
$function$;

REVOKE ALL ON FUNCTION public.start_free_trial(uuid) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.start_free_trial(uuid) TO authenticated;

-- ── 5. Remove the Free plan ──────────────────────────────────────────────────
-- Only deleted when no firm or payment still points at it.
DELETE FROM public.subscriptions s
WHERE COALESCE(s.monthly_price_without_gst, 0) = 0
  AND COALESCE(s.yearly_price_without_gst, 0) = 0
  AND NOT EXISTS (SELECT 1 FROM public.firms f WHERE f.subscription_id = s.id)
  AND NOT EXISTS (SELECT 1 FROM public.payment_history p WHERE p.subscription_id = s.id);

-- ── 6. Trial emails to the firm owner ───────────────────────────────────────
-- send-subscription-email {"type":"trial_sweep"} mails the owner once when
-- about a day of the trial is left and once when it has ended without a
-- subscription (deduplicated through subscription_email_log):
--   kind = 'trial_ending' / 'trial_ended'   ref = '<firm_id>:<trial_ends_at>'
ALTER TABLE public.subscription_email_log
  DROP CONSTRAINT IF EXISTS subscription_email_log_kind_check;
ALTER TABLE public.subscription_email_log
  ADD CONSTRAINT subscription_email_log_kind_check CHECK (kind IN (
    'purchase_success', 'subscription_expired', 'inactivity_warning',
    'trial_ending', 'trial_ended'
  ));

-- Hourly, so the "1 day left" mail goes out close to 24 hours before the end
-- whatever time of day the trial started. Same bearer as the other
-- subscription-email jobs (public anon key; the function picks recipient and
-- content itself).
SELECT cron.unschedule('trial-emails')
WHERE EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'trial-emails');
SELECT cron.schedule(
  'trial-emails',
  '15 * * * *',
  $job$
  select net.http_post(
    url := 'https://ivsqcyizadybkkhqzpwp.supabase.co/functions/v1/send-subscription-email',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Iml2c3FjeWl6YWR5YmtraHF6cHdwIiwicm9sZSI6ImFub24iLCJpYXQiOjE3NDYwMzEzNTMsImV4cCI6MjA2MTYwNzM1M30.cjmIIxNOiOmfcgn7ZHrYoS5Vx5CKCXOI7Y5IRd_U_hc'
    ),
    body := '{"type":"trial_sweep"}'::jsonb,
    timeout_milliseconds := 30000
  );
  $job$
);
