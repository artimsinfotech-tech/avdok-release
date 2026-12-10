-- Helpers and fixtures shared by the e2ee SQL tests. Run only through
-- tools/e2ee_sql_test.sh, which wraps everything in a transaction that is
-- always aborted: nothing here is ever kept.

create function pg_temp.act_as(p_uid uuid) returns void
language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', p_uid::text, true);
  execute 'set local role authenticated';
end $$;

create function pg_temp.as_owner() returns void
language plpgsql as $$
begin
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
end $$;

-- Runs [p_sql]; fails the test unless it raises an error matching [p_like].
create function pg_temp.expect_error(p_sql text, p_like text) returns void
language plpgsql as $$
begin
  begin
    execute p_sql;
  exception when others then
    if sqlerrm ilike p_like then
      return;
    end if;
    raise exception 'TEST FAIL: % raised "%" (expected like "%")', p_sql, sqlerrm, p_like;
  end;
  raise exception 'TEST FAIL: % did not raise (expected like "%")', p_sql, p_like;
end $$;

create function pg_temp.check(p_ok boolean, p_what text) returns void
language plpgsql as $$
begin
  if p_ok is not true then
    raise exception 'TEST FAIL: %', p_what;
  end if;
end $$;

do $$ begin
  execute format('grant usage on schema %I to authenticated',
    (select nspname from pg_namespace where oid = pg_my_temp_schema()));
end $$;

-- Fixtures: two firms, admins and members. Inserted with triggers off so
-- plan limits, notifications and other side effects do not fire.
set local session_replication_role = replica;

insert into auth.users (id, instance_id, aud, role, email) values
  ('e2ee0000-0000-4000-8000-0000000000a1', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'e2ee-admin@test.invalid'),
  ('e2ee0000-0000-4000-8000-0000000000a2', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'e2ee-member@test.invalid'),
  ('e2ee0000-0000-4000-8000-0000000000a3', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'e2ee-other@test.invalid'),
  ('e2ee0000-0000-4000-8000-0000000000a4', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'e2ee-ex@test.invalid');

-- Paid up on the Pro plan, so plan-limit triggers let the tests write.
insert into public.firms (id, subscription_id, paid_upto_date) values
  ('e2ee0000-0000-4000-8000-0000000000f1', 'be3d25d6-f19a-4ff3-b405-c0bd8e7cb505', current_date + 30),
  ('e2ee0000-0000-4000-8000-0000000000f2', 'be3d25d6-f19a-4ff3-b405-c0bd8e7cb505', current_date + 30);

insert into public.clients (id, firm_id, name, balance) values
  ('e2ee0000-0000-4000-8000-0000000000c1', 'e2ee0000-0000-4000-8000-0000000000f1', 'T Client', '0'),
  ('e2ee0000-0000-4000-8000-0000000000c2', 'e2ee0000-0000-4000-8000-0000000000f2', 'T Client 2', '0');

insert into public.designation (id, firm_id) values
  ('e2ee0000-0000-4000-8000-0000000000d1', 'e2ee0000-0000-4000-8000-0000000000f1');

insert into public.users (id, firm_id, user_id, name, email, admin, "user", designation_id, terminated) values
  ('e2ee0000-0000-4000-8000-0000000000b1', 'e2ee0000-0000-4000-8000-0000000000f1', 'e2ee0000-0000-4000-8000-0000000000a1', 'T Admin',  'e2ee-admin@test.invalid',  true,  true, null, false),
  ('e2ee0000-0000-4000-8000-0000000000b2', 'e2ee0000-0000-4000-8000-0000000000f1', 'e2ee0000-0000-4000-8000-0000000000a2', 'T Member', 'e2ee-member@test.invalid', false, true, 'e2ee0000-0000-4000-8000-0000000000d1', false),
  ('e2ee0000-0000-4000-8000-0000000000b3', 'e2ee0000-0000-4000-8000-0000000000f2', 'e2ee0000-0000-4000-8000-0000000000a3', 'T Other',  'e2ee-other@test.invalid',  true,  true, null, false),
  ('e2ee0000-0000-4000-8000-0000000000b4', 'e2ee0000-0000-4000-8000-0000000000f1', 'e2ee0000-0000-4000-8000-0000000000a4', 'T Ex',     'e2ee-ex@test.invalid',     false, true, 'e2ee0000-0000-4000-8000-0000000000d1', true);

set local session_replication_role = origin;
