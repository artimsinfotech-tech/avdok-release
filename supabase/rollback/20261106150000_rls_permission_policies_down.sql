-- EMERGENCY ROLLBACK for 20261106150000_rls_permission_policies.sql
-- Restores the previous wide-open policies (any signed-in user can do anything,
-- plus the original role/anon exposure on the tables that had it). Run only if
-- the permission-driven RLS blocks a legitimate flow you cannot fix quickly,
-- then investigate. Not applied automatically (not in supabase/migrations).

DO $do$
DECLARE
  t text; pol record;
  open_tables text[] := ARRAY[
    'appointment_access','appointments','assigned_task','attendance',
    'attendance_configuration','attendance_or_leave_deduction_amount',
    'bench_list','case_type','cases','clients','court_complex','designation',
    'district','drive_connections','emp_bank_details','emp_payroll_addition',
    'emp_payroll_deduction','establishment_list','expenses','file_manager',
    'global_approval','gst','hearing_date','high_court_list','holiday_list',
    'invoice','invoice_settings','last_notification_updated_at','leave_package',
    'leave_type','leaves','loan','loan_configuration','logs','notifications',
    'payroll_configuration','payslip_list','per_emp_salary',
    'per_employee_pf_config','permissions','profiles','receipt_payment',
    'recurring_expense_header','services','support_tickets','tasks',
    'tribunal_list','users'];
BEGIN
  FOREACH t IN ARRAY open_tables LOOP
    FOR pol IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename=t LOOP
      EXECUTE format('DROP POLICY %I ON public.%I', pol.policyname, t);
    END LOOP;
    EXECUTE format('CREATE POLICY "All" ON public.%I FOR ALL USING (true) WITH CHECK (true)', t);
  END LOOP;

  -- firms
  DROP POLICY IF EXISTS firms_select ON public.firms;
  DROP POLICY IF EXISTS firms_insert_owner ON public.firms;
  DROP POLICY IF EXISTS firms_update_owner ON public.firms;
  CREATE POLICY firms_select_all ON public.firms FOR SELECT USING (true);
  CREATE POLICY firms_insert_owner ON public.firms FOR INSERT WITH CHECK (owner_id = auth.uid());
  CREATE POLICY firms_update_owner ON public.firms FOR UPDATE
    USING (owner_id = auth.uid()) WITH CHECK (owner_id = auth.uid());

  -- payment_history
  FOR pol IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename='payment_history' LOOP
    EXECUTE format('DROP POLICY %I ON public.payment_history', pol.policyname);
  END LOOP;
  CREATE POLICY "Users can read own firm payment_history" ON public.payment_history
    FOR SELECT TO authenticated USING (true);
  CREATE POLICY "Users can insert own firm payment_history" ON public.payment_history
    FOR INSERT TO authenticated WITH CHECK (firm_id IN (
      SELECT f.id FROM firms f JOIN users u ON u.firm_id = f.id WHERE u.user_id = auth.uid()));
  CREATE POLICY "Users can update own firm payment_history" ON public.payment_history
    FOR UPDATE TO authenticated USING (firm_id IN (
      SELECT f.id FROM firms f JOIN users u ON u.firm_id = f.id WHERE u.user_id = auth.uid()));
END
$do$;

DROP TRIGGER IF EXISTS users_protect_fields ON public.users;
