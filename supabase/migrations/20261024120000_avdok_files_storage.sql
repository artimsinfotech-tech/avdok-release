-- Private bucket for every user/firm upload (profile photos, firm logos,
-- invoice signatures, case documents, expense receipts, file manager).
-- Replaces the former external object store: the app now reads and writes
-- through Supabase Storage with the signed-in user's session.
insert into storage.buckets (id, name, public)
values ('avdok-files', 'avdok-files', false)
on conflict (id) do update set public = false;

-- The previous "All 1zo3d_*" policies let the PUBLIC role (including
-- unauthenticated visitors) select, insert, update and delete every object in
-- every bucket. Remove them; public buckets are still served without policies
-- and server functions use the service role.
drop policy if exists "All 1zo3d_0" on storage.objects;
drop policy if exists "All 1zo3d_1" on storage.objects;
drop policy if exists "All 1zo3d_2" on storage.objects;
drop policy if exists "All 1zo3d_3" on storage.objects;

drop policy if exists "avdok-files read" on storage.objects;
drop policy if exists "avdok-files insert" on storage.objects;
drop policy if exists "avdok-files update" on storage.objects;
drop policy if exists "avdok-files delete" on storage.objects;

create policy "avdok-files read" on storage.objects
  for select to authenticated
  using (bucket_id = 'avdok-files');

create policy "avdok-files insert" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'avdok-files');

create policy "avdok-files update" on storage.objects
  for update to authenticated
  using (bucket_id = 'avdok-files')
  with check (bucket_id = 'avdok-files');

create policy "avdok-files delete" on storage.objects
  for delete to authenticated
  using (bucket_id = 'avdok-files');
