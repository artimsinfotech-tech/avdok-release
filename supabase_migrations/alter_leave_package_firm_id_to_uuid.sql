-- Migration: Change leave_package.firm_id from text to uuid with foreign key
-- Date: 2026-08-07

-- Step 1: Add a temporary uuid column
ALTER TABLE leave_package ADD COLUMN firm_id_uuid uuid;

-- Step 2: Copy data from text column to uuid column (if data exists and is valid uuid)
UPDATE leave_package 
SET firm_id_uuid = firm_id::uuid 
WHERE firm_id IS NOT NULL AND firm_id ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';

-- Step 3: Drop the old text column
ALTER TABLE leave_package DROP COLUMN firm_id;

-- Step 4: Rename the new uuid column to firm_id
ALTER TABLE leave_package RENAME COLUMN firm_id_uuid TO firm_id;

-- Step 5: Add foreign key constraint
ALTER TABLE leave_package 
ADD CONSTRAINT leave_package_firm_id_fkey 
FOREIGN KEY (firm_id) 
REFERENCES firms(id) 
ON DELETE CASCADE;

-- Step 6: Create index on firm_id for better query performance
CREATE INDEX IF NOT EXISTS idx_leave_package_firm_id ON leave_package(firm_id);

-- Step 7: Add comment
COMMENT ON COLUMN leave_package.firm_id IS 'Foreign key reference to firms.id';
