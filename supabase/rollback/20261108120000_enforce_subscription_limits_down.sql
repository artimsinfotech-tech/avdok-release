-- Undo 20261108120000_enforce_subscription_limits.sql

DROP TRIGGER IF EXISTS plan_limit_users_biu          ON public.users;
DROP TRIGGER IF EXISTS plan_limit_cases_bi           ON public.cases;
DROP TRIGGER IF EXISTS plan_limit_invoice_bi         ON public.invoice;
DROP TRIGGER IF EXISTS plan_limit_expenses_bi        ON public.expenses;
DROP TRIGGER IF EXISTS plan_limit_cases_bu          ON public.cases;
DROP TRIGGER IF EXISTS plan_limit_invoice_bu        ON public.invoice;
DROP TRIGGER IF EXISTS plan_limit_expenses_bu       ON public.expenses;
DROP TRIGGER IF EXISTS plan_storage_cases_biu        ON public.cases;
DROP TRIGGER IF EXISTS plan_storage_expenses_biu     ON public.expenses;
DROP TRIGGER IF EXISTS plan_storage_file_manager_biu ON public.file_manager;

-- Take the limit check back out of the recurring-expense cron first: it calls
-- app.plan_block_reason, which is dropped below.
DO $do$
DECLARE
  v_job bigint;
  v_cmd text;
BEGIN
  SELECT jobid, command INTO v_job, v_cmd
  FROM cron.job WHERE jobname = 'Recuring Expence';
  IF v_job IS NOT NULL AND v_cmd LIKE '%plan_block_reason%' THEN
    v_cmd := replace(
      v_cmd,
      E'\n            AND app.plan_block_reason(''expense'', reh.firm_id, v_today) IS NULL',
      ''
    );
    IF v_cmd LIKE '%plan_block_reason%' THEN
      RAISE EXCEPTION 'could not remove the limit check from the cron command';
    END IF;
    PERFORM cron.alter_job(v_job, command := v_cmd);
  END IF;
END
$do$;

DROP FUNCTION IF EXISTS app.enforce_plan_limit();
DROP FUNCTION IF EXISTS app.enforce_plan_storage();
DROP FUNCTION IF EXISTS app.plan_block_reason(text, uuid, date, uuid);
DROP FUNCTION IF EXISTS app.firm_plan(uuid);
