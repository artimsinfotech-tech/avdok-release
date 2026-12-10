alter table public.firms
  add column if not exists email text,
  add column if not exists website text;
