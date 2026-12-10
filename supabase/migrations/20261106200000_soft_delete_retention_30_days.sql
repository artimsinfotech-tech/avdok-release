-- Devices only learn about a deletion from the soft-deleted row
-- (row_deleted = true). The nightly cleanup used to remove those rows after 5
-- days, so a device that stayed offline longer never heard about the deletion.
-- Keep them 30 days. The app does a full re-download when a device has not
-- synced for 25 days or more (SyncToDriftAndSubscribe._tombstoneSafeWindow),
-- which leaves a 5-day safety gap.

do $$
declare
  v_job bigint;
  v_cmd text;
begin
  select jobid, command into v_job, v_cmd
  from cron.job
  where jobname = 'Delete Notifications, Logs, Soft Deleted Rows';

  if v_job is null then
    raise exception 'cron job "Delete Notifications, Logs, Soft Deleted Rows" not found';
  end if;

  v_cmd := replace(v_cmd, 'updated_at < NOW() - INTERVAL ''''5 days''''', 'updated_at < NOW() - INTERVAL ''''30 days''''');
  v_cmd := replace(v_cmd, 'older than 5 days', 'older than 30 days');

  if v_cmd not like '%INTERVAL ''''30 days''''%' then
    raise exception 'retention interval not found in cron command; not changed';
  end if;

  perform cron.alter_job(v_job, command := v_cmd);
end
$$;
