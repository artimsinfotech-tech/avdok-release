-- End-to-end encryption, part 1: key management. See docs/e2ee/DESIGN.md.
--
-- Purely additive: new tables, two new firms columns with defaults, a few
-- functions. Nothing existing reads or changes behaviour until a firm's
-- e2ee_state leaves 'off'.
--
-- The server only ever stores keys in wrapped form:
--   e2ee_user_keys.wrapped_private_key  sealed by the user's data passphrase
--   e2ee_key_shares.sealed_key          firm key sealed to one member's public key
--   e2ee_recovery.wrapped_key           firm key wrapped by the firm's recovery key

-- ── Firm state ──────────────────────────────────────────────────────────

alter table public.firms
  add column if not exists e2ee_state text not null default 'off',
  add column if not exists e2ee_key_version integer;

do $$ begin
  alter table public.firms
    add constraint firms_e2ee_state_check
    check (e2ee_state in ('off', 'migrating', 'on'));
exception when duplicate_object then null; end $$;

-- e2ee_state / e2ee_key_version change only through the functions below.
-- A firm row written back from a stale app cache keeps the stored values
-- instead of failing the whole save.
create or replace function public.e2ee_firms_guard()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if coalesce(current_setting('avdok.e2ee_internal', true), '') <> 'on' then
    new.e2ee_state := old.e2ee_state;
    new.e2ee_key_version := old.e2ee_key_version;
  end if;
  return new;
end;
$$;

drop trigger if exists e2ee_firms_guard_bu on public.firms;
create trigger e2ee_firms_guard_bu
  before update on public.firms
  for each row execute function public.e2ee_firms_guard();

-- ── Rollout kill switch ────────────────────────────────────────────────

create table if not exists public.e2ee_rollout (
  id boolean primary key default true check (id),
  -- 'on': apps run the migration wizard. 'paused': apps skip it (firms
  -- already migrating or on keep working normally).
  mode text not null default 'paused' check (mode in ('on', 'paused')),
  updated_at timestamptz not null default now()
);
insert into public.e2ee_rollout (id, mode) values (true, 'paused')
  on conflict (id) do nothing;
alter table public.e2ee_rollout enable row level security;
drop policy if exists e2ee_rollout_read on public.e2ee_rollout;
create policy e2ee_rollout_read on public.e2ee_rollout
  for select to authenticated using (true);
revoke insert, update, delete on public.e2ee_rollout from anon, authenticated;

-- ── User key pairs ─────────────────────────────────────────────────────

create table if not exists public.e2ee_user_keys (
  user_id uuid primary key references auth.users (id) on delete cascade,
  public_key text not null,
  -- AES-GCM of the X25519 private key under Argon2id(passphrase, kdf.salt)
  wrapped_private_key text not null,
  -- {"alg":"argon2id","m":..,"t":..,"p":..,"salt":"<b64>"}
  kdf jsonb not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.e2ee_user_keys enable row level security;

drop policy if exists e2ee_user_keys_own on public.e2ee_user_keys;
create policy e2ee_user_keys_own on public.e2ee_user_keys
  for all to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid());

-- A new key pair (forgotten passphrase) makes the old shares useless and
-- must be approved again, so they are dropped.
create or replace function public.e2ee_user_keys_changed()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  new.updated_at := now();
  if new.public_key is distinct from old.public_key then
    delete from public.e2ee_key_shares s where s.user_id = new.user_id;
  end if;
  return new;
end;
$$;

drop trigger if exists e2ee_user_keys_bu on public.e2ee_user_keys;
create trigger e2ee_user_keys_bu
  before update on public.e2ee_user_keys
  for each row execute function public.e2ee_user_keys_changed();

-- ── Firm key versions ──────────────────────────────────────────────────

create table if not exists public.e2ee_firm_keys (
  firm_id uuid not null references public.firms (id) on delete cascade,
  key_version integer not null check (key_version > 0),
  created_by uuid not null default auth.uid(),
  created_at timestamptz not null default now(),
  primary key (firm_id, key_version)
);
alter table public.e2ee_firm_keys enable row level security;

drop policy if exists e2ee_firm_keys_read on public.e2ee_firm_keys;
create policy e2ee_firm_keys_read on public.e2ee_firm_keys
  for select to authenticated
  using (firm_id = (select app.my_firm()));
-- Inserted only through e2ee_create_firm_key().
revoke insert, update, delete on public.e2ee_firm_keys from anon, authenticated;

-- ── Shares: the firm key sealed to one member ───────────────────────────

create table if not exists public.e2ee_key_shares (
  firm_id uuid not null,
  key_version integer not null,
  user_id uuid not null references auth.users (id) on delete cascade,
  sealed_key text not null,
  granted_by uuid not null default auth.uid(),
  created_at timestamptz not null default now(),
  primary key (firm_id, key_version, user_id),
  foreign key (firm_id, key_version)
    references public.e2ee_firm_keys (firm_id, key_version) on delete cascade
);
create index if not exists e2ee_key_shares_user_idx
  on public.e2ee_key_shares (user_id);
alter table public.e2ee_key_shares enable row level security;

-- Whether [p_user] (an auth user) is a live, non-terminated login member of
-- [p_firm].
create or replace function app.e2ee_is_member(p_firm uuid, p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.users u
    where u.firm_id = p_firm
      and u.user_id = p_user
      and not coalesce(u.row_deleted, false)
      and not coalesce(u.terminated, false)
  );
$$;

drop policy if exists e2ee_key_shares_read on public.e2ee_key_shares;
create policy e2ee_key_shares_read on public.e2ee_key_shares
  for select to authenticated
  using (
    user_id = auth.uid()
    or (firm_id = (select app.my_firm()) and (select app.is_admin()))
  );

drop policy if exists e2ee_key_shares_write on public.e2ee_key_shares;
create policy e2ee_key_shares_write on public.e2ee_key_shares
  for insert to authenticated
  with check (
    firm_id = (select app.my_firm())
    and (select app.is_admin())
    and granted_by = auth.uid()
    and app.e2ee_is_member(firm_id, user_id)
  );

drop policy if exists e2ee_key_shares_delete on public.e2ee_key_shares;
create policy e2ee_key_shares_delete on public.e2ee_key_shares
  for delete to authenticated
  using (firm_id = (select app.my_firm()) and (select app.is_admin()));

-- A member who leaves (terminated, deleted, or moved firm) loses every share.
create or replace function public.e2ee_drop_shares_of_member()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if old.user_id is not null and old.firm_id is not null and (
       coalesce(new.terminated, false)
    or coalesce(new.row_deleted, false)
    or new.firm_id is distinct from old.firm_id
    or new.user_id is distinct from old.user_id
  ) then
    delete from public.e2ee_key_shares s
     where s.firm_id = old.firm_id and s.user_id = old.user_id;
  end if;
  return new;
end;
$$;

drop trigger if exists e2ee_drop_shares_au on public.users;
create trigger e2ee_drop_shares_au
  after update of terminated, row_deleted, firm_id, user_id on public.users
  for each row execute function public.e2ee_drop_shares_of_member();

-- ── Recovery ───────────────────────────────────────────────────────────

create table if not exists public.e2ee_recovery (
  firm_id uuid not null,
  key_version integer not null,
  wrapped_key text not null,
  created_by uuid not null default auth.uid(),
  created_at timestamptz not null default now(),
  primary key (firm_id, key_version),
  foreign key (firm_id, key_version)
    references public.e2ee_firm_keys (firm_id, key_version) on delete cascade
);
alter table public.e2ee_recovery enable row level security;

drop policy if exists e2ee_recovery_admin on public.e2ee_recovery;
create policy e2ee_recovery_admin on public.e2ee_recovery
  for all to authenticated
  using (firm_id = (select app.my_firm()) and (select app.is_admin()))
  with check (
    firm_id = (select app.my_firm())
    and (select app.is_admin())
    and created_by = auth.uid()
  );

-- ── Functions ──────────────────────────────────────────────────────────

-- Registers the caller's firm's next key version together with the
-- caller's own share and the recovery copy, in one transaction. Fails with
-- 'e2ee_key_exists' when another device registered this version first: the
-- caller then fetches that key instead of using its own.
create or replace function public.e2ee_create_firm_key(
  p_key_version integer,
  p_sealed_for_me text,
  p_recovery_wrapped text
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_firm uuid := app.my_firm();
  v_current integer;
begin
  if v_firm is null or not app.is_admin() then
    raise exception 'Only a firm admin can create the encryption key.'
      using errcode = '42501';
  end if;
  if not exists (select 1 from public.e2ee_user_keys k where k.user_id = auth.uid()) then
    raise exception 'Set up your data passphrase first.' using errcode = 'P0001';
  end if;
  select f.e2ee_key_version into v_current
    from public.firms f where f.id = v_firm for update;
  if p_key_version is distinct from coalesce(v_current, 0) + 1 then
    raise exception 'e2ee_key_exists' using errcode = 'P0001';
  end if;

  insert into public.e2ee_firm_keys (firm_id, key_version, created_by)
    values (v_firm, p_key_version, auth.uid());
  insert into public.e2ee_key_shares (firm_id, key_version, user_id, sealed_key, granted_by)
    values (v_firm, p_key_version, auth.uid(), p_sealed_for_me, auth.uid());
  insert into public.e2ee_recovery (firm_id, key_version, wrapped_key, created_by)
    values (v_firm, p_key_version, p_recovery_wrapped, auth.uid());

  perform set_config('avdok.e2ee_internal', 'on', true);
  update public.firms set e2ee_key_version = p_key_version where id = v_firm;
  perform set_config('avdok.e2ee_internal', '', true);
end;
$$;

-- Login members of the caller's firm with their public key and whether they
-- hold the current key version. Admins only (they approve access).
create or replace function public.e2ee_firm_members()
returns table (
  member_id uuid,
  user_id uuid,
  name text,
  email text,
  is_admin boolean,
  public_key text,
  key_updated_at timestamptz,
  has_current_key boolean
)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select u.id, u.user_id, u.name, u.email,
         coalesce(u.admin, false) or coalesce(u.admin_advocate, false)
           or u.designation_id is null,
         k.public_key, k.updated_at,
         exists (
           select 1 from public.e2ee_key_shares s
           join public.firms f on f.id = u.firm_id
           where s.firm_id = u.firm_id and s.user_id = u.user_id
             and s.key_version = f.e2ee_key_version)
  from public.users u
  left join public.e2ee_user_keys k on k.user_id = u.user_id
  where app.is_admin()
    and u.firm_id = app.my_firm()
    and u.user_id is not null
    and not coalesce(u.row_deleted, false)
    and not coalesce(u.terminated, false)
  order by u.name;
$$;

-- Moves the caller's firm between e2ee states. Admins only.
--   off -> migrating        needs a firm key
--   migrating -> on         needs e2ee_firm_unencrypted_rows() = 0 (part 2)
--   migrating -> off        only while no row is encrypted yet
create or replace function public.e2ee_set_state(p_state text)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_firm uuid := app.my_firm();
  v_state text;
  v_version integer;
  v_rows bigint;
begin
  if v_firm is null or not app.is_admin() then
    raise exception 'Only a firm admin can change encryption.' using errcode = '42501';
  end if;
  select f.e2ee_state, f.e2ee_key_version into v_state, v_version
    from public.firms f where f.id = v_firm for update;
  if p_state = v_state then
    return;
  end if;
  if p_state = 'migrating' and v_state = 'off' then
    if v_version is null then
      raise exception 'Create the firm key first.' using errcode = 'P0001';
    end if;
  elsif p_state = 'on' and v_state = 'migrating' then
    -- Defined by the second e2ee migration; called dynamically so this one
    -- installs on its own.
    if to_regprocedure('public.e2ee_firm_unencrypted_rows()') is null then
      raise exception 'Encryption cannot be completed yet.' using errcode = 'P0001';
    end if;
    execute 'select public.e2ee_firm_unencrypted_rows()' into v_rows;
    if v_rows > 0 then
      raise exception 'Some rows are not encrypted yet.' using errcode = 'P0001';
    end if;
  elsif p_state = 'off' and v_state = 'migrating' then
    if to_regprocedure('public.e2ee_firm_encrypted_rows()') is not null then
      execute 'select public.e2ee_firm_encrypted_rows()' into v_rows;
      if v_rows > 0 then
        raise exception 'Encrypted rows exist: encryption cannot be turned off.'
          using errcode = 'P0001';
      end if;
    end if;
  else
    raise exception 'Cannot move encryption from % to %.', v_state, p_state
      using errcode = 'P0001';
  end if;
  perform set_config('avdok.e2ee_internal', 'on', true);
  update public.firms set e2ee_state = p_state where id = v_firm;
  perform set_config('avdok.e2ee_internal', '', true);
end;
$$;

revoke all on function public.e2ee_create_firm_key(integer, text, text) from public, anon;
revoke all on function public.e2ee_firm_members() from public, anon;
revoke all on function public.e2ee_set_state(text) from public, anon;
revoke all on function app.e2ee_is_member(uuid, uuid) from public, anon;
grant execute on function public.e2ee_create_firm_key(integer, text, text) to authenticated;
grant execute on function public.e2ee_firm_members() to authenticated;
grant execute on function public.e2ee_set_state(text) to authenticated;
grant execute on function app.e2ee_is_member(uuid, uuid) to authenticated;
revoke all on function public.e2ee_firms_guard() from public, anon, authenticated;
revoke all on function public.e2ee_user_keys_changed() from public, anon, authenticated;
revoke all on function public.e2ee_drop_shares_of_member() from public, anon, authenticated;
