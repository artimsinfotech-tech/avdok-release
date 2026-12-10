-- Coupons are secret: the app must not be able to list them. Until now any
-- signed-in user could `select * from coupon_codes` and read every active
-- code. Now:
--   * a firm can read only coupons it has already paid with (payment history
--     shows the code used, through a coupon_codes(coupon_id) join);
--   * a typed code is checked by public.check_coupon(code, plan), which
--     returns that one coupon's discount or a reason it can't be used.
-- razorpay-create-order reads coupon_codes with the service role and still
-- re-checks everything when the order is placed.
--
-- Rollback: supabase/rollback/20261207140000_hide_coupon_codes_down.sql

DROP POLICY IF EXISTS "Authenticated users can view active coupons" ON public.coupon_codes;
DROP POLICY IF EXISTS "Firms can view coupons they used" ON public.coupon_codes;

CREATE POLICY "Firms can view coupons they used" ON public.coupon_codes
  FOR SELECT TO authenticated
  USING (EXISTS (
    SELECT 1 FROM public.payment_history p
    WHERE p.applied_coupon = coupon_codes.id
      AND p.firm_id = (SELECT app.my_firm())
  ));

-- Checks one typed code for the caller's firm and the plan being bought.
-- Raises (SQLSTATE P0001) with a message safe to show when it can't be used.
CREATE OR REPLACE FUNCTION public.check_coupon(p_code text, p_subscription_id uuid)
RETURNS TABLE (
  id bigint,
  coupon_id text,
  percentage_or_net text,
  percentage integer,
  net double precision
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_coupon public.coupon_codes;
  v_firm uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Please sign in again.' USING ERRCODE = 'P0001';
  END IF;

  SELECT c.* INTO v_coupon FROM public.coupon_codes c
  WHERE upper(c.coupon_id) = upper(btrim(coalesce(p_code, '')))
    AND c.active
  LIMIT 1;
  IF v_coupon.id IS NULL THEN
    RAISE EXCEPTION 'Invalid or inactive coupon code' USING ERRCODE = 'P0001';
  END IF;

  IF cardinality(v_coupon.for_subs) > 0
     AND NOT (p_subscription_id::text = ANY (v_coupon.for_subs)) THEN
    RAISE EXCEPTION 'This coupon is not valid for this plan' USING ERRCODE = 'P0001';
  END IF;

  IF v_coupon.one_time_per_firm THEN
    SELECT u.firm_id INTO v_firm FROM public.users u
    WHERE u.user_id = auth.uid() AND NOT COALESCE(u.row_deleted, false)
    LIMIT 1;
    IF EXISTS (
      SELECT 1 FROM public.payment_history p
      WHERE p.firm_id = v_firm
        AND p.applied_coupon = v_coupon.id
        AND p.status = 'captured'
    ) THEN
      RAISE EXCEPTION 'Your firm has already used this coupon' USING ERRCODE = 'P0001';
    END IF;
  END IF;

  RETURN QUERY SELECT v_coupon.id, v_coupon.coupon_id, v_coupon.percentage_or_net,
                      v_coupon.percentage, v_coupon.net;
END;
$function$;

REVOKE ALL ON FUNCTION public.check_coupon(text, uuid) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.check_coupon(text, uuid) TO authenticated;
