-- Ultra and UltraMax get unlimited cases (max_cases = 0 means no limit, like
-- the other limits). A case is one small row; the costly limits (storage,
-- emails, users) stay in place.
--
-- Rollback: supabase/rollback/20261208120000_unlimited_cases_ultra_down.sql

UPDATE public.subscriptions SET max_cases = 0
WHERE subscription_name IN ('Ultra', 'UltraMax');
