-- Locations (city benches) for DRT and DRAT, shown in the New Case form after
-- the tribunal is chosen. Parent is the DRT / DRAT row in tribunal_list.
-- Read-only reference data, fetched live from Supabase (not mirrored in Drift).
create table if not exists public.tribunal_location_list (
  id uuid primary key default gen_random_uuid(),
  created_at timestamptz not null default now(),
  location_name text not null,
  parent_id uuid not null references public.tribunal_list(id) on update cascade on delete cascade,
  updated_at timestamptz not null default now(),
  unique (parent_id, location_name)
);

create index if not exists tribunal_location_list_parent_idx
  on public.tribunal_location_list (parent_id);

create trigger set_updated_at
  before update on public.tribunal_location_list
  for each row execute function public.handle_updated_at();

alter table public.tribunal_location_list enable row level security;

create policy rls_select on public.tribunal_location_list
  for select to authenticated using (true);

insert into public.tribunal_location_list (parent_id, location_name)
select t.id, v.location_name
from (values
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Ahmedabad (DRT 1)'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Ahmedabad (DRT 2)'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Allahabad'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Aurangabad'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Bangalore (DRT 1)'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Bangalore (DRT 2)'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Chandigarh (DRT 1)'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Chandigarh (DRT 2)'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Chandigarh (DRT 3)'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Chennai (DRT 1)'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Chennai (DRT 2)'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Chennai (DRT 3)'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Coimbatore'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Cuttack'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Dehradun'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Delhi (DRT 1)'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Delhi (DRT 2)'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Delhi (DRT 3)'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Ernakulam (DRT 1)'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Ernakulam (DRT 2)'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Guwahati'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Hyderabad (DRT 1)'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Hyderabad (DRT 2)'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Jabalpur'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Jaipur'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Kolkata (DRT 1)'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Kolkata (DRT 2)'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Kolkata (DRT 3)'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Lucknow'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Madurai'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Mumbai (DRT 1)'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Mumbai (DRT 2)'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Mumbai (DRT 3)'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Nagpur'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Patna'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Pune'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Ranchi'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Siliguri'),
  ('DRT (Debts Recovery Tribunal)', 'Debts Recovery Tribunal Vishakhapatnam'),
  ('DRAT (Debts Recovery Appellate Tribunal)', 'Debt Recovery Appellate Tribunal - Allahabad'),
  ('DRAT (Debts Recovery Appellate Tribunal)', 'Debt Recovery Appellate Tribunal - Chennai'),
  ('DRAT (Debts Recovery Appellate Tribunal)', 'Debt Recovery Appellate Tribunal - Delhi'),
  ('DRAT (Debts Recovery Appellate Tribunal)', 'Debt Recovery Appellate Tribunal - Kolkata'),
  ('DRAT (Debts Recovery Appellate Tribunal)', 'Debt Recovery Appellate Tribunal - Mumbai')
) as v(tribunal_name, location_name)
join public.tribunal_list t on t.tribunal_name = v.tribunal_name
on conflict (parent_id, location_name) do nothing;

-- Which DRT / DRAT location the case is filed in (name, like tribunal / bench).
alter table public.cases add column if not exists tribunal_location text;
