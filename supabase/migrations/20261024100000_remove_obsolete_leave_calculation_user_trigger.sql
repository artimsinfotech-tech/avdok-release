-- leave_calculations was removed; its insert trigger still blocks employee creation.
DROP TRIGGER IF EXISTS trg_create_leave_calculation_on_user_insert ON public.users;
DROP FUNCTION IF EXISTS public.fn_create_leave_calculation_on_user_insert();
