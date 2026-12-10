-- Migration: Update appointments table schema
-- Date: 2026-04-29
-- Description: Replace appointment_date_time with appointment_date, remove duration, add from_time and to_time

-- Step 1: Add new columns
ALTER TABLE appointments
ADD COLUMN appointment_date TIMESTAMPTZ;

ALTER TABLE appointments
ADD COLUMN from_time TIMESTAMPTZ;

ALTER TABLE appointments
ADD COLUMN to_time TIMESTAMPTZ;

-- Step 2: Migrate existing data
-- Copy appointment_date_time to appointment_date (preserving date part)
UPDATE appointments
SET appointment_date = appointment_date_time
WHERE appointment_date_time IS NOT NULL;

-- Step 3: Drop old columns
ALTER TABLE appointments
DROP COLUMN appointment_date_time;

ALTER TABLE appointments
DROP COLUMN duration;

-- Step 4: Add indexes for better query performance
CREATE INDEX IF NOT EXISTS idx_appointments_appointment_date ON appointments(appointment_date);
CREATE INDEX IF NOT EXISTS idx_appointments_from_time ON appointments(from_time);
CREATE INDEX IF NOT EXISTS idx_appointments_to_time ON appointments(to_time);

-- Note: After running this migration, you'll need to:
-- 1. Update Supabase table definitions in the dashboard
-- 2. Regenerate Drift database code: dart run build_runner build --delete-conflicting-outputs
-- 3. Test the application thoroughly to ensure all appointment features work correctly
