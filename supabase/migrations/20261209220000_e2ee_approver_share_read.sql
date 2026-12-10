-- Approvers (Login Approval permission) may read the shares of the members
-- they may approve. The app writes a share with "insert ... on conflict do
-- nothing" (approving twice is harmless), and Postgres requires the new row
-- to be visible to the writer for that. A share is sealed to the member's
-- own key: reading it reveals nothing.
drop policy if exists e2ee_key_shares_read on public.e2ee_key_shares;
create policy e2ee_key_shares_read on public.e2ee_key_shares
  for select
  using (
    user_id = auth.uid()
    or (firm_id = (select app.my_firm()) and (select app.is_admin()))
    or (firm_id = (select app.my_firm())
        and app.e2ee_can_approve(auth.uid(), user_id))
  );
