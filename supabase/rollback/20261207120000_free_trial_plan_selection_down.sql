-- Rollback for 20261207120000_free_trial_plan_selection.sql.
-- Recreates the Free plan with its last known limits and makes it the default
-- again. Firms already on a trial keep their trial_ends_at value only until
-- the column is dropped below.

DROP FUNCTION IF EXISTS public.start_free_trial(uuid);

SELECT cron.unschedule('trial-emails')
WHERE EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'trial-emails');
DELETE FROM public.subscription_email_log WHERE kind IN ('trial_ending', 'trial_ended');
ALTER TABLE public.subscription_email_log
  DROP CONSTRAINT IF EXISTS subscription_email_log_kind_check;
ALTER TABLE public.subscription_email_log
  ADD CONSTRAINT subscription_email_log_kind_check CHECK (kind IN (
    'purchase_success', 'subscription_expired', 'inactivity_warning'
  ));

DROP TRIGGER IF EXISTS firms_0_no_plan_on_insert ON public.firms;
DROP FUNCTION IF EXISTS public.trg_firms_no_plan_on_insert();

INSERT INTO public.subscriptions (
  id, subscription_name, monthly_price_without_gst, yearly_price_without_gst,
  storage_size, max_active_employee_user, max_cases, max_invoice,
  max_expence_record, max_days_log, max_data_backup_of_finantial_year
) VALUES (
  'b6108b40-ae88-42bd-a05a-b06b6071c1ce', 'Free', 0, 0,
  524288000, 3, 300, 400, 400, 10, 1
) ON CONFLICT (id) DO NOTHING;

ALTER TABLE public.firms
  ALTER COLUMN subscription_id SET DEFAULT 'b6108b40-ae88-42bd-a05a-b06b6071c1ce'::uuid;

-- Firms that never picked a trial go back to Free.
UPDATE public.firms
   SET subscription_id = 'b6108b40-ae88-42bd-a05a-b06b6071c1ce'
 WHERE subscription_id IS NULL;

CREATE OR REPLACE FUNCTION public.trg_firms_protect_system_fields()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
    IF current_user IN ('service_role', 'postgres', 'supabase_admin') THEN
        RETURN NEW;
    END IF;

    IF NEW.subscription_id IS DISTINCT FROM OLD.subscription_id THEN
        RAISE EXCEPTION 'subscription_id cannot be updated directly.';
    END IF;

    IF NEW.paid_upto_date IS DISTINCT FROM OLD.paid_upto_date THEN
        RAISE EXCEPTION 'paid_upto_date cannot be updated directly.';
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

ALTER TABLE public.firms DROP COLUMN IF EXISTS trial_ends_at;
