-- Trigger / cron helper functions were callable by any client through
-- /rest/v1/rpc/<name> (the Supabase advisor flags them: anon_ and
-- authenticated_security_definer_function_executable). Several run as the table
-- owner and bypass RLS, e.g. recalculate_client_balance(uuid) accepts ANY
-- client id. Nothing in the app calls them over RPC (the only .rpc() calls are
-- list_my_sessions / revoke_my_session / register_session_device / email_in_use).
--
-- EXECUTE is only checked when a trigger is created, not when it fires, and
-- pg_cron / definer-to-definer calls run as the owner, so revoking is safe.
-- search_path is also pinned on the trigger functions the advisor lists.

DO $do$
DECLARE
  f record;
BEGIN
  FOR f IN
    SELECT p.oid::regprocedure AS sig
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN (
        'auto_deny_pending_loans', 'check_duplicate_fcm_token',
        'cleanup_paused_emp_payroll_entries', 'create_default_loan_configuration',
        'create_hearing_notifications', 'deny_pending_on_user_termination',
        'firm_last_activity',
        'handle_new_firm_create_invoice_settings_and_attendance_configur',
        'handle_subscriptions_updated_at', 'invoice_set_invoice_number_trg_fn',
        'notify_admin_user_created', 'recalc_client_balance_from_invoice',
        'recalc_client_balance_from_receipt_payment', 'recalculate_client_balance',
        'send_appointment_notifications', 'send_birthday_notifications',
        'set_expence_number_on_expenses_insert',
        'set_payment_number_on_receipt_payment_insert',
        'trg_recompute_firms_used_storage', 'update_firms_allocated_storage',
        'update_invoice_receipt_amount_fn', 'find_orphan_storage_objects'
      )
  LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f.sig);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', f.sig);
  END LOOP;
END
$do$;

-- Session RPCs are for signed-in users only.
REVOKE ALL ON FUNCTION public.list_my_sessions() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.revoke_my_session(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.register_session_device(text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.list_my_sessions() TO authenticated;
GRANT EXECUTE ON FUNCTION public.revoke_my_session(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.register_session_device(text, text, text) TO authenticated;

ALTER FUNCTION public.trg_users_protect_fields()              SET search_path = public, pg_temp;
ALTER FUNCTION public.trg_firms_protect_system_fields()       SET search_path = public, pg_temp;
ALTER FUNCTION public.trg_firms_set_allocated_storage()       SET search_path = public, pg_temp;
ALTER FUNCTION public.trg_expenses_credit_payment_amount()    SET search_path = public, pg_temp;
ALTER FUNCTION public.update_loan_balance_from_statement()    SET search_path = public, pg_temp;
ALTER FUNCTION public.handle_updated_at()                     SET search_path = public, pg_temp;
ALTER FUNCTION public.handle_payment_history_updated_at()     SET search_path = public, pg_temp;
