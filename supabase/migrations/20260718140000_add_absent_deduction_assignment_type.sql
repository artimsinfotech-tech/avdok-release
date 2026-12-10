ALTER TABLE attendance_configuration
  ADD COLUMN IF NOT EXISTS absent_deduction_assignment_type TEXT NOT NULL DEFAULT 'all';
