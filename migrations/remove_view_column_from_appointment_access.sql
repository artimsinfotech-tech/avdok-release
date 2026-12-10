-- Migration: Remove view column from appointment_access table
-- Date: 2026-05-01
-- Description: Drop the view column as access is now granted without specific permission types

-- Drop the view column from appointment_access table
ALTER TABLE appointment_access
DROP COLUMN IF EXISTS view;

-- Note: After running this migration, you'll need to:
-- 1. Regenerate Drift database code: dart run build_runner build --delete-conflicting-outputs
-- 2. Test the application thoroughly to ensure appointment access features work correctly
