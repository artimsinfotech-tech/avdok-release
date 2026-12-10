-- Simplify attendance_configuration: remove per-employee & explicit time columns.
-- Check-in/check-out times now come from working_days; only enable flags remain.
ALTER TABLE attendance_configuration
  DROP COLUMN IF EXISTS checkin_time_global,
  DROP COLUMN IF EXISTS checkout_time_global,
  DROP COLUMN IF EXISTS office_hours_type,
  DROP COLUMN IF EXISTS per_employee,
  ADD COLUMN IF NOT EXISTS checkin_grace_minutes INTEGER NOT NULL DEFAULT 0;
