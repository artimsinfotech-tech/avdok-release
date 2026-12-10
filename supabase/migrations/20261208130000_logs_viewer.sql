-- Support for Settings -> Logs (admins): fast newest-first paging and the
-- filter choices.
--
-- 1. logs_firm_created_idx: the viewer reads one firm's logs newest first, 20
--    at a time, with (created_at, id) as the keyset cursor. Before this the
--    only index was the primary key, so every page scanned the whole table.
--
-- 2. log_filter_options(p_from): the distinct sections (table_name), actions,
--    sources and statuses this firm has logged since p_from, so the filter
--    lists are built from real data instead of a hard-coded list. SECURITY
--    INVOKER: the logs RLS policy limits it to the caller's own firm.
--
-- logs is already in the supabase_realtime publication and its SELECT policy
-- is firm-wide, which is what the live list relies on. How far back an admin
-- can look is the plan's max_days_log: the nightly cleanup cron deletes older
-- rows, and the app limits the date picker to the same window.
--
-- Rollback: supabase/rollback/20261208130000_logs_viewer_down.sql

CREATE INDEX IF NOT EXISTS logs_firm_created_idx
  ON public.logs (firm_id, created_at DESC, id DESC);

CREATE OR REPLACE FUNCTION public.log_filter_options(p_from timestamptz DEFAULT NULL)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path TO 'public', 'pg_temp'
AS $$
  SELECT jsonb_build_object(
    'tables',   COALESCE(jsonb_agg(DISTINCT table_name) FILTER (WHERE table_name IS NOT NULL), '[]'::jsonb),
    'actions',  COALESCE(jsonb_agg(DISTINCT action)     FILTER (WHERE action     IS NOT NULL), '[]'::jsonb),
    'sources',  COALESCE(jsonb_agg(DISTINCT source)     FILTER (WHERE source     IS NOT NULL), '[]'::jsonb),
    'statuses', COALESCE(jsonb_agg(DISTINCT status)     FILTER (WHERE status     IS NOT NULL), '[]'::jsonb)
  )
  FROM public.logs
  WHERE p_from IS NULL OR created_at >= p_from
$$;

REVOKE ALL ON FUNCTION public.log_filter_options(timestamptz) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.log_filter_options(timestamptz) TO authenticated;
