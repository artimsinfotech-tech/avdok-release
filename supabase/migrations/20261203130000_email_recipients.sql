-- Last address an email was sent to, per firm and recipient scope, so the
-- "Send via Email" dialog (invoices, reports) can autofill it on any device.
--
-- scope values written by the app (lib/Global/functions/email_recipient_memory.dart):
--   client:<client id>     invoices, client ledger, single-client sale analysis
--   employee:<user id>     leave / attendance reports
--   reports                firm-level reports (P&L, cash flow, expense, GST …)
--
-- Read and written directly by the app (not through the Drift sync), since
-- sending an email needs a connection anyway.

create table if not exists public.email_recipients (
  firm_id    uuid        not null references public.firms (id) on delete cascade,
  scope      text        not null check (char_length(scope) between 1 and 200),
  email      text        not null check (char_length(email) between 3 and 320),
  updated_by uuid                 default auth.uid(),
  updated_at timestamptz not null default now(),
  primary key (firm_id, scope)
);

comment on table public.email_recipients is
  'Last email address used per firm + recipient scope (client:<id>, employee:<id>, reports). Autofills the send-email dialog.';

create or replace function public.email_recipients_touch()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  new.updated_at := now();
  new.updated_by := auth.uid();
  return new;
end;
$$;

drop trigger if exists email_recipients_touch on public.email_recipients;
create trigger email_recipients_touch
  before insert or update on public.email_recipients
  for each row execute function public.email_recipients_touch();

alter table public.email_recipients enable row level security;

drop policy if exists rls_select on public.email_recipients;
create policy rls_select on public.email_recipients
  for select to authenticated
  using (firm_id = (select app.my_firm()));

drop policy if exists rls_insert on public.email_recipients;
create policy rls_insert on public.email_recipients
  for insert to authenticated
  with check (firm_id = (select app.my_firm()));

drop policy if exists rls_update on public.email_recipients;
create policy rls_update on public.email_recipients
  for update to authenticated
  using (firm_id = (select app.my_firm()))
  with check (firm_id = (select app.my_firm()));

drop policy if exists rls_delete on public.email_recipients;
create policy rls_delete on public.email_recipients
  for delete to authenticated
  using (firm_id = (select app.my_firm()));

revoke all on public.email_recipients from anon;
grant select, insert, update, delete on public.email_recipients to authenticated;
