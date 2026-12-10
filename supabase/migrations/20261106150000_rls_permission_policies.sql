-- Dynamic, permission-driven RLS — steps 2-4 of the plan in ONE migration:
--   * every table: anon locked out, rows confined to the caller's firm
--   * writes follow the per-firm `permissions` rows (designation row, replaced
--     by an employee-specific row), exactly like the app's own checks
--   * sensitive HR / payroll tables: reads need access to that tab (or be your own row)
--
-- Delete in this app is a soft delete (UPDATE row_deleted = true), so:
--   INSERT  needs can_create | manages_approval
--   UPDATE  needs can_update | manages_approval  (can_delete | manages_approval
--           when the update sets row_deleted = true)
--   DELETE  (hard; only used to roll back a failed multi-table sync)
--           needs can_create | can_delete | manages_approval
-- manages_approval is included because an approver performs the real write
-- after a "needs approval" user files a global_approval row.
--
-- Rollback: supabase/rollback/20261106150000_rls_permission_policies_down.sql

-- ── Extra helpers ────────────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION app.my_permission_row()
RETURNS public.permissions
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT p.*
  FROM public.permissions p
  JOIN public.users u
    ON u.user_id = auth.uid()
   AND COALESCE(u.row_deleted, false) = false
  WHERE p.dsg_id = u.designation_id
    AND COALESCE(p.row_deleted, false) = false
    AND (p.emp_id IS NULL OR p.emp_id = auth.uid())
  ORDER BY (p.emp_id IS NOT NULL) DESC,
           p.updated_at DESC NULLS LAST,
           p.created_at DESC NULLS LAST
  LIMIT 1
$$;

CREATE OR REPLACE FUNCTION app.can(p_action text, p_tabs text[])
RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  r   public.permissions;
  arr text[];
BEGIN
  IF app.is_admin() THEN RETURN true; END IF;
  r := app.my_permission_row();
  IF r.id IS NULL THEN RETURN false; END IF;
  arr := CASE p_action
    WHEN 'manages_approval'      THEN r.manages_approval
    WHEN 'can_view'              THEN r.can_view
    WHEN 'can_view_all'          THEN r.can_view_all
    WHEN 'can_create'            THEN r.can_create
    WHEN 'create_needs_approval' THEN r.create_needs_approval
    WHEN 'can_update'            THEN r.can_update
    WHEN 'update_needs_approval' THEN r.update_needs_approval
    WHEN 'can_delete'            THEN r.can_delete
    WHEN 'delete_needs_approval' THEN r.delete_needs_approval
    ELSE NULL
  END;
  RETURN COALESCE(arr && p_tabs, false);
END;
$$;

-- Any right at all on one of the tabs (used for reading sensitive tables).
CREATE OR REPLACE FUNCTION app.has_access(p_tabs text[])
RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE r public.permissions;
BEGIN
  IF app.is_admin() THEN RETURN true; END IF;
  r := app.my_permission_row();
  IF r.id IS NULL THEN RETURN false; END IF;
  RETURN COALESCE(
    (r.can_view || r.can_view_all || r.can_create || r.can_update
       || r.can_delete || r.manages_approval) && p_tabs,
    false);
END;
$$;

-- Approves requests for at least one tab (or is an admin).
CREATE OR REPLACE FUNCTION app.manages_any()
RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE r public.permissions;
BEGIN
  IF app.is_admin() THEN RETURN true; END IF;
  r := app.my_permission_row();
  IF r.id IS NULL THEN RETURN false; END IF;
  RETURN COALESCE(array_length(r.manages_approval, 1), 0) > 0;
END;
$$;

REVOKE ALL ON FUNCTION app.my_permission_row() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION app.has_access(text[])  FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION app.manages_any()       FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION app.my_permission_row() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION app.has_access(text[])  TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION app.manages_any()       TO authenticated, service_role;

-- ── Policy generator (kept so future tables can be onboarded in one line) ───
--   p_tabs       tab ids guarding the table (NULL = any firm member may write)
--   p_extra      extra "feeder" tabs whose screens also create/update rows here
--                (e.g. the case form adds clients). They grant read, create and
--                update only - never delete or approval rights.
--   p_read       'firm'      any firm member may read
--                'sensitive' needs some right on p_tabs, or the row is yours
--   p_self_col   column holding the owning employee's users.id
--   p_self_write 'none' | 'own' (insert/update own rows) |
--                'request' (own rows, only while status = 'Pending') |
--                'assignee' (update own rows only)
CREATE OR REPLACE FUNCTION app._apply(
  p_table text,
  p_tabs text[],
  p_read text DEFAULT 'firm',
  p_self_col text DEFAULT NULL,
  p_self_write text DEFAULT 'none',
  p_extra text[] DEFAULT NULL
) RETURNS void
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $fn$
DECLARE
  pol record;
  firm text := 'firm_id = (select app.my_firm())';
  tabs text;
  tabs_w text;
  c_create text; c_create_own text; c_update text; c_delete text; c_mgr text; c_access text;
  self_eq text;
  has_deleted boolean;
  deleted text;
  s_ins text := ''; s_upd_using text := ''; s_upd_check text := ''; s_del text := '';
  sel text; ins text; upd_using text; upd_check text; del text;
BEGIN
  SELECT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = p_table AND column_name = 'row_deleted'
  ) INTO has_deleted;
  deleted := CASE WHEN has_deleted THEN 'coalesce(row_deleted, false)' ELSE 'false' END;

  IF p_tabs IS NULL THEN
    c_create := 'true'; c_create_own := 'true'; c_update := 'true'; c_delete := 'true';
    c_mgr := 'true'; c_access := 'true';
  ELSE
    tabs   := quote_literal(p_tabs::text) || '::text[]';
    tabs_w := quote_literal((p_tabs || COALESCE(p_extra, ARRAY[]::text[]))::text) || '::text[]';
    c_create := format('(select app.can(%L, %s))', 'can_create', tabs_w);
    c_create_own := format('(select app.can(%L, %s))', 'can_create', tabs);
    c_update := format('(select app.can(%L, %s))', 'can_update', tabs_w);
    c_delete := format('(select app.can(%L, %s))', 'can_delete', tabs);
    c_mgr    := format('(select app.can(%L, %s))', 'manages_approval', tabs);
    c_access := format('(select app.has_access(%s))', tabs_w);
  END IF;

  IF p_self_col IS NOT NULL THEN
    self_eq := format('%I = (select app.my_member_id())', p_self_col);
    IF p_self_write = 'own' THEN
      s_ins := ' or ' || self_eq;
      s_upd_using := ' or ' || self_eq;
      s_upd_check := ' or ' || self_eq;
      s_del := ' or ' || self_eq;
    ELSIF p_self_write = 'request' THEN
      s_ins := ' or (' || self_eq || ' and status = ''Pending'')';
      s_upd_using := ' or (' || self_eq || ' and status = ''Pending'')';
      s_upd_check := ' or (' || self_eq || ' and status = ''Pending'')';
      s_del := ' or ' || self_eq;
    ELSIF p_self_write = 'assignee' THEN
      s_upd_using := ' or ' || self_eq;
      s_upd_check := ' or ' || self_eq;
    END IF;
  END IF;

  sel := CASE
    WHEN p_read = 'sensitive' THEN
      firm || ' and (' || c_access
           || CASE WHEN self_eq IS NOT NULL THEN ' or ' || self_eq ELSE '' END || ')'
    ELSE firm
  END;
  ins := firm || ' and (' || c_create || ' or ' || c_mgr || s_ins || ')';
  upd_using := firm || ' and (' || c_update || ' or ' || c_delete || ' or ' || c_mgr || s_upd_using || ')';
  upd_check := firm || ' and ((not ' || deleted || ' and (' || c_update || ' or ' || c_mgr || '))'
            || ' or (' || deleted || ' and (' || c_delete || ' or ' || c_mgr || '))' || s_upd_check || ')';
  del := firm || ' and (' || c_create_own || ' or ' || c_delete || ' or ' || c_mgr || s_del || ')';

  FOR pol IN
    SELECT policyname FROM pg_policies WHERE schemaname = 'public' AND tablename = p_table
  LOOP
    EXECUTE format('DROP POLICY %I ON public.%I', pol.policyname, p_table);
  END LOOP;

  EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', p_table);
  EXECUTE format('CREATE POLICY rls_select ON public.%I FOR SELECT TO authenticated USING (%s)', p_table, sel);
  EXECUTE format('CREATE POLICY rls_insert ON public.%I FOR INSERT TO authenticated WITH CHECK (%s)', p_table, ins);
  EXECUTE format('CREATE POLICY rls_update ON public.%I FOR UPDATE TO authenticated USING (%s) WITH CHECK (%s)', p_table, upd_using, upd_check);
  EXECUTE format('CREATE POLICY rls_delete ON public.%I FOR DELETE TO authenticated USING (%s)', p_table, del);
END;
$fn$;

REVOKE ALL ON FUNCTION app._apply(text, text[], text, text, text, text[])
  FROM PUBLIC, anon, authenticated;

-- ── Firm tables: open reads, permission-gated writes ─────────────────────────
SELECT app._apply('cases',                    ARRAY['cases']);
SELECT app._apply('hearing_date',             ARRAY['cases','calender_hearing_date'], 'firm', NULL, 'none', ARRAY['calendar']);
SELECT app._apply('appointments',             ARRAY['calendar','calender_appointments'], 'firm', 'created_by', 'own');
SELECT app._apply('tasks',                    ARRAY['tasks']);
SELECT app._apply('assigned_task',            ARRAY['tasks'], 'firm', 'assigned_to', 'assignee');
SELECT app._apply('clients',                  ARRAY['clients'], 'firm', NULL, 'none', ARRAY['cases','accounts_invoice','accounts_receipts','accounts_expenses']);
SELECT app._apply('services',                 ARRAY['services'], 'firm', NULL, 'none', ARRAY['accounts_invoice']);
SELECT app._apply('leave_type',               ARRAY['leave_type']);
SELECT app._apply('leave_package',            ARRAY['leave'], 'firm', NULL, 'none', ARRAY['leave_type']);
SELECT app._apply('invoice',                  ARRAY['accounts_invoice']);
SELECT app._apply('invoice_settings',         ARRAY['accounts_invoice_layout'], 'firm', NULL, 'none', ARRAY['accounts_invoice']);
SELECT app._apply('gst',                      ARRAY['services','accounts_invoice_layout'], 'firm', NULL, 'none', ARRAY['accounts_invoice']);
SELECT app._apply('expenses',                 ARRAY['accounts_expenses']);
SELECT app._apply('recurring_expense_header', ARRAY['accounts_expenses']);
SELECT app._apply('receipt_payment',          ARRAY['accounts_receipts'], 'firm', NULL, 'none', ARRAY['accounts_invoice']);
SELECT app._apply('holiday_list',             ARRAY['holiday_list']);
SELECT app._apply('attendance_configuration', ARRAY['attendance']);
SELECT app._apply('loan_configuration',       ARRAY['loan']);
SELECT app._apply('payroll_configuration',    ARRAY['payroll']);
-- Any firm member (folder-level sharing is enforced by the app).
SELECT app._apply('file_manager',             NULL);
SELECT app._apply('drive_connections',        NULL);

-- ── Sensitive HR / payroll tables: reads need tab access or your own row ─────
SELECT app._apply('leaves',                   ARRAY['leave'],   'sensitive', 'applied_by_id', 'request');
SELECT app._apply('loan',                     ARRAY['loan'],    'sensitive', 'employee_id',   'request');
SELECT app._apply('attendance',               ARRAY['attendance'], 'sensitive', 'employee_id', 'own');
SELECT app._apply('payslip_list',             ARRAY['payroll'], 'sensitive', 'employee_id');
SELECT app._apply('per_emp_salary',           ARRAY['payroll'], 'sensitive', 'employee_id');
SELECT app._apply('emp_bank_details',         ARRAY['payroll'], 'sensitive', 'employee_id');
SELECT app._apply('per_employee_pf_config',   ARRAY['payroll'], 'sensitive', 'employee_id');
SELECT app._apply('emp_payroll_addition',     ARRAY['payroll'], 'sensitive', 'employee_id');
SELECT app._apply('emp_payroll_deduction',    ARRAY['payroll'], 'sensitive', 'employee_id');
SELECT app._apply('attendance_or_leave_deduction_amount',
                  ARRAY['payroll'], 'sensitive', 'employee_id', 'none', ARRAY['attendance','leave']);

-- ── Reference data: read-only for signed-in users (writes via service role) ──
DO $do$
DECLARE t text; pol record;
BEGIN
  FOREACH t IN ARRAY ARRAY['district','case_type','court_complex','bench_list',
                           'high_court_list','establishment_list','tribunal_list']
  LOOP
    FOR pol IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename=t LOOP
      EXECUTE format('DROP POLICY %I ON public.%I', pol.policyname, t);
    END LOOP;
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY rls_select ON public.%I FOR SELECT TO authenticated USING (true)', t);
  END LOOP;
END
$do$;

-- ── users ────────────────────────────────────────────────────────────────────
-- Privileged-field changes are additionally blocked by trg_users_protect_fields.
DO $do$
DECLARE pol record;
BEGIN
  FOR pol IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename='users' LOOP
    EXECUTE format('DROP POLICY %I ON public.users', pol.policyname);
  END LOOP;
END
$do$;

CREATE POLICY rls_select ON public.users FOR SELECT TO authenticated
  USING (user_id = auth.uid()
         OR firm_id = (select app.my_firm()));

-- Onboarding: you may create your own firm-less row. Admins add employees.
CREATE POLICY rls_insert ON public.users FOR INSERT TO authenticated
  WITH CHECK (
    (user_id = auth.uid() AND firm_id IS NULL)
    OR (firm_id = (select app.my_firm()) AND (select app.is_admin()))
  );

CREATE POLICY rls_update ON public.users FOR UPDATE TO authenticated
  USING (
    user_id = auth.uid()
    OR (firm_id = (select app.my_firm()) AND (select app.is_admin()))
  )
  WITH CHECK (
    user_id = auth.uid()
    OR (firm_id = (select app.my_firm()) AND (select app.is_admin()))
  );

CREATE POLICY rls_delete ON public.users FOR DELETE TO authenticated
  USING (firm_id = (select app.my_firm()) AND (select app.is_admin()));

-- ── designation / permissions: firm members read, admins write ───────────────
DO $do$
DECLARE t text; pol record;
BEGIN
  FOREACH t IN ARRAY ARRAY['designation','permissions'] LOOP
    FOR pol IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename=t LOOP
      EXECUTE format('DROP POLICY %I ON public.%I', pol.policyname, t);
    END LOOP;
    EXECUTE format('CREATE POLICY rls_select ON public.%I FOR SELECT TO authenticated USING (firm_id = (select app.my_firm()))', t);
    EXECUTE format('CREATE POLICY rls_insert ON public.%I FOR INSERT TO authenticated WITH CHECK (firm_id = (select app.my_firm()) AND (select app.is_admin()))', t);
    EXECUTE format('CREATE POLICY rls_update ON public.%I FOR UPDATE TO authenticated USING (firm_id = (select app.my_firm()) AND (select app.is_admin())) WITH CHECK (firm_id = (select app.my_firm()) AND (select app.is_admin()))', t);
    EXECUTE format('CREATE POLICY rls_delete ON public.%I FOR DELETE TO authenticated USING (firm_id = (select app.my_firm()) AND (select app.is_admin()))', t);
  END LOOP;
END
$do$;

-- ── firms ────────────────────────────────────────────────────────────────────
-- Insert/update rules are unchanged (owner only; trg_firms_protect_system_fields
-- still guards owner/subscription/storage). Reads are now limited to your firm.
DROP POLICY IF EXISTS firms_select_all ON public.firms;
DROP POLICY IF EXISTS firms_insert_owner ON public.firms;
DROP POLICY IF EXISTS firms_update_owner ON public.firms;
CREATE POLICY firms_select ON public.firms FOR SELECT TO authenticated
  USING (id = (select app.my_firm()) OR owner_id = auth.uid());
CREATE POLICY firms_insert_owner ON public.firms FOR INSERT TO authenticated
  WITH CHECK (owner_id = auth.uid());
CREATE POLICY firms_update_owner ON public.firms FOR UPDATE TO authenticated
  USING (owner_id = auth.uid()) WITH CHECK (owner_id = auth.uid());

-- ── global_approval ──────────────────────────────────────────────────────────
-- Anyone files a request as themselves; approvers/admins act on them.
-- Requests touching HR/payroll tables are only visible to their sender and approvers.
DO $do$
DECLARE pol record;
BEGIN
  FOR pol IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename='global_approval' LOOP
    EXECUTE format('DROP POLICY %I ON public.global_approval', pol.policyname);
  END LOOP;
END
$do$;

CREATE POLICY rls_select ON public.global_approval FOR SELECT TO authenticated
  USING (
    firm_id = (select app.my_firm())
    AND (
      action_by = (select app.my_member_id())
      OR (select app.manages_any())
      OR table_name IS NULL
      OR table_name NOT IN ('loan','leaves','attendance','payslip_list','per_emp_salary',
                            'emp_bank_details','per_employee_pf_config',
                            'emp_payroll_addition','emp_payroll_deduction',
                            'attendance_or_leave_deduction_amount',
                            'payroll_configuration','loan_configuration')
    )
  );
CREATE POLICY rls_insert ON public.global_approval FOR INSERT TO authenticated
  WITH CHECK (
    firm_id = (select app.my_firm())
    AND (action_by = (select app.my_member_id()) OR (select app.is_admin()))
  );
CREATE POLICY rls_update ON public.global_approval FOR UPDATE TO authenticated
  USING (
    firm_id = (select app.my_firm())
    AND (action_by = (select app.my_member_id()) OR (select app.manages_any()))
  )
  WITH CHECK (
    firm_id = (select app.my_firm())
    AND ((select app.manages_any())
         OR (action_by = (select app.my_member_id()) AND status = 'Pending'))
  );
CREATE POLICY rls_delete ON public.global_approval FOR DELETE TO authenticated
  USING (
    firm_id = (select app.my_firm())
    AND (action_by = (select app.my_member_id()) OR (select app.manages_any()))
  );

-- ── appointment_access (no firm_id: scoped through the owner) ────────────────
DO $do$
DECLARE pol record;
BEGIN
  FOR pol IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename='appointment_access' LOOP
    EXECUTE format('DROP POLICY %I ON public.appointment_access', pol.policyname);
  END LOOP;
END
$do$;

CREATE POLICY rls_select ON public.appointment_access FOR SELECT TO authenticated
  USING ((select app.is_firm_member(owner_id)));
CREATE POLICY rls_insert ON public.appointment_access FOR INSERT TO authenticated
  WITH CHECK (
    (select app.is_firm_member(owner_id)) AND (select app.is_firm_member(access_given_to))
    AND (owner_id = (select app.my_member_id())
         OR (select app.can('can_create', ARRAY['calender_appointments'])))
  );
CREATE POLICY rls_update ON public.appointment_access FOR UPDATE TO authenticated
  USING (
    (select app.is_firm_member(owner_id))
    AND (owner_id = (select app.my_member_id())
         OR (select app.can('can_update', ARRAY['calender_appointments'])))
  )
  WITH CHECK (
    (select app.is_firm_member(owner_id)) AND (select app.is_firm_member(access_given_to))
  );
CREATE POLICY rls_delete ON public.appointment_access FOR DELETE TO authenticated
  USING (
    (select app.is_firm_member(owner_id))
    AND (owner_id = (select app.my_member_id())
         OR (select app.can('can_delete', ARRAY['calender_appointments'])))
  );

-- ── logs ─────────────────────────────────────────────────────────────────────
DO $do$
DECLARE pol record;
BEGIN
  FOR pol IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename='logs' LOOP
    EXECUTE format('DROP POLICY %I ON public.logs', pol.policyname);
  END LOOP;
END
$do$;
CREATE POLICY rls_select ON public.logs FOR SELECT TO authenticated
  USING (firm_id = (select app.my_firm()));
CREATE POLICY rls_insert ON public.logs FOR INSERT TO authenticated
  WITH CHECK (
    firm_id = (select app.my_firm())
    AND (user_id IS NULL OR user_id = (select app.my_member_id()) OR user_id = auth.uid())
  );

-- ── payment_history / support_tickets ────────────────────────────────────────
DO $do$
DECLARE pol record;
BEGIN
  FOR pol IN SELECT tablename, policyname FROM pg_policies
             WHERE schemaname='public' AND tablename IN ('payment_history','support_tickets') LOOP
    EXECUTE format('DROP POLICY %I ON public.%I', pol.policyname, pol.tablename);
  END LOOP;
END
$do$;

CREATE POLICY rls_select ON public.payment_history FOR SELECT TO authenticated
  USING (firm_id = (select app.my_firm()) AND (select app.is_admin()));
CREATE POLICY rls_insert ON public.payment_history FOR INSERT TO authenticated
  WITH CHECK (firm_id = (select app.my_firm()) AND (select app.is_admin()));
CREATE POLICY rls_update ON public.payment_history FOR UPDATE TO authenticated
  USING (firm_id = (select app.my_firm()) AND (select app.is_admin()))
  WITH CHECK (firm_id = (select app.my_firm()) AND (select app.is_admin()));

CREATE POLICY rls_select ON public.support_tickets FOR SELECT TO authenticated
  USING (firm_id = (select app.my_firm())
         AND ((select app.is_admin())
              OR user_id = (select app.my_member_id()) OR user_id = auth.uid()));
CREATE POLICY rls_insert ON public.support_tickets FOR INSERT TO authenticated
  WITH CHECK (firm_id = (select app.my_firm())
              AND (user_id = (select app.my_member_id()) OR user_id = auth.uid()));
CREATE POLICY rls_update ON public.support_tickets FOR UPDATE TO authenticated
  USING (firm_id = (select app.my_firm())
         AND ((select app.is_admin())
              OR user_id = (select app.my_member_id()) OR user_id = auth.uid()))
  WITH CHECK (firm_id = (select app.my_firm()));

-- ── notifications / profiles / last_notification_updated_at ──────────────────
DO $do$
DECLARE pol record;
BEGIN
  FOR pol IN SELECT tablename, policyname FROM pg_policies
             WHERE schemaname='public'
               AND tablename IN ('notifications','profiles','last_notification_updated_at') LOOP
    EXECUTE format('DROP POLICY %I ON public.%I', pol.policyname, pol.tablename);
  END LOOP;
END
$do$;

CREATE POLICY rls_select ON public.notifications FOR SELECT TO authenticated
  USING (auth.uid() = ANY (send_to) OR (select app.my_member_id()) = ANY (send_to));
CREATE POLICY rls_insert ON public.notifications FOR INSERT TO authenticated
  WITH CHECK ((select app.all_in_my_firm(send_to)));
CREATE POLICY rls_update ON public.notifications FOR UPDATE TO authenticated
  USING (auth.uid() = ANY (send_to) OR (select app.my_member_id()) = ANY (send_to))
  WITH CHECK (auth.uid() = ANY (send_to) OR (select app.my_member_id()) = ANY (send_to));
CREATE POLICY rls_delete ON public.notifications FOR DELETE TO authenticated
  USING (auth.uid() = ANY (send_to) OR (select app.my_member_id()) = ANY (send_to));

CREATE POLICY rls_own ON public.profiles FOR ALL TO authenticated
  USING (user_id = auth.uid()) WITH CHECK (user_id = auth.uid());

CREATE POLICY rls_own ON public.last_notification_updated_at FOR ALL TO authenticated
  USING (id = auth.uid()) WITH CHECK (id = auth.uid());
