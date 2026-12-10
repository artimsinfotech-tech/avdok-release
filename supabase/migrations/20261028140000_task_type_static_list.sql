-- Task types are now a static list in the app. tasks.task_type_id (uuid FK)
-- is replaced by tasks.task_type (text) and the task_type table is removed.

begin;

alter table public.tasks add column if not exists task_type text;

update public.tasks t
set task_type = tt.task_type_name
from public.task_type tt
where tt.id = t.task_type_id
  and t.task_type is null;

alter table public.tasks drop column if exists task_type_id;

drop table if exists public.task_type;

commit;
