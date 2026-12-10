ALTER TABLE attendance_configuration
  ADD COLUMN IF NOT EXISTS deduct_on_absent BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS absent_deduction_type TEXT NOT NULL DEFAULT 'per_day_salary',
  ADD COLUMN IF NOT EXISTS absent_deduction_period TEXT NOT NULL DEFAULT 'monthly',
  ADD COLUMN IF NOT EXISTS absent_custom_deduction_amount NUMERIC;
