-- Hearing reminders: who is told what.
--
-- Recipients are unchanged in spirit: every hearing reminds the people linked
-- to it (proxy advocate = hearing.assigned_to, case applicant/respondent
-- advocate users) AND the firm's admins (admin, admin advocate, owner).
-- Paused, terminated and deleted members are skipped.
--
-- One notification per person per day-route; the text depends on the
-- relationship of the recipient to each hearing:
--   * recipient is the case advocate      -> "you have N hearing(s) as the case advocate"
--   * recipient is the proxy advocate     -> "you have N proxy hearing(s)"
--   * anyone else (an admin)              -> "your firm has N hearing(s)", followed by
--                                            "(Advocate: A, B; Proxy: C)" when the
--                                            hearings have linked advocates/proxies.
--                                            Hearings with nobody assigned give just
--                                            "your firm has N hearing(s)".
-- A recipient with several kinds gets them joined with "; ".
--
-- Advocate names typed on a case are E2EE ciphertext, so only advocates linked
-- to a real user (users.name, plaintext) can be named by the server.
--
-- p_now exists so the function can be tested at any time of day; cron calls it
-- with no argument.

drop function if exists public.create_hearing_notifications();

create or replace function public.create_hearing_notifications(p_now timestamptz default now())
returns void
language plpgsql
security definer
set search_path = public
as $function$
declare
    v_now_ist  timestamp := timezone('Asia/Kolkata', p_now);
    v_today    date := (timezone('Asia/Kolkata', p_now))::date;
    v_target   date;
    v_label    text;
    v_route    text;
begin
    if v_now_ist::time >= time '15:00:00' then
        v_target := v_today + 1;
        v_label  := 'Tomorrow';
    elsif v_now_ist::time < time '09:00:00' then
        v_target := v_today;
        v_label  := 'Today';
    else
        return;
    end if;

    v_route := 'calendar_hearings:' || to_char(v_target, 'YYYY-MM-DD');

    insert into public.notifications (title, text, route_page, with_sound, send_to)
    with hr as (
        select h.id as hearing_id, h.firm_id, h.assigned_to,
               c.applicant_advocate_id as aa, c.respondent_advocate_id as ra,
               (select array_agg(distinct nullif(btrim(u.name), '') order by nullif(btrim(u.name), ''))
                  from public.users u
                 where u.id in (c.applicant_advocate_id, c.respondent_advocate_id)
                   and nullif(btrim(u.name), '') is not null) as adv_names,
               (select nullif(btrim(u.name), '')
                  from public.users u
                 where u.id = h.assigned_to) as proxy_name
        from public.hearing_date h
        join public.cases c on c.id = h.case_id
        where h.row_deleted = false
          and c.row_deleted = false
          and h.date is not null
          and h.firm_id is not null
          and timezone('Asia/Kolkata', h.date)::date = v_target
    ),
    pairs as (
        select hr.*, u.user_id as recipient,
               case
                   when u.id in (hr.aa, hr.ra) then 'own'
                   when u.id = hr.assigned_to  then 'proxy'
                   else 'firm'
               end as role
        from hr
        join public.users u
          on u.firm_id = hr.firm_id
         and u.user_id is not null
         and coalesce(u.row_deleted, false) = false
         and coalesce(u.terminated, false) = false
         and coalesce(u.paused, false) = false
         and (u.id in (hr.assigned_to, hr.aa, hr.ra)
              or u.admin = true or u.admin_advocate = true or u.designation_id is null)
    ),
    names as (
        select p.recipient, 'adv' as kind, n.nm
        from pairs p cross join lateral unnest(p.adv_names) as n(nm)
        where p.role = 'firm'
        union
        select p.recipient, 'proxy', p.proxy_name
        from pairs p
        where p.role = 'firm' and p.proxy_name is not null
    ),
    agg as (
        select p.recipient, p.firm_id,
               count(distinct p.hearing_id) filter (where p.role = 'own')   as n_own,
               count(distinct p.hearing_id) filter (where p.role = 'proxy') as n_proxy,
               count(distinct p.hearing_id) filter (where p.role = 'firm')  as n_firm,
               (select string_agg(nm, ', ' order by nm) from names x
                 where x.recipient = p.recipient and x.kind = 'adv')   as adv_list,
               (select string_agg(nm, ', ' order by nm) from names x
                 where x.recipient = p.recipient and x.kind = 'proxy') as proxy_list
        from pairs p
        group by p.recipient, p.firm_id
    )
    select
        'Hearing Reminder',
        v_label || ', ' || concat_ws('; ',
            case when a.n_own > 0 then
                'you have ' || a.n_own || case when a.n_own = 1 then ' hearing' else ' hearings' end
                || ' as the case advocate' end,
            case when a.n_proxy > 0 then
                'you have ' || a.n_proxy || ' proxy' || case when a.n_proxy = 1 then ' hearing' else ' hearings' end end,
            case when a.n_firm > 0 then
                'your firm has ' || a.n_firm
                || case when a.n_own + a.n_proxy > 0 then ' other' else '' end
                || case when a.n_firm = 1 then ' hearing' else ' hearings' end
                || case when a.adv_list is null and a.proxy_list is null then ''
                        else ' (' || concat_ws('; ',
                                case when a.adv_list is not null then 'Advocate: ' || a.adv_list end,
                                case when a.proxy_list is not null then 'Proxy: ' || a.proxy_list end
                             ) || ')' end
            end
        ) || '.',
        v_route,
        true,
        array[a.recipient]
    from agg a
    where not exists (
        select 1
        from public.notifications n
        where n.route_page = v_route
          and n.title = 'Hearing Reminder'
          and timezone('Asia/Kolkata', n.created_at)::date = v_today
          and a.recipient = any(n.send_to)
    );
end;
$function$;

revoke all on function public.create_hearing_notifications(timestamptz) from public, anon, authenticated;
