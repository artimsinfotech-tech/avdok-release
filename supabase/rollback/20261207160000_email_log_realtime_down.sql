-- Rollback for 20261207160000_email_log_realtime.sql.
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'email_send_log'
  ) THEN
    ALTER PUBLICATION supabase_realtime DROP TABLE public.email_send_log;
  END IF;
END $$;
DROP POLICY IF EXISTS "Firm admins can view their email log" ON public.email_send_log;
