-- One cheap call that tells the app which synced tables have anything new, so
-- an incremental sync can skip the (usually ~30) tables with no changes
-- instead of querying every one of them.
--
-- SECURITY INVOKER on purpose: the checks run under the caller's RLS, exactly
-- like the table queries the app would otherwise make, so this can never show
-- more than the app could already read. It uses the (firm_id, updated_at)
-- indexes added in 20261106180000_sync_updated_at_indexes.sql.
--
-- Same predicate as the client: updated_at >= p_since. Tables whose sync is
-- not a plain firm_id + updated_at pull (appointments, appointment_access,
-- attendance/loan/payroll configuration) are deliberately NOT listed here;
-- the app always syncs those.

create or replace function public.changed_sync_tables(p_firm_id uuid, p_since timestamptz)
returns text[]
language sql
stable
security invoker
set search_path = public, pg_temp
as $$
  select coalesce(array_remove(array[
    case when exists (select 1 from designation            where (firm_id = p_firm_id or show_to_all = true) and updated_at >= p_since) then 'designation' end,
    case when exists (select 1 from users                  where firm_id = p_firm_id and updated_at >= p_since) then 'users' end,
    case when exists (select 1 from district               where updated_at >= p_since) then 'district' end,
    case when exists (select 1 from cases                  where firm_id = p_firm_id and updated_at >= p_since) then 'cases' end,
    case when exists (select 1 from hearing_date           where firm_id = p_firm_id and updated_at >= p_since) then 'hearing_date' end,
    case when exists (select 1 from tasks                  where firm_id = p_firm_id and updated_at >= p_since) then 'tasks' end,
    case when exists (select 1 from assigned_task          where firm_id = p_firm_id and updated_at >= p_since) then 'assigned_task' end,
    case when exists (select 1 from clients                where firm_id = p_firm_id and updated_at >= p_since) then 'clients' end,
    case when exists (select 1 from permissions            where firm_id = p_firm_id and updated_at >= p_since) then 'permissions' end,
    case when exists (select 1 from global_approval        where firm_id = p_firm_id and updated_at >= p_since) then 'global_approval' end,
    case when exists (select 1 from services               where firm_id = p_firm_id and updated_at >= p_since) then 'services' end,
    case when exists (select 1 from recurring_expense_header where firm_id = p_firm_id and updated_at >= p_since) then 'recurring_expense_header' end,
    case when exists (select 1 from expenses               where firm_id = p_firm_id and updated_at >= p_since) then 'expenses' end,
    case when exists (select 1 from invoice                where firm_id = p_firm_id and updated_at >= p_since) then 'invoice' end,
    case when exists (select 1 from invoice_settings       where firm_id = p_firm_id and updated_at >= p_since) then 'invoice_settings' end,
    case when exists (select 1 from receipt_payment        where firm_id = p_firm_id and updated_at >= p_since) then 'receipt_payment' end,
    case when exists (select 1 from file_manager           where firm_id = p_firm_id and updated_at >= p_since) then 'file_manager' end,
    case when exists (select 1 from attendance             where firm_id = p_firm_id and updated_at >= p_since) then 'attendance' end,
    case when exists (select 1 from loan                   where firm_id = p_firm_id and updated_at >= p_since) then 'loan' end,
    case when exists (select 1 from leaves                 where firm_id = p_firm_id and updated_at >= p_since) then 'leaves' end,
    case when exists (select 1 from leave_type             where firm_id = p_firm_id and updated_at >= p_since) then 'leave_type' end,
    case when exists (select 1 from leave_package          where firm_id = p_firm_id and updated_at >= p_since) then 'leave_package' end,
    case when exists (select 1 from holiday_list           where firm_id = p_firm_id and updated_at >= p_since) then 'holiday_list' end,
    case when exists (select 1 from gst                    where (firm_id = p_firm_id or apply_to_all = true) and updated_at >= p_since) then 'gst' end,
    case when exists (select 1 from per_emp_salary         where firm_id = p_firm_id and updated_at >= p_since) then 'per_emp_salary' end,
    case when exists (select 1 from emp_bank_details       where firm_id = p_firm_id and updated_at >= p_since) then 'emp_bank_details' end,
    case when exists (select 1 from per_employee_pf_config where firm_id = p_firm_id and updated_at >= p_since) then 'per_employee_pf_config' end,
    case when exists (select 1 from payslip_list           where firm_id = p_firm_id and updated_at >= p_since) then 'payslip_list' end,
    case when exists (select 1 from emp_payroll_addition   where firm_id = p_firm_id and updated_at >= p_since) then 'emp_payroll_addition' end,
    case when exists (select 1 from emp_payroll_deduction  where firm_id = p_firm_id and updated_at >= p_since) then 'emp_payroll_deduction' end
  ], null), '{}'::text[]);
$$;

revoke all on function public.changed_sync_tables(uuid, timestamptz) from public, anon;
grant execute on function public.changed_sync_tables(uuid, timestamptz) to authenticated;
