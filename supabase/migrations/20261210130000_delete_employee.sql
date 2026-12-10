-- Delete Employee (Employees → a terminated user, or an employee who is not
-- a user → Delete Employee).
--
-- An employee can only be deleted when nothing live is attached to them.
-- employee_delete_blockers lists, per section, what still is (Cases, Tasks,
-- Leaves, Loans, Payroll ...); the app shows that list and asks the admin to
-- clear those sections first. When the list is empty, the delete_employee
-- edge function (admin password re-check) removes the stored files and calls
-- employee_delete_finalize.
--
-- The delete is a soft delete of the users row (row_deleted = true, personal
-- data scrubbed) like every other delete in the app, so other devices drop
-- the employee through normal sync; the nightly cleanup removes the row for
-- good after 30 days. Rows that would stop that final removal (bank details
-- and tombstones in tables whose foreign key to users is NO ACTION) are
-- removed here.

-- ── What still holds the employee, by section (live rows only) ─────────────
create or replace function app.employee_delete_blockers(p_employee uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v jsonb := '[]'::jsonb;
  n int;
  e text := p_employee::text;
begin
  select count(*) into n from public.cases
   where coalesce(row_deleted, false) = false
     and (applicant_advocate_id = p_employee
          or respondent_advocate_id = p_employee);
  if n > 0 then v := v || jsonb_build_object('section', 'Cases', 'count', n); end if;

  select count(*) into n from public.hearing_date
   where coalesce(row_deleted, false) = false and assigned_to = p_employee;
  if n > 0 then v := v || jsonb_build_object('section', 'Hearings', 'count', n); end if;

  select (select count(*) from public.assigned_task
           where coalesce(row_deleted, false) = false
             and assigned_to = p_employee)
       + (select count(*) from public.tasks
           where coalesce(row_deleted, false) = false
             and task_created_by = p_employee)
    into n;
  if n > 0 then v := v || jsonb_build_object('section', 'Tasks', 'count', n); end if;

  select (select count(*) from public.appointments
           where coalesce(row_deleted, false) = false
             and (created_by = p_employee or appointment_for = p_employee))
       + (select count(*) from public.appointment_access
           where coalesce(row_deleted, false) = false
             and (owner_id = p_employee or access_given_to = p_employee))
    into n;
  if n > 0 then v := v || jsonb_build_object('section', 'Appointments', 'count', n); end if;

  select count(*) into n from public.attendance
   where coalesce(row_deleted, false) = false and employee_id = p_employee;
  if n > 0 then v := v || jsonb_build_object('section', 'Attendance', 'count', n); end if;

  select count(*) into n from public.leaves
   where coalesce(row_deleted, false) = false and applied_by_id = p_employee;
  if n > 0 then v := v || jsonb_build_object('section', 'Leaves', 'count', n); end if;

  select count(*) into n from public.loan
   where coalesce(row_deleted, false) = false and employee_id = p_employee;
  if n > 0 then v := v || jsonb_build_object('section', 'Loans', 'count', n); end if;

  select (select count(*) from public.per_emp_salary
           where coalesce(row_deleted, false) = false
             and employee_id = p_employee)
       + (select count(*) from public.per_employee_pf_config
           where coalesce(row_deleted, false) = false
             and employee_id = p_employee)
       + (select count(*) from public.payslip_list
           where coalesce(row_deleted, false) = false
             and employee_id = p_employee)
       + (select count(*) from public.emp_payroll_addition
           where coalesce(row_deleted, false) = false
             and employee_id = p_employee)
       + (select count(*) from public.emp_payroll_deduction
           where coalesce(row_deleted, false) = false
             and employee_id = p_employee)
       + (select count(*) from public.attendance_or_leave_deduction_amount
           where coalesce(row_deleted, false) = false
             and employee_id = p_employee)
    into n;
  if n > 0 then v := v || jsonb_build_object('section', 'Payroll', 'count', n); end if;

  select count(*) into n from public.global_approval
   where coalesce(row_deleted, false) = false
     and (action_by = p_employee or approved_by = p_employee
          or denied_by = p_employee);
  if n > 0 then v := v || jsonb_build_object('section', 'Approvals', 'count', n); end if;

  select (select count(*) from public.leave_package
           where coalesce(row_deleted, false) = false
             and e = any(coalesce(custom_assigned_to, '{}'::text[])))
       + (select count(*) from public.attendance_configuration
           where coalesce(row_deleted, false) = false
             and (p_employee = any(coalesce(custom_users_for_otp, '{}'::uuid[]))
                  or p_employee = any(coalesce(eligable_user_for_field, '{}'::uuid[]))
                  or coalesce(absent_deduction_custom_assigned_to, '[]'::jsonb)::text
                       like '%' || e || '%'))
    into n;
  if n > 0 then
    v := v || jsonb_build_object('section', 'Attendance & leave settings', 'count', n);
  end if;

  return v;
end;
$$;

revoke all on function app.employee_delete_blockers(uuid) from public, anon, authenticated;
grant execute on function app.employee_delete_blockers(uuid) to service_role;

-- ── The same list for the app (admins of the employee's firm only) ─────────
create or replace function public.employee_delete_blockers(p_employee_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or not app.is_admin() then
    raise exception 'Only an admin can delete an employee.' using errcode = '42501';
  end if;
  if not exists (
    select 1 from public.users u
     where u.id = p_employee_id
       and u.firm_id = app.my_firm()
       and coalesce(u.row_deleted, false) = false
  ) then
    raise exception 'Employee not found.' using errcode = 'P0002';
  end if;
  return app.employee_delete_blockers(p_employee_id);
end;
$$;

revoke all on function public.employee_delete_blockers(uuid) from public, anon;
grant execute on function public.employee_delete_blockers(uuid) to authenticated;

-- ── The delete itself (called by the delete_employee edge function) ─────────
create or replace function public.employee_delete_finalize(p_employee uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  if jsonb_array_length(app.employee_delete_blockers(p_employee)) > 0 then
    raise exception 'employee still has data' using errcode = 'P0001';
  end if;

  -- Personal rows go with the employee. Bank details and the tombstones of
  -- NO ACTION tables would otherwise stop the nightly removal of the user row.
  delete from public.emp_bank_details where employee_id = p_employee;
  delete from public.attendance where employee_id = p_employee;
  delete from public.per_emp_salary where employee_id = p_employee;
  delete from public.per_employee_pf_config where employee_id = p_employee;
  delete from public.payslip_list where employee_id = p_employee;
  delete from public.appointments where appointment_for = p_employee;
  delete from public.global_approval
   where action_by = p_employee or approved_by = p_employee
      or denied_by = p_employee;

  -- Employee-specific permission rows (no foreign key): soft delete so other
  -- devices drop them.
  update public.permissions
     set row_deleted = true, updated_at = now()
   where emp_id = p_employee and coalesce(row_deleted, false) = false;

  update public.users
     set name = 'Deleted employee',
         email = null,
         phone_number = null,
         emargency_phone_number = null,
         emargency_relation = null,
         dob = null,
         gender = null,
         landmark = null,
         city = null,
         state = null,
         pincode = null,
         enrolement_number = null,
         enrolement_file_path = null,
         enrolement_file_path_size = 0,
         adhar_number = null,
         adhar_file_path = null,
         adhar_file_path_size = 0,
         user_image = null,
         user_image_size = 0,
         pin = null,
         email_verified_for_emp = false,
         terminated = true,
         user_id = null,
         row_deleted = true,
         updated_at = now()
   where id = p_employee;
  return found;
end;
$$;

revoke all on function public.employee_delete_finalize(uuid) from public, anon, authenticated;
grant execute on function public.employee_delete_finalize(uuid) to service_role;

-- Same list for the edge function (service role only; it has already
-- checked the caller).
create or replace function public.employee_delete_blockers_service(p_employee uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$ select app.employee_delete_blockers(p_employee) $$;

revoke all on function public.employee_delete_blockers_service(uuid) from public, anon, authenticated;
grant execute on function public.employee_delete_blockers_service(uuid) to service_role;
