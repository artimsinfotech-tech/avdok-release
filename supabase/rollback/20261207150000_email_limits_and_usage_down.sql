-- Rollback for 20261207150000_email_limits_and_usage.sql.
-- Redeploy the previous send_email edge function first (it does not read the
-- log), then run this.
DROP FUNCTION IF EXISTS public.firm_usage();
DROP FUNCTION IF EXISTS public.firm_emails_used_this_month(uuid);
DROP FUNCTION IF EXISTS public.ist_next_month_start();
DROP FUNCTION IF EXISTS public.ist_month_start();
DROP TABLE IF EXISTS public.email_send_log;
ALTER TABLE public.subscriptions DROP COLUMN IF EXISTS max_emails_per_month;
