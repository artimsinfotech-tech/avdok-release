-- Migration: Change services amount column type to double precision
-- Date: 2026-05-20
-- Description: Updates the type of the amount field in public.services to double precision

ALTER TABLE public.services ALTER COLUMN amount TYPE DOUBLE PRECISION;
