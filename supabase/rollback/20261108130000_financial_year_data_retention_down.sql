-- Undo 20261108130000_financial_year_data_retention.sql
--
-- Stops the cron job and drops the function. It does NOT undo deletions the
-- job already made: soft-deleted rows come back with
--   UPDATE public.invoice  SET row_deleted = false WHERE ...;
--   UPDATE public.expenses SET row_deleted = false WHERE ...;
-- but only until the nightly cleanup purges them (30 days after deletion).
-- The Free plan's backup value is left at 2.

DO $do$
DECLARE
  v_job bigint;
BEGIN
  SELECT jobid INTO v_job FROM cron.job WHERE jobname = 'financial-year-data-retention';
  IF v_job IS NOT NULL THEN
    PERFORM cron.unschedule(v_job);
  END IF;
END
$do$;

DROP FUNCTION IF EXISTS public.soft_delete_expired_financial_year_data(boolean);
