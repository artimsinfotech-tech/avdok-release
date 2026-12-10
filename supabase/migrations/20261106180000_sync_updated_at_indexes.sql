-- Incremental sync pulls `where firm_id = ? and updated_at >= ?` on every
-- table the app mirrors locally. Without a matching index each of those
-- queries scans the whole table once the data grows. Additive and safe to
-- re-run.

create index if not exists appointments_firm_updated_idx on public.appointments (firm_id, updated_at);
create index if not exists assigned_task_firm_updated_idx on public.assigned_task (firm_id, updated_at);
create index if not exists attendance_firm_updated_idx on public.attendance (firm_id, updated_at);
create index if not exists attendance_configuration_firm_updated_idx on public.attendance_configuration (firm_id, updated_at);
create index if not exists cases_firm_updated_idx on public.cases (firm_id, updated_at);
create index if not exists clients_firm_updated_idx on public.clients (firm_id, updated_at);
create index if not exists designation_firm_updated_idx on public.designation (firm_id, updated_at);
create index if not exists emp_bank_details_firm_updated_idx on public.emp_bank_details (firm_id, updated_at);
create index if not exists emp_payroll_addition_firm_updated_idx on public.emp_payroll_addition (firm_id, updated_at);
create index if not exists emp_payroll_deduction_firm_updated_idx on public.emp_payroll_deduction (firm_id, updated_at);
create index if not exists expenses_firm_updated_idx on public.expenses (firm_id, updated_at);
create index if not exists file_manager_firm_updated_idx on public.file_manager (firm_id, updated_at);
create index if not exists global_approval_firm_updated_idx on public.global_approval (firm_id, updated_at);
create index if not exists gst_firm_updated_idx on public.gst (firm_id, updated_at);
create index if not exists hearing_date_firm_updated_idx on public.hearing_date (firm_id, updated_at);
create index if not exists holiday_list_firm_updated_idx on public.holiday_list (firm_id, updated_at);
create index if not exists invoice_firm_updated_idx on public.invoice (firm_id, updated_at);
create index if not exists invoice_settings_firm_updated_idx on public.invoice_settings (firm_id, updated_at);
create index if not exists leave_package_firm_updated_idx on public.leave_package (firm_id, updated_at);
create index if not exists leave_type_firm_updated_idx on public.leave_type (firm_id, updated_at);
create index if not exists leaves_firm_updated_idx on public.leaves (firm_id, updated_at);
create index if not exists loan_firm_updated_idx on public.loan (firm_id, updated_at);
create index if not exists loan_configuration_firm_updated_idx on public.loan_configuration (firm_id, updated_at);
create index if not exists payroll_configuration_firm_updated_idx on public.payroll_configuration (firm_id, updated_at);
create index if not exists payslip_list_firm_updated_idx on public.payslip_list (firm_id, updated_at);
create index if not exists per_emp_salary_firm_updated_idx on public.per_emp_salary (firm_id, updated_at);
create index if not exists per_employee_pf_config_firm_updated_idx on public.per_employee_pf_config (firm_id, updated_at);
create index if not exists permissions_firm_updated_idx on public.permissions (firm_id, updated_at);
create index if not exists receipt_payment_firm_updated_idx on public.receipt_payment (firm_id, updated_at);
create index if not exists recurring_expense_header_firm_updated_idx on public.recurring_expense_header (firm_id, updated_at);
create index if not exists services_firm_updated_idx on public.services (firm_id, updated_at);
create index if not exists tasks_firm_updated_idx on public.tasks (firm_id, updated_at);
create index if not exists users_firm_updated_idx on public.users (firm_id, updated_at);

-- District is a shared reference table without firm_id.
create index if not exists district_updated_idx on public.district (updated_at);
