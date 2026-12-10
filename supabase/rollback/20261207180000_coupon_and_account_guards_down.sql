-- Rollback for 20261207180000_coupon_and_account_guards.sql.
-- Redeploy the previous create_user and razorpay-create-order first, and ship
-- an app that expects check_coupon to raise (the column-based app keeps
-- working with the old function only for valid codes).
SELECT cron.unschedule(jobid) FROM cron.job WHERE jobname = 'coupon-attempts-cleanup';
DROP FUNCTION IF EXISTS public.check_coupon(text, uuid);
CREATE FUNCTION public.check_coupon(p_code text, p_subscription_id uuid)
RETURNS TABLE(id bigint, coupon_id text, percentage_or_net text, percentage integer, net double precision)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_coupon public.coupon_codes;
  v_firm uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Please sign in again.' USING ERRCODE = 'P0001';
  END IF;
  SELECT c.* INTO v_coupon FROM public.coupon_codes c
  WHERE upper(c.coupon_id) = upper(btrim(coalesce(p_code, ''))) AND c.active LIMIT 1;
  IF v_coupon.id IS NULL THEN
    RAISE EXCEPTION 'Invalid or inactive coupon code' USING ERRCODE = 'P0001';
  END IF;
  IF cardinality(v_coupon.for_subs) > 0 AND NOT (p_subscription_id::text = ANY (v_coupon.for_subs)) THEN
    RAISE EXCEPTION 'This coupon is not valid for this plan' USING ERRCODE = 'P0001';
  END IF;
  IF v_coupon.one_time_per_firm THEN
    SELECT u.firm_id INTO v_firm FROM public.users u
    WHERE u.user_id = auth.uid() AND NOT COALESCE(u.row_deleted, false) LIMIT 1;
    IF EXISTS (SELECT 1 FROM public.payment_history p WHERE p.firm_id = v_firm
               AND p.applied_coupon = v_coupon.id AND p.status = 'captured') THEN
      RAISE EXCEPTION 'Your firm has already used this coupon' USING ERRCODE = 'P0001';
    END IF;
  END IF;
  RETURN QUERY SELECT v_coupon.id, v_coupon.coupon_id, v_coupon.percentage_or_net, v_coupon.percentage, v_coupon.net;
END;
$function$;
REVOKE ALL ON FUNCTION public.check_coupon(text, uuid) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.check_coupon(text, uuid) TO authenticated;
DROP FUNCTION IF EXISTS public.coupon_failures_last_hour(uuid, uuid);
DROP TABLE IF EXISTS public.coupon_attempts;
DROP TABLE IF EXISTS public.account_creation_log;
