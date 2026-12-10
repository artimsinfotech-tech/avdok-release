-- Coupon guessing and account-creation guards.
--
-- Coupons: codes are never listed; a firm has to type one. But
--   * check_coupon answered as often as anyone asked, so codes could be
--     guessed by trying many; and
--   * razorpay-create-order took a coupon by its numeric id (1, 2, 3 ...), so
--     a direct call could apply any active coupon without knowing its code.
-- Now every wrong try (unknown code, wrong plan, already used) is logged, and
-- after 10 wrong tries in an hour by the same person or firm, codes are not
-- checked at all until the hour passes. razorpay-create-order also needs the
-- code itself, and logs and counts wrong tries the same way.
--
-- check_coupon reports a refusal in an `error` column instead of raising:
-- an exception would undo the log row written in the same call.
--
-- Accounts: the create_user edge function creates sign-in accounts. It used to
-- serve any signed-in user. It now serves firm admins with an active plan, at
-- most 25 a day per firm, logged in account_creation_log.
--
-- Rollback: supabase/rollback/20261207180000_coupon_and_account_guards_down.sql

-- ── Coupon tries ─────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.coupon_attempts (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  created_at timestamptz NOT NULL DEFAULT now(),
  user_id uuid,                -- auth.users id
  firm_id uuid,
  code text,
  ok boolean NOT NULL DEFAULT false
);
CREATE INDEX IF NOT EXISTS coupon_attempts_user_idx ON public.coupon_attempts (user_id, created_at);
CREATE INDEX IF NOT EXISTS coupon_attempts_firm_idx ON public.coupon_attempts (firm_id, created_at);
ALTER TABLE public.coupon_attempts ENABLE ROW LEVEL SECURITY;  -- no policies: server only

-- Wrong tries in the last hour by this person or this firm.
CREATE OR REPLACE FUNCTION public.coupon_failures_last_hour(p_user uuid, p_firm uuid)
RETURNS integer
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
  SELECT count(*)::integer FROM public.coupon_attempts a
  WHERE NOT a.ok
    AND a.created_at > now() - interval '1 hour'
    AND (a.user_id = p_user OR (p_firm IS NOT NULL AND a.firm_id = p_firm))
$$;
REVOKE ALL ON FUNCTION public.coupon_failures_last_hour(uuid, uuid) FROM public, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.coupon_failures_last_hour(uuid, uuid) TO service_role;

DROP FUNCTION IF EXISTS public.check_coupon(text, uuid);
CREATE FUNCTION public.check_coupon(p_code text, p_subscription_id uuid)
RETURNS TABLE(id bigint, coupon_id text, percentage_or_net text, percentage integer,
              net double precision, error text)
LANGUAGE plpgsql
VOLATILE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_coupon public.coupon_codes;
  v_uid    uuid := auth.uid();
  v_firm   uuid;
  v_code   text := upper(btrim(coalesce(p_code, '')));
  v_error  text;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Please sign in again.' USING ERRCODE = 'P0001';
  END IF;

  SELECT u.firm_id INTO v_firm FROM public.users u
  WHERE u.user_id = v_uid AND NOT COALESCE(u.row_deleted, false)
  LIMIT 1;

  IF public.coupon_failures_last_hour(v_uid, v_firm) >= 10 THEN
    RETURN QUERY SELECT NULL::bigint, NULL::text, NULL::text, NULL::integer,
      NULL::double precision,
      'Too many wrong coupon codes. Please try again in an hour.'::text;
    RETURN;
  END IF;

  SELECT c.* INTO v_coupon FROM public.coupon_codes c
  WHERE upper(c.coupon_id) = v_code AND c.active
  LIMIT 1;

  IF v_coupon.id IS NULL THEN
    v_error := 'Invalid or inactive coupon code';
  ELSIF cardinality(v_coupon.for_subs) > 0
        AND NOT (p_subscription_id::text = ANY (v_coupon.for_subs)) THEN
    v_error := 'This coupon is not valid for this plan';
  ELSIF v_coupon.one_time_per_firm AND EXISTS (
          SELECT 1 FROM public.payment_history p
          WHERE p.firm_id = v_firm
            AND p.applied_coupon = v_coupon.id
            AND p.status = 'captured') THEN
    v_error := 'Your firm has already used this coupon';
  END IF;

  INSERT INTO public.coupon_attempts (user_id, firm_id, code, ok)
  VALUES (v_uid, v_firm, left(v_code, 64), v_error IS NULL);

  IF v_error IS NOT NULL THEN
    RETURN QUERY SELECT NULL::bigint, NULL::text, NULL::text, NULL::integer,
      NULL::double precision, v_error;
    RETURN;
  END IF;

  RETURN QUERY SELECT v_coupon.id, v_coupon.coupon_id, v_coupon.percentage_or_net,
                      v_coupon.percentage, v_coupon.net, NULL::text;
END;
$function$;
REVOKE ALL ON FUNCTION public.check_coupon(text, uuid) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.check_coupon(text, uuid) TO authenticated;

-- Old tries are only needed for the one-hour window.
SELECT cron.unschedule(jobid) FROM cron.job WHERE jobname = 'coupon-attempts-cleanup';
SELECT cron.schedule('coupon-attempts-cleanup', '40 3 * * *',
  $$DELETE FROM public.coupon_attempts WHERE created_at < now() - interval '7 days'$$);

-- ── Account creation log ─────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.account_creation_log (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  created_at timestamptz NOT NULL DEFAULT now(),
  firm_id uuid NOT NULL REFERENCES public.firms(id) ON DELETE CASCADE,
  created_by uuid NOT NULL,     -- auth.users id of the admin
  new_user_id uuid,             -- auth.users id created
  email text
);
CREATE INDEX IF NOT EXISTS account_creation_log_firm_idx
  ON public.account_creation_log (firm_id, created_at);
ALTER TABLE public.account_creation_log ENABLE ROW LEVEL SECURITY;  -- server only
