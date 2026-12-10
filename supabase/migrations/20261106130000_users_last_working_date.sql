-- Last day an employee actually worked, captured when they are terminated
-- with "Generate & Settle". Final-month payroll is generated up to this date.
-- Null for employees who are active or were terminated without settling.
ALTER TABLE public.users
  ADD COLUMN IF NOT EXISTS last_working_date date;
