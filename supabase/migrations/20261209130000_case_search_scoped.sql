-- Case search for global search and pickers under partial sync.
--
-- search_case_ids returns the firm's newest matches; a user without Cases
-- "view all" only sees cases of their advocates, so their own older cases
-- could fall outside the limit. This variant narrows to [p_advocate_ids]
-- on the server, and takes the client ids the device matched itself (every
-- client is on the device; it also matches the referring firm's name).
--
-- Matches: p_query (plain firms: number, CNR, diary number, party or client
-- names) OR p_tokens (encrypted firms: keyed search tokens) OR a party is
-- one of p_client_ids. Invoker rights: RLS keeps it to the caller's firm.
-- The older search_case_ids overloads stay for older app versions.
create or replace function public.search_case_ids_scoped(
  p_query text,
  p_tokens text[],
  p_client_ids uuid[],
  p_advocate_ids uuid[],
  p_limit int
)
returns setof uuid
language sql
stable
set search_path = public
as $$
  with q as (
    select nullif(btrim(coalesce(p_query, '')), '') as text,
           '%' || replace(replace(replace(btrim(coalesce(p_query, '')),
             '\', '\\'), '%', '\%'), '_', '\_') || '%' as pattern
  )
  select c.id
  from public.cases c, q
  where c.firm_id = app.my_firm()
    and not coalesce(c.row_deleted, false)
    and (p_advocate_ids is null
         or c.applicant_advocate_id = any (p_advocate_ids)
         or c.respondent_advocate_id = any (p_advocate_ids))
    and (
      (q.text is not null and (
           c.case_number ilike q.pattern
        or c.cnr_number ilike q.pattern
        or c.diary_no ilike q.pattern
        or c.applicant_name ilike q.pattern
        or c.respondent_name ilike q.pattern
        or exists (select 1 from public.clients cl
                   where cl.id in (c.applicant_client_id, c.respondent_client_id)
                     and cl.name ilike q.pattern)))
      or (cardinality(p_tokens) > 0 and c.search_tokens @> p_tokens)
      or c.applicant_client_id = any (coalesce(p_client_ids, '{}'))
      or c.respondent_client_id = any (coalesce(p_client_ids, '{}'))
    )
  order by c.created_at desc
  limit least(greatest(coalesce(p_limit, 100), 1), 500);
$$;
revoke all on function public.search_case_ids_scoped(text, text[], uuid[], uuid[], int) from public, anon;
grant execute on function public.search_case_ids_scoped(text, text[], uuid[], uuid[], int) to authenticated;
