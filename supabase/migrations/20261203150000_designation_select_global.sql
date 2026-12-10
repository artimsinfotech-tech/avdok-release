-- The global "Admin" designation has firm_id NULL and show_to_all = true. The
-- RLS rewrite limited designation reads to the caller's own firm, which hid it
-- from every client: it never synced, so "Reports To" (new designation form),
-- reports and other designation lists could not show Admin.
-- Allow reading rows flagged show_to_all as well. Writes stay firm-admin only.
DROP POLICY IF EXISTS rls_select ON public.designation;
CREATE POLICY rls_select ON public.designation FOR SELECT TO authenticated
  USING (show_to_all IS TRUE OR firm_id = (select app.my_firm()));

-- Bump the global rows so devices syncing incrementally (updated_at >= last
-- sync) pull Admin once; without this only fresh installs would receive it.
UPDATE public.designation SET updated_at = now() WHERE show_to_all IS TRUE;
