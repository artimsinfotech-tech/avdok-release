-- Auto-deny everything an employee still has pending when they are terminated.
--
-- Fires when users.terminated flips false -> true (any code path that
-- terminates, web or phone, goes through that column). For that employee:
--   * global_approval rows they raised (action_by)   Pending -> Denied
--   * leaves they applied for (applied_by_id)         Pending/Submitted -> Denied
--   * loans they applied for (employee_id)            Pending -> Rejected
-- Statuses match what the app's own deny actions write (Denied for
-- approvals/leaves, Rejected for loans). The denier is NULL = system, like the
-- loan auto-deny cron. No notification is sent: termination clears users.user_id,
-- so the employee has no login to notify.
--
-- Idempotent: only rows still pending are touched; re-running changes nothing.

CREATE OR REPLACE FUNCTION public.deny_pending_on_user_termination()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_reason constant text := 'Auto denied: the employee was terminated.';
BEGIN
  UPDATE public.global_approval
  SET status        = 'Denied',
      denied_by     = NULL,
      denied_date   = now(),
      denied_reason = v_reason
  WHERE action_by = NEW.id
    AND status = 'Pending'
    AND COALESCE(row_deleted, false) = false;

  UPDATE public.leaves
  SET status                   = 'Denied',
      approved_or_denied_by_id = NULL,
      denied_reason            = v_reason
  WHERE applied_by_id = NEW.id
    AND status IN ('Pending', 'Submitted')
    AND COALESCE(row_deleted, false) = false;

  UPDATE public.loan
  SET status                   = 'Rejected',
      approved_or_denied_by_id = NULL,
      approved_or_denied_date  = now(),
      denied_reason            = v_reason
  WHERE employee_id = NEW.id
    AND status = 'Pending'
    AND COALESCE(row_deleted, false) = false;

  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.deny_pending_on_user_termination()
  FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS deny_pending_on_termination ON public.users;
CREATE TRIGGER deny_pending_on_termination
  AFTER UPDATE OF terminated ON public.users
  FOR EACH ROW
  WHEN (COALESCE(OLD.terminated, false) = false
        AND COALESCE(NEW.terminated, false) = true)
  EXECUTE FUNCTION public.deny_pending_on_user_termination();
