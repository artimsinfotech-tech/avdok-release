-- Live Usage panel: the app watches the firm's tables over realtime and
-- re-reads public.firm_usage() when one changes. email_send_log was the one
-- table it could not watch, so a sent email didn't move the "Emails" bar until
-- the next manual refresh.
--
-- Realtime only delivers rows the signed-in user may SELECT, so admins get a
-- read policy on their own firm's log (non-admins still see nothing).
--
-- Rollback: supabase/rollback/20261207160000_email_log_realtime_down.sql

DROP POLICY IF EXISTS "Firm admins can view their email log" ON public.email_send_log;
CREATE POLICY "Firm admins can view their email log" ON public.email_send_log
  FOR SELECT TO authenticated
  USING (firm_id = (SELECT app.my_firm()) AND (SELECT app.is_admin()));

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'email_send_log'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.email_send_log;
  END IF;
END $$;
