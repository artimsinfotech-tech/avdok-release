-- Enforce the plan limits in public.subscriptions on the server.
--
-- Until now the limits were only checked in the Flutter app, so a stale local
-- count, a second device, an approval raised earlier, or a direct API call
-- could go past them. This adds BEFORE-write triggers that raise an error
-- (SQLSTATE P0001, hint 'subscription_limit') when a firm
--   * has an expired plan (paid_upto_date is in the past, IST), or
--   * already has max_active_employee_user active users,
--     max_cases cases, max_invoice invoices in the invoice's financial year,
--     max_expence_record expenses in the expense's financial year, or
--   * would go past its allocated storage with a new/larger upload.
--
-- Rules, kept identical to lib/services/subscription_guard.dart:
--   * a limit of 0 (or less) means "no limit";
--   * financial year = the firm's own (firms.fy_start_month, default April;
--     see 20261203120000_firm_financial_year_start.sql), dates read in Asia/Kolkata;
--   * a firm whose subscription row is missing is refused, never unlimited;
--   * there is no free plan: a firm with no paid_upto_date is on its free
--     trial until firms.trial_ends_at, and is refused once the trial is over
--     or before it has picked a trial plan
--     (20261207120000_free_trial_plan_selection.sql, lib/services/plan_access.dart).
--
-- Only API writes (JWT role authenticated / anon) are limited. pg_cron, edge
-- functions on the service role and SQL run by the owner are not, so a cron
-- job can never abort halfway; the recurring-expense cron is made to respect
-- the limit itself at the end of this file.
--
-- Rollback: supabase/rollback/20261108120000_enforce_subscription_limits_down.sql

-- ── Plan lookup ──────────────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION app.firm_plan(p_firm uuid)
RETURNS public.subscriptions
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_plan public.subscriptions;
BEGIN
  SELECT s.* INTO v_plan
  FROM public.firms f
  JOIN public.subscriptions s ON s.id = f.subscription_id
  WHERE f.id = p_firm;

  RETURN v_plan;  -- id is NULL when the firm has no plan
END
$$;

-- ── Count / expiry rules ─────────────────────────────────────────────────────

-- Why [p_kind] cannot get one more record for [p_firm], or NULL if it can.
-- p_kind: 'employee' | 'case' | 'invoice' | 'expense'
-- p_date: invoice / expense date (decides the financial year); default today.
-- p_exclude: the row being written, so it is not counted against itself.
CREATE OR REPLACE FUNCTION app.plan_block_reason(
  p_kind text,
  p_firm uuid,
  p_date date DEFAULT NULL,
  p_exclude uuid DEFAULT NULL
)
RETURNS text
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_paid  date;
  v_trial timestamptz;
  v_plan  public.subscriptions;
  v_max   integer;
  v_count bigint;
  v_day   date;
  v_month integer;
  v_fy    integer;
  v_from  timestamptz;
  v_to    timestamptz;
BEGIN
  SELECT f.paid_upto_date, f.trial_ends_at INTO v_paid, v_trial
  FROM public.firms f WHERE f.id = p_firm;
  IF NOT FOUND THEN
    RETURN NULL;  -- unknown firm: foreign keys / RLS deal with it
  END IF;

  IF v_paid IS NOT NULL THEN
    IF (now() AT TIME ZONE 'Asia/Kolkata')::date > v_paid THEN
      RETURN 'Your plan has expired. Please renew your subscription to continue.';
    END IF;
  ELSIF v_trial IS NULL THEN
    RETURN 'Please choose a plan to start your free trial.';
  ELSIF now() >= v_trial THEN
    RETURN 'Your free trial has ended. Please subscribe to a plan to continue.';
  END IF;

  v_plan := app.firm_plan(p_firm);
  IF v_plan.id IS NULL THEN
    RETURN 'We could not verify your subscription plan. Please try again later.';
  END IF;

  IF p_kind = 'employee' THEN
    v_max := v_plan.max_active_employee_user;
    IF v_max > 0 THEN
      SELECT count(*) INTO v_count FROM public.users u
      WHERE u.firm_id = p_firm
        AND NOT COALESCE(u.terminated, false)
        AND NOT COALESCE(u.row_deleted, false)
        AND u.id IS DISTINCT FROM p_exclude;
      IF v_count >= v_max THEN
        RETURN format('Maximum active employee limit (%s) reached. Please upgrade your subscription.', v_max);
      END IF;
    END IF;

  ELSIF p_kind = 'case' THEN
    v_max := v_plan.max_cases;
    IF v_max > 0 THEN
      SELECT count(*) INTO v_count FROM public.cases c
      WHERE c.firm_id = p_firm
        AND NOT COALESCE(c.row_deleted, false)
        AND c.id IS DISTINCT FROM p_exclude;
      IF v_count >= v_max THEN
        RETURN format('Maximum case limit (%s) reached. Please upgrade your subscription.', v_max);
      END IF;
    END IF;

  ELSIF p_kind IN ('invoice', 'expense') THEN
    v_max := CASE p_kind WHEN 'invoice' THEN v_plan.max_invoice
                         ELSE v_plan.max_expence_record END;
    IF v_max > 0 THEN
      v_day  := COALESCE(p_date, (now() AT TIME ZONE 'Asia/Kolkata')::date);
      v_month := public.fy_start_month_of(p_firm);
      v_fy   := extract(year FROM public.fy_start_date(v_day, v_month))::int;
      v_from := make_timestamptz(v_fy,     v_month, 1, 0, 0, 0, 'Asia/Kolkata');
      v_to   := make_timestamptz(v_fy + 1, v_month, 1, 0, 0, 0, 'Asia/Kolkata');

      IF p_kind = 'invoice' THEN
        SELECT count(*) INTO v_count FROM public.invoice i
        WHERE i.firm_id = p_firm
          AND NOT COALESCE(i.row_deleted, false)
          AND i.invoice_date >= v_from AND i.invoice_date < v_to
          AND i.id IS DISTINCT FROM p_exclude;
        IF v_count >= v_max THEN
          RETURN format('Maximum invoice limit (%s) reached for this financial year. Please upgrade your subscription.', v_max);
        END IF;
      ELSE
        SELECT count(*) INTO v_count FROM public.expenses e
        WHERE e.firm_id = p_firm
          AND NOT COALESCE(e.row_deleted, false)
          AND e.date >= v_from AND e.date < v_to
          AND e.id IS DISTINCT FROM p_exclude;
        IF v_count >= v_max THEN
          RETURN format('Maximum expense limit (%s) reached for this financial year. Please upgrade your subscription.', v_max);
        END IF;
      END IF;
    END IF;
  END IF;

  RETURN NULL;
END
$$;

-- ── Triggers ─────────────────────────────────────────────────────────────────

-- Row-count limits + expiry. TG_ARGV[0] is the kind passed to plan_block_reason.
CREATE OR REPLACE FUNCTION app.enforce_plan_limit()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_kind   text := TG_ARGV[0];
  v_date   date;
  v_month  integer;
  v_reason text;
BEGIN
  IF COALESCE(auth.role(), '') NOT IN ('authenticated', 'anon') THEN
    RETURN NEW;
  END IF;
  IF NEW.firm_id IS NULL THEN
    RETURN NEW;
  END IF;

  IF v_kind IN ('case', 'invoice', 'expense') THEN
    -- A deleted row takes no slot (a deleted row can also be synced in).
    IF COALESCE(NEW.row_deleted, false) THEN
      RETURN NEW;
    END IF;
    -- On UPDATE the row only needs a slot when it newly takes one: restored
    -- from deleted, or (invoices / expenses) moved into another financial
    -- year. Otherwise "delete, create more, restore" or "move the date into a
    -- year that has room" would get past the limit.
    IF TG_OP = 'UPDATE' AND NOT COALESCE(OLD.row_deleted, false) THEN
      IF v_kind = 'case' THEN
        RETURN NEW;
      END IF;
      v_month := public.fy_start_month_of(NEW.firm_id);
      IF v_kind = 'invoice' THEN
        IF public.fy_start_date((OLD.invoice_date AT TIME ZONE 'Asia/Kolkata')::date, v_month)
           IS NOT DISTINCT FROM
           public.fy_start_date((NEW.invoice_date AT TIME ZONE 'Asia/Kolkata')::date, v_month) THEN
          RETURN NEW;
        END IF;
      ELSE
        IF public.fy_start_date((OLD.date AT TIME ZONE 'Asia/Kolkata')::date, v_month)
           IS NOT DISTINCT FROM
           public.fy_start_date((NEW.date AT TIME ZONE 'Asia/Kolkata')::date, v_month) THEN
          RETURN NEW;
        END IF;
      END IF;
    END IF;
  END IF;

  IF v_kind = 'employee' THEN
    -- Terminated / deleted rows don't count. On UPDATE only a re-activation
    -- (terminated or deleted -> active) adds to the active count.
    IF COALESCE(NEW.terminated, false) OR COALESCE(NEW.row_deleted, false) THEN
      RETURN NEW;
    END IF;
    IF TG_OP = 'UPDATE'
       AND NOT (COALESCE(OLD.terminated, false) OR COALESCE(OLD.row_deleted, false)) THEN
      RETURN NEW;
    END IF;
  ELSIF v_kind = 'invoice' THEN
    v_date := (NEW.invoice_date AT TIME ZONE 'Asia/Kolkata')::date;
  ELSIF v_kind = 'expense' THEN
    v_date := (NEW.date AT TIME ZONE 'Asia/Kolkata')::date;
  END IF;

  -- Serialise concurrent writes of the same kind for one firm, so two devices
  -- can't both squeeze in under the limit.
  PERFORM pg_advisory_xact_lock(hashtextextended(NEW.firm_id::text || ':' || v_kind, 0));

  v_reason := app.plan_block_reason(v_kind, NEW.firm_id, v_date, NEW.id);
  IF v_reason IS NOT NULL THEN
    RAISE EXCEPTION '%', v_reason USING ERRCODE = 'P0001', HINT = 'subscription_limit';
  END IF;
  RETURN NEW;
END
$$;

-- Storage: refuse a new or larger upload that doesn't fit in what is left of
-- the firm's allocated storage (used_storage is kept current by the existing
-- *_used_storage_aiu triggers).
CREATE OR REPLACE FUNCTION app.enforce_plan_storage()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_new   double precision := 0;
  v_old   double precision := 0;
  v_alloc double precision;
  v_used  double precision;
  v_plan  public.subscriptions;
BEGIN
  IF COALESCE(auth.role(), '') NOT IN ('authenticated', 'anon') THEN
    RETURN NEW;
  END IF;
  IF NEW.firm_id IS NULL THEN
    RETURN NEW;
  END IF;

  IF TG_TABLE_NAME = 'file_manager' THEN
    v_new := CASE WHEN COALESCE(NEW.row_deleted, false) THEN 0 ELSE COALESCE(NEW.file_size, 0) END;
    IF TG_OP = 'UPDATE' THEN
      v_old := CASE WHEN COALESCE(OLD.row_deleted, false) THEN 0 ELSE COALESCE(OLD.file_size, 0) END;
    END IF;
  ELSIF TG_TABLE_NAME = 'cases' THEN
    v_new := CASE WHEN COALESCE(NEW.row_deleted, false) THEN 0 ELSE COALESCE(NEW.final_order_judgement_file_size, 0) END;
    IF TG_OP = 'UPDATE' THEN
      v_old := CASE WHEN COALESCE(OLD.row_deleted, false) THEN 0 ELSE COALESCE(OLD.final_order_judgement_file_size, 0) END;
    END IF;
  ELSIF TG_TABLE_NAME = 'expenses' THEN
    v_new := CASE WHEN COALESCE(NEW.row_deleted, false) THEN 0 ELSE COALESCE(NEW.expence_file_url_size, 0) END;
    IF TG_OP = 'UPDATE' THEN
      v_old := CASE WHEN COALESCE(OLD.row_deleted, false) THEN 0 ELSE COALESCE(OLD.expence_file_url_size, 0) END;
    END IF;
  END IF;

  IF v_new - v_old <= 0 THEN
    RETURN NEW;
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(NEW.firm_id::text || ':storage', 0));

  SELECT f.used_storage, NULLIF(f.allocated_storage, 0)
    INTO v_used, v_alloc
  FROM public.firms f WHERE f.id = NEW.firm_id;
  IF NOT FOUND THEN
    RETURN NEW;
  END IF;

  IF v_alloc IS NULL THEN
    v_plan := app.firm_plan(NEW.firm_id);
    IF v_plan.id IS NULL THEN
      RAISE EXCEPTION 'We could not verify your subscription plan. Please try again later.'
        USING ERRCODE = 'P0001', HINT = 'subscription_limit';
    END IF;
    v_alloc := v_plan.storage_size;
  END IF;

  IF v_alloc > 0 AND COALESCE(v_used, 0) + (v_new - v_old) > v_alloc THEN
    RAISE EXCEPTION 'Storage limit reached. Please upgrade your subscription or free up space.'
      USING ERRCODE = 'P0001', HINT = 'subscription_limit';
  END IF;
  RETURN NEW;
END
$$;

DROP TRIGGER IF EXISTS plan_limit_users_biu    ON public.users;
DROP TRIGGER IF EXISTS plan_limit_cases_bi     ON public.cases;
DROP TRIGGER IF EXISTS plan_limit_invoice_bi   ON public.invoice;
DROP TRIGGER IF EXISTS plan_limit_expenses_bi  ON public.expenses;
DROP TRIGGER IF EXISTS plan_storage_cases_biu  ON public.cases;
DROP TRIGGER IF EXISTS plan_storage_expenses_biu ON public.expenses;
DROP TRIGGER IF EXISTS plan_storage_file_manager_biu ON public.file_manager;

CREATE TRIGGER plan_limit_users_biu
  BEFORE INSERT OR UPDATE OF terminated, row_deleted ON public.users
  FOR EACH ROW EXECUTE FUNCTION app.enforce_plan_limit('employee');

CREATE TRIGGER plan_limit_cases_bi
  BEFORE INSERT ON public.cases
  FOR EACH ROW EXECUTE FUNCTION app.enforce_plan_limit('case');

CREATE TRIGGER plan_limit_invoice_bi
  BEFORE INSERT ON public.invoice
  FOR EACH ROW EXECUTE FUNCTION app.enforce_plan_limit('invoice');

CREATE TRIGGER plan_limit_expenses_bi
  BEFORE INSERT ON public.expenses
  FOR EACH ROW EXECUTE FUNCTION app.enforce_plan_limit('expense');

-- Restoring a deleted row, or moving an invoice / expense into another
-- financial year, takes a slot too (the function decides whether it does).
DROP TRIGGER IF EXISTS plan_limit_cases_bu    ON public.cases;
DROP TRIGGER IF EXISTS plan_limit_invoice_bu  ON public.invoice;
DROP TRIGGER IF EXISTS plan_limit_expenses_bu ON public.expenses;

CREATE TRIGGER plan_limit_cases_bu
  BEFORE UPDATE OF row_deleted ON public.cases
  FOR EACH ROW
  WHEN (COALESCE(OLD.row_deleted, false) AND NOT COALESCE(NEW.row_deleted, false))
  EXECUTE FUNCTION app.enforce_plan_limit('case');

CREATE TRIGGER plan_limit_invoice_bu
  BEFORE UPDATE OF row_deleted, invoice_date ON public.invoice
  FOR EACH ROW
  WHEN (OLD.row_deleted IS DISTINCT FROM NEW.row_deleted
        OR OLD.invoice_date IS DISTINCT FROM NEW.invoice_date)
  EXECUTE FUNCTION app.enforce_plan_limit('invoice');

CREATE TRIGGER plan_limit_expenses_bu
  BEFORE UPDATE OF row_deleted, date ON public.expenses
  FOR EACH ROW
  WHEN (OLD.row_deleted IS DISTINCT FROM NEW.row_deleted
        OR OLD.date IS DISTINCT FROM NEW.date)
  EXECUTE FUNCTION app.enforce_plan_limit('expense');

CREATE TRIGGER plan_storage_cases_biu
  BEFORE INSERT OR UPDATE OF final_order_judgement_file_size, row_deleted ON public.cases
  FOR EACH ROW EXECUTE FUNCTION app.enforce_plan_storage();

CREATE TRIGGER plan_storage_expenses_biu
  BEFORE INSERT OR UPDATE OF expence_file_url_size, row_deleted ON public.expenses
  FOR EACH ROW EXECUTE FUNCTION app.enforce_plan_storage();

CREATE TRIGGER plan_storage_file_manager_biu
  BEFORE INSERT OR UPDATE OF file_size, row_deleted ON public.file_manager
  FOR EACH ROW EXECUTE FUNCTION app.enforce_plan_storage();

-- EXECUTE is only checked when a trigger is created, not when it fires, so
-- none of this needs to be callable over /rest/v1/rpc.
REVOKE ALL ON FUNCTION app.firm_plan(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION app.plan_block_reason(text, uuid, date, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION app.enforce_plan_limit() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION app.enforce_plan_storage() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION app.firm_plan(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION app.plan_block_reason(text, uuid, date, uuid) TO service_role;

-- ── Recurring-expense cron respects the expense limit ────────────────────────
-- It runs as the owner, so the triggers above skip it. Add the same check to
-- its SELECT so a firm at its limit (or with an expired plan) gets no new
-- entries. Entries from one run are evaluated against the same snapshot, so a
-- firm with several headers due on the same day can overshoot by that many.

DO $do$
DECLARE
  v_job bigint;
  v_cmd text;
BEGIN
  SELECT jobid, command INTO v_job, v_cmd
  FROM cron.job WHERE jobname = 'Recuring Expence';

  IF v_job IS NULL THEN
    RAISE EXCEPTION 'cron job "Recuring Expence" not found';
  END IF;
  IF v_cmd LIKE '%plan_block_reason%' THEN
    RETURN;  -- already applied
  END IF;

  v_cmd := replace(
    v_cmd,
    'AND reh.firm_id IS NOT NULL',
    E'AND reh.firm_id IS NOT NULL\n            AND app.plan_block_reason(''expense'', reh.firm_id, v_today) IS NULL'
  );

  IF v_cmd NOT LIKE '%plan_block_reason%' THEN
    RAISE EXCEPTION 'firm_id filter not found in cron command; not changed';
  END IF;

  PERFORM cron.alter_job(v_job, command := v_cmd);
END
$do$;
