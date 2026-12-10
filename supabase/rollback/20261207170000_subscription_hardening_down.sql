-- Rollback for 20261207170000_subscription_hardening.sql.
DO $do$
DECLARE
  t text;
BEGIN
  FOR t IN SELECT c.relname FROM pg_trigger g JOIN pg_class c ON c.oid = g.tgrelid
           WHERE g.tgname = 'plan_active_biu' LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS plan_active_biu ON public.%I', t);
  END LOOP;
END
$do$;
DROP FUNCTION IF EXISTS app.enforce_plan_active();

UPDATE storage.buckets SET file_size_limit = NULL WHERE id = 'avdok-files';

-- Back to the previous protections (no used_storage rule).
CREATE OR REPLACE FUNCTION public.trg_firms_protect_system_fields()
RETURNS trigger LANGUAGE plpgsql SET search_path TO 'public', 'pg_temp'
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

CREATE OR REPLACE FUNCTION public.trg_firms_no_plan_on_insert()
RETURNS trigger LANGUAGE plpgsql SET search_path TO 'public', 'pg_temp'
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

-- The payment_history write policies are NOT restored: they were the hole.
-- (Original definitions, if ever really needed:
--  INSERT WITH CHECK (firm_id = app.my_firm() AND app.is_admin());
--  UPDATE USING/WITH CHECK (firm_id = app.my_firm() AND app.is_admin()).)
