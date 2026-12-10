-- Loan auto-deny: skip terminated (or deleted) employees.
-- Their pending loans are left untouched and they get no notification.

CREATE OR REPLACE FUNCTION public.auto_deny_pending_loans()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_today_ist date;
  v_loan      record;
  v_count     integer := 0;
BEGIN
  v_today_ist := (now() AT TIME ZONE 'Asia/Kolkata')::date;

  FOR v_loan IN
    UPDATE public.loan l
    SET status                   = 'Rejected',
        approved_or_denied_by_id = NULL,
        approved_or_denied_date  = now(),
        denied_reason            =
          'Auto denied: no action was taken within '
          || cfg.auto_deny_days
          || CASE WHEN cfg.auto_deny_days = 1 THEN ' day' ELSE ' days' END
          || ' of submission.'
    FROM (
      SELECT firm_id, MIN(auto_deny_days) AS auto_deny_days
      FROM public.loan_configuration
      WHERE auto_deny_enabled = true
        AND COALESCE(row_deleted, false) = false
        AND auto_deny_days IS NOT NULL
        AND auto_deny_days >= 1
      GROUP BY firm_id
    ) cfg
    WHERE l.firm_id = cfg.firm_id
      AND l.status = 'Pending'
      AND COALESCE(l.row_deleted, false) = false
      AND v_today_ist
          >= (l.created_at AT TIME ZONE 'Asia/Kolkata')::date + cfg.auto_deny_days
      -- Skip terminated / deleted employees.
      AND NOT EXISTS (
        SELECT 1
        FROM public.users eu
        WHERE eu.id = l.employee_id
          AND (COALESCE(eu.terminated, false) = true
               OR COALESCE(eu.row_deleted, false) = true)
      )
    RETURNING l.id, l.employee_id, l.loan_title, l.loan_amount, cfg.auto_deny_days
  LOOP
    v_count := v_count + 1;

    INSERT INTO public.notifications (title, text, route_page, with_sound, send_to)
    SELECT
      'Loan Rejected',
      'Your ' || COALESCE(v_loan.loan_title, 'loan')
        || ' application was automatically rejected because no action was taken within '
        || v_loan.auto_deny_days
        || CASE WHEN v_loan.auto_deny_days = 1 THEN ' day.' ELSE ' days.' END,
      'my_hr_loan',
      true,
      ARRAY[u.user_id]::uuid[]
    FROM public.users u
    WHERE u.id = v_loan.employee_id
      AND u.user_id IS NOT NULL
      AND COALESCE(u.terminated, false) = false
      AND COALESCE(u.row_deleted, false) = false;
  END LOOP;

  RETURN v_count;
END;
$function$;

REVOKE ALL ON FUNCTION public.auto_deny_pending_loans() FROM PUBLIC, anon, authenticated;
