-- Dynamic, permission-driven RLS — step 1 of 4: helpers only.
--
-- Nothing here changes who can read or write which rows. It adds:
--   * app.* helper functions that mirror the Flutter permission logic in
--     lib/Global/functions/user_permission.dart exactly,
--   * indexes the helpers rely on,
--   * a guard trigger on public.users (privilege-escalation fields),
--   * SECURITY DEFINER fixes for triggers that write to other rows/tables
--     (they would start failing once RLS is real),
--   * public.email_in_use(): the cross-firm e-mail uniqueness check that
--     firm-scoped RLS on users would otherwise break.
--
-- Id spaces (important):
--   users.id        = "member id"; used by employee_id / applied_by_id /
--                     action_by / assigned_to columns.
--   users.user_id   = auth.uid(); used by permissions.emp_id (the app matches
--                     permissions.emp_id against Globals.userDetails.userId).

CREATE SCHEMA IF NOT EXISTS app;
REVOKE ALL ON SCHEMA app FROM PUBLIC, anon;
GRANT USAGE ON SCHEMA app TO authenticated, service_role;

CREATE INDEX IF NOT EXISTS users_user_id_idx ON public.users (user_id);
CREATE INDEX IF NOT EXISTS permissions_dsg_emp_idx
  ON public.permissions (dsg_id, emp_id);

-- ── Identity helpers ─────────────────────────────────────────────────────────

-- users.id of the caller (NULL if the caller has no live users row).
CREATE OR REPLACE FUNCTION app.my_member_id()
RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT u.id
  FROM public.users u
  WHERE u.user_id = auth.uid()
    AND COALESCE(u.row_deleted, false) = false
  ORDER BY u.created_at
  LIMIT 1
$$;

-- firm the caller belongs to (NULL while onboarding, before a firm exists).
CREATE OR REPLACE FUNCTION app.my_firm()
RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT u.firm_id
  FROM public.users u
  WHERE u.user_id = auth.uid()
    AND COALESCE(u.row_deleted, false) = false
  ORDER BY u.created_at
  LIMIT 1
$$;

-- Same rule as the app: admin / admin_advocate / no designation = full rights.
-- Requires a firm: an onboarding user (no firm yet) is not an admin of anything.
CREATE OR REPLACE FUNCTION app.is_admin()
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT COALESCE((
    SELECT u.firm_id IS NOT NULL
       AND (COALESCE(u.admin, false)
            OR COALESCE(u.admin_advocate, false)
            OR u.designation_id IS NULL)
    FROM public.users u
    WHERE u.user_id = auth.uid()
      AND COALESCE(u.row_deleted, false) = false
    ORDER BY u.created_at
    LIMIT 1
  ), false)
$$;

-- ── Permission resolution ────────────────────────────────────────────────────

-- p_action: one of manages_approval, can_view, can_view_all, can_create,
--           create_needs_approval, can_update, update_needs_approval,
--           can_delete, delete_needs_approval
-- p_tabs:   tab ids from tab_bar_values.dart that guard the table.
--
-- Resolution order (same as watchUserPermission): admin -> everything;
-- otherwise the employee-specific permissions row (emp_id = auth.uid())
-- REPLACES the designation row; with no employee row the designation row
-- (emp_id IS NULL) applies; no row at all -> nothing.
CREATE OR REPLACE FUNCTION app.can(p_action text, p_tabs text[])
RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  r   public.permissions%ROWTYPE;
  arr text[];
BEGIN
  IF app.is_admin() THEN
    RETURN true;
  END IF;

  SELECT p.* INTO r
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
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN false;
  END IF;

  arr := CASE p_action
    WHEN 'manages_approval'     THEN r.manages_approval
    WHEN 'can_view'             THEN r.can_view
    WHEN 'can_view_all'         THEN r.can_view_all
    WHEN 'can_create'           THEN r.can_create
    WHEN 'create_needs_approval' THEN r.create_needs_approval
    WHEN 'can_update'           THEN r.can_update
    WHEN 'update_needs_approval' THEN r.update_needs_approval
    WHEN 'can_delete'           THEN r.can_delete
    WHEN 'delete_needs_approval' THEN r.delete_needs_approval
    ELSE NULL
  END;

  RETURN COALESCE(arr && p_tabs, false);
END;
$$;

-- True when every id in p_ids is a member of the caller's firm, matching
-- either users.id or users.user_id (notifications.send_to holds both kinds).
CREATE OR REPLACE FUNCTION app.all_in_my_firm(p_ids uuid[])
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT app.my_firm() IS NOT NULL
     AND NOT EXISTS (
       SELECT 1
       FROM unnest(COALESCE(p_ids, '{}'::uuid[])) AS r(id)
       WHERE NOT EXISTS (
         SELECT 1 FROM public.users u
         WHERE u.firm_id = app.my_firm()
           AND (u.id = r.id OR u.user_id = r.id)
       )
     )
$$;

-- True when p_member_id (a users.id) belongs to the caller's firm.
CREATE OR REPLACE FUNCTION app.is_firm_member(p_member_id uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.users u
    WHERE u.id = p_member_id
      AND u.firm_id IS NOT NULL
      AND u.firm_id = app.my_firm()
  )
$$;

REVOKE ALL ON FUNCTION app.my_member_id()            FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION app.my_firm()                 FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION app.is_admin()                FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION app.can(text, text[])         FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION app.all_in_my_firm(uuid[])    FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION app.is_firm_member(uuid)      FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION app.my_member_id()         TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION app.my_firm()              TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION app.is_admin()             TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION app.can(text, text[])      TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION app.all_in_my_firm(uuid[]) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION app.is_firm_member(uuid)   TO authenticated, service_role;

-- ── Guard: users privilege-escalation fields ─────────────────────────────────
-- RLS cannot restrict individual columns, so a trigger does it. Trusted
-- server-side callers (service role, SECURITY DEFINER functions running as
-- postgres) are exempt, same convention as trg_firms_protect_system_fields.
-- Intentionally SECURITY INVOKER so current_user is the real caller role.
CREATE OR REPLACE FUNCTION public.trg_users_protect_fields()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  v_uid uuid := auth.uid();
BEGIN
  IF v_uid IS NULL OR current_user IN ('service_role', 'postgres', 'supabase_admin') THEN
    RETURN NEW;
  END IF;

  -- Moving a row between firms is only allowed for onboarding: the caller's
  -- own firm-less row joining a firm they own.
  IF NEW.firm_id IS DISTINCT FROM OLD.firm_id THEN
    IF NOT (
      OLD.firm_id IS NULL
      AND OLD.user_id = v_uid
      AND EXISTS (
        SELECT 1 FROM public.firms f
        WHERE f.id = NEW.firm_id AND f.owner_id = v_uid
      )
    ) THEN
      RAISE EXCEPTION 'firm_id cannot be changed directly.'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  -- Firm admin editing a member of their own firm: everything else is fine
  -- (promoting an employee sets user_id, terminating clears it, etc.).
  IF app.is_admin() AND OLD.firm_id IS NOT NULL AND OLD.firm_id = app.my_firm() THEN
    RETURN NEW;
  END IF;

  -- Everyone else may only touch their own row, and not the privileged fields.
  IF OLD.user_id IS DISTINCT FROM v_uid THEN
    RAISE EXCEPTION 'You can only edit your own profile.' USING ERRCODE = '42501';
  END IF;

  IF NEW.admin IS DISTINCT FROM OLD.admin
     OR NEW.admin_advocate IS DISTINCT FROM OLD.admin_advocate
     OR NEW."user" IS DISTINCT FROM OLD."user"
     OR NEW.user_id IS DISTINCT FROM OLD.user_id
     OR NEW.terminated IS DISTINCT FROM OLD.terminated
     OR NEW.terminated_at IS DISTINCT FROM OLD.terminated_at
     OR NEW.last_working_date IS DISTINCT FROM OLD.last_working_date
     OR NEW.row_deleted IS DISTINCT FROM OLD.row_deleted
     -- A firm-less onboarding user may pick their first designation.
     OR (NEW.designation_id IS DISTINCT FROM OLD.designation_id
         AND OLD.firm_id IS NOT NULL)
  THEN
    RAISE EXCEPTION 'Not allowed to change privileged user fields.'
      USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS users_protect_fields ON public.users;
CREATE TRIGGER users_protect_fields
  BEFORE UPDATE ON public.users
  FOR EACH ROW EXECUTE FUNCTION public.trg_users_protect_fields();

-- ── Triggers that act across rows/tables: run as owner, not as the caller ────
-- Without this they silently do the wrong thing once RLS hides rows from the
-- calling user (firm storage totals, invoice receipt sums, duplicate numbers,
-- duplicate FCM-token cleanup).
ALTER FUNCTION public.recompute_firms_used_storage(uuid)
  SECURITY DEFINER SET search_path = public, pg_temp;
ALTER FUNCTION public.trg_recompute_firms_used_storage()
  SECURITY DEFINER SET search_path = public, pg_temp;
ALTER FUNCTION public.update_invoice_receipt_amount_fn()
  SECURITY DEFINER SET search_path = public, pg_temp;
ALTER FUNCTION public.set_expence_number_on_expenses_insert()
  SECURITY DEFINER SET search_path = public, pg_temp;
ALTER FUNCTION public.set_payment_number_on_receipt_payment_insert()
  SECURITY DEFINER SET search_path = public, pg_temp;
ALTER FUNCTION public.invoice_set_invoice_number_trg_fn()
  SECURITY DEFINER SET search_path = public, pg_temp;
ALTER FUNCTION public.check_duplicate_fcm_token()
  SECURITY DEFINER SET search_path = public, pg_temp;

-- Not meant to be called directly by clients (trigger helpers).
REVOKE ALL ON FUNCTION public.recompute_firms_used_storage(uuid)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.generate_invoice_number_for_firm(uuid, date)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.generate_invoice_number_for_firm(uuid, date)
  TO authenticated, service_role;

-- ── E-mail uniqueness check (cross-firm, returns only a boolean) ─────────────
CREATE OR REPLACE FUNCTION public.email_in_use(p_email text)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.users u
    WHERE lower(u.email) = lower(btrim(p_email))
      AND u."user" = true
  )
$$;
REVOKE ALL ON FUNCTION public.email_in_use(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.email_in_use(text) TO authenticated, service_role;
