-- Case types for DRAT and DRT. Parent is the tribunal itself, so they show for
-- every location of that tribunal (locations are not case-type parents).
insert into public.case_type (case_type_name, parents_json)
select v.name, json_build_object('tribunal', json_build_array(t.id))
from (values
  ('Regular Appeal'),
  ('Misc Appeal'),
  ('IA'),
  ('Review Application'),
  ('Misc Application'),
  ('Chamber Appeal'),
  ('Transfer Petition'),
  ('Transfer Regular Appeal'),
  ('Transfer Misc Appeal'),
  ('Caveat Filing')
) as v(name)
cross join (select id from public.tribunal_list where tribunal_name = 'DRAT (Debts Recovery Appellate Tribunal)') t
where not exists (
  select 1 from public.case_type c
  where c.case_type_name = v.name and c.parents_json::text = json_build_object('tribunal', json_build_array(t.id))::text
);

insert into public.case_type (case_type_name, parents_json)
select v.name, json_build_object('tribunal', json_build_array(t.id))
from (values
  ('AIR'),
  ('Appeal'),
  ('Chamber Appeal'),
  ('Counter Claim'),
  ('Execution'),
  ('IBC-A'),
  ('IBC-C'),
  ('Misc Application'),
  ('Original Application'),
  ('Review Application'),
  ('Securitization Application'),
  ('Transfer Appeal'),
  ('Transfer Application'),
  ('Transfer Chamber Appeal'),
  ('Transfer Counter Claim'),
  ('Transfer Miscellaneous Application'),
  ('Transfer Recovery Certificate'),
  ('Transfer Regular Appeal'),
  ('Transfer Securitization Application'),
  ('URA'),
  ('RC'),
  ('TRC')
) as v(name)
cross join (select id from public.tribunal_list where tribunal_name = 'DRT (Debts Recovery Tribunal)') t
where not exists (
  select 1 from public.case_type c
  where c.case_type_name = v.name and c.parents_json::text = json_build_object('tribunal', json_build_array(t.id))::text
);
