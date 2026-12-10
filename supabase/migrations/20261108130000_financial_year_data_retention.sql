-- Financial-year data retention for invoices and expenses ("FY backup").
--
-- subscriptions.max_data_backup_of_finantial_year = how many financial years
-- of invoices and expenses a plan keeps: the CURRENT financial year plus the
-- (N - 1) before it. Anything dated before the start of the oldest kept year
-- is soft-deleted (row_deleted = true) by a daily cron job.
--
--   Starter 3, Pro 5, Ultra 7 (a firm on its free trial uses its trial plan).
--   Example, Starter (N = 3): during FY 2026-27 the app keeps 2024-25,
--   2025-26 and 2026-27. On 1 Apr 2027 (FY 2027-28 begins) 2024-25 is
--   soft-deleted.
--
-- Only public.invoice and public.expenses are touched, judged by invoice_date
-- and date. Financial year = each firm's own (firms.fy_start_month, default
-- April; see 20261203120000_firm_financial_year_start.sql) in Asia/Kolkata,
-- the same rule as the limits in 20261108120000_enforce_subscription_limits.sql
-- and the app. That migration must be applied before this one runs.
--
-- It is a SOFT delete on purpose: the row stays, row_deleted flips to true and
-- the set_updated_at trigger bumps updated_at, so every device learns about
-- the deletion through the normal sync and removes the row locally. The
-- existing nightly job ("Delete Notifications, Logs, Soft Deleted Rows") then
-- removes soft-deleted rows for good after 30 days, and cleanup-deleted-files
-- removes their attached files.
--
-- A plan value of 0 (or less) means "keep everything". There is no free plan
-- any more (20261207120000_free_trial_plan_selection.sql), so a firm with no
-- plan (it has not picked its trial plan yet) keeps everything: v_free below is
-- NULL and the firm is left out. Rows with no date are never deleted.
--
-- Rollback: supabase/rollback/20261108130000_financial_year_data_retention_down.sql

-- The Free plan keeps two financial years, not one. (No-op once the Free plan
-- has been removed.)
UPDATE public.subscriptions
SET max_data_backup_of_finantial_year = 2
WHERE monthly_price_without_gst = 0
  AND yearly_price_without_gst = 0
  AND max_data_backup_of_finantial_year <> 2;

-- Soft-deletes invoices and expenses older than each firm's plan allows.
-- p_dry_run => only count what would be deleted.
CREATE OR REPLACE FUNCTION public.soft_delete_expired_financial_year_data(
  p_dry_run boolean DEFAULT false
)
RETURNS TABLE (invoices_deleted bigint, expenses_deleted bigint)
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_today  date := (now() AT TIME ZONE 'Asia/Kolkata')::date;
  v_free   integer;
  v_inv    bigint := 0;
  v_exp    bigint := 0;
BEGIN
  SELECT s.max_data_backup_of_finantial_year INTO v_free
  FROM public.subscriptions s
  WHERE s.monthly_price_without_gst = 0 AND s.yearly_price_without_gst = 0
  ORDER BY s.created_at
  LIMIT 1;

  -- firm -> start of the oldest financial year it may keep (each firm's own
  -- financial year, firms.fy_start_month)
  CREATE TEMP TABLE _fy_cutoff ON COMMIT DROP AS
  SELECT f.id AS firm_id,
         make_timestamptz(
           extract(year FROM public.fy_start_date(v_today, COALESCE(f.fy_start_month, 4)))::int
             - (COALESCE(s.max_data_backup_of_finantial_year, v_free) - 1),
           COALESCE(f.fy_start_month, 4), 1, 0, 0, 0, 'Asia/Kolkata'
         ) AS cutoff
  FROM public.firms f
  LEFT JOIN public.subscriptions s ON s.id = f.subscription_id
  WHERE NOT COALESCE(f.row_deleted, false)
    AND COALESCE(s.max_data_backup_of_finantial_year, v_free, 0) > 0;

  IF p_dry_run THEN
    SELECT count(*) INTO v_inv
    FROM public.invoice i JOIN _fy_cutoff c ON c.firm_id = i.firm_id
    WHERE NOT COALESCE(i.row_deleted, false)
      AND i.invoice_date IS NOT NULL AND i.invoice_date < c.cutoff;

    SELECT count(*) INTO v_exp
    FROM public.expenses e JOIN _fy_cutoff c ON c.firm_id = e.firm_id
    WHERE NOT COALESCE(e.row_deleted, false)
      AND e.date IS NOT NULL AND e.date < c.cutoff;
  ELSE
    WITH d AS (
      UPDATE public.invoice i
      SET row_deleted = true
      FROM _fy_cutoff c
      WHERE c.firm_id = i.firm_id
        AND NOT COALESCE(i.row_deleted, false)
        AND i.invoice_date IS NOT NULL AND i.invoice_date < c.cutoff
      RETURNING 1
    )
    SELECT count(*) INTO v_inv FROM d;

    WITH d AS (
      UPDATE public.expenses e
      SET row_deleted = true
      FROM _fy_cutoff c
      WHERE c.firm_id = e.firm_id
        AND NOT COALESCE(e.row_deleted, false)
        AND e.date IS NOT NULL AND e.date < c.cutoff
      RETURNING 1
    )
    SELECT count(*) INTO v_exp FROM d;

    RAISE NOTICE 'FY retention: % invoice(s), % expense(s) soft-deleted', v_inv, v_exp;
  END IF;

  DROP TABLE IF EXISTS _fy_cutoff;
  RETURN QUERY SELECT v_inv, v_exp;
END
$$;

-- Not callable over /rest/v1/rpc; the cron job runs as the owner.
REVOKE ALL ON FUNCTION public.soft_delete_expired_financial_year_data(boolean)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.soft_delete_expired_financial_year_data(boolean)
  TO service_role;

-- Daily at 00:15 IST (18:45 UTC), just after the nightly cleanup job.
DO $do$
DECLARE
  v_job bigint;
BEGIN
  SELECT jobid INTO v_job FROM cron.job WHERE jobname = 'financial-year-data-retention';
  IF v_job IS NOT NULL THEN
    PERFORM cron.unschedule(v_job);
  END IF;
  PERFORM cron.schedule(
    'financial-year-data-retention',
    '45 18 * * *',
    'SELECT public.soft_delete_expired_financial_year_data()'
  );
END
$do$;
