-- Case limits: Plus 750 -> 1,500 and Pro 3,000 -> 4,000 (Ultra and UltraMax
-- are unlimited, see 20261208120000). Only a row each, so no cost impact.
--
-- Rollback: supabase/rollback/20261208140000_plus_pro_case_limits_down.sql

UPDATE public.subscriptions SET max_cases = 1500 WHERE subscription_name = 'Plus';
UPDATE public.subscriptions SET max_cases = 4000 WHERE subscription_name = 'Pro';
