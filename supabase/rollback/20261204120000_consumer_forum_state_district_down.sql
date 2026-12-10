-- Undo 20261204120000_consumer_forum_state_district.sql
-- Cases already saved keep their bench / sub_bench text; only the lists go.
DROP TABLE IF EXISTS public.consumer_forum_district;
DROP TABLE IF EXISTS public.consumer_forum_state;
