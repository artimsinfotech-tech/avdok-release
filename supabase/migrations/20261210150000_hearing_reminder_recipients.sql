-- Hearing reminders: fix who receives them and when they run.
--
-- 1. Recipients. The reminder only went to the hearing's assigned (proxy)
--    advocate and the case's linked applicant/respondent advocate users. Most
--    cases store the advocate as a typed name only (no user link) and most
--    hearings have no assignee, so those hearings reached nobody. A hearing
--    with no linked, active user now reminds the firm's admins (admin, admin
--    advocate or owner). Paused, terminated and deleted members are skipped.
--    hearing_date.date stays plaintext (E2EE covers summary/hearing_mode only),
--    so the date match runs on the server.
--
-- 2. Schedule. The cron ran at 02:30 and 21:30 UTC (08:00 and 03:00 IST); the
--    "tomorrow" branch needs IST >= 15:00, so it never fired. It now runs at
--    02:30 UTC (08:00 IST, today's hearings) and 12:30 UTC (18:00 IST,
--    tomorrow's hearings).

create or replace function public.create_hearing_notifications()
returns void
language plpgsql
security definer
set search_path = public
as $function$
declare
    v_now_ist  timestamp := timezone('Asia/Kolkata', now());
    v_today    date := (timezone('Asia/Kolkata', now()))::date;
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
    select
        'Hearing Reminder',
        v_label || ', you have ' || count(distinct x.hearing_id)
            || case when count(distinct x.hearing_id) = 1
                    then ' hearing scheduled.'
                    else ' hearings scheduled.' end,
        v_route,
        true,
        array[x.recipient]
    from (
        select h.id as hearing_id, h.firm_id, r.recipient
        from public.hearing_date h
        join public.cases c on c.id = h.case_id
        cross join lateral (
            -- People linked to this hearing.
            select u.user_id as recipient
            from public.users u
            where u.id in (h.assigned_to, c.applicant_advocate_id, c.respondent_advocate_id)
              and u.firm_id = h.firm_id
              and u.user_id is not null
              and coalesce(u.row_deleted, false) = false
              and coalesce(u.terminated, false) = false
              and coalesce(u.paused, false) = false
            union
            -- Nobody linked: the firm's admins.
            select a.user_id
            from public.users a
            where a.firm_id = h.firm_id
              and a.user_id is not null
              and (a.admin = true or a.admin_advocate = true or a.designation_id is null)
              and coalesce(a.row_deleted, false) = false
              and coalesce(a.terminated, false) = false
              and coalesce(a.paused, false) = false
              and not exists (
                  select 1
                  from public.users l
                  where l.id in (h.assigned_to, c.applicant_advocate_id, c.respondent_advocate_id)
                    and l.firm_id = h.firm_id
                    and l.user_id is not null
                    and coalesce(l.row_deleted, false) = false
                    and coalesce(l.terminated, false) = false
                    and coalesce(l.paused, false) = false
              )
        ) r
        where h.row_deleted = false
          and c.row_deleted = false
          and h.date is not null
          and h.firm_id is not null
          and timezone('Asia/Kolkata', h.date)::date = v_target
    ) x
    where not exists (
        select 1
        from public.notifications n
        where n.route_page = v_route
          and n.title = 'Hearing Reminder'
          and timezone('Asia/Kolkata', n.created_at)::date = v_today
          and x.recipient = any(n.send_to)
    )
    group by x.firm_id, x.recipient;
end;
$function$;

revoke all on function public.create_hearing_notifications() from public, anon, authenticated;

select cron.alter_job(
    job_id   := (select jobid from cron.job where jobname = 'hearing_date_notification'),
    schedule := '30 2,12 * * *'
);
