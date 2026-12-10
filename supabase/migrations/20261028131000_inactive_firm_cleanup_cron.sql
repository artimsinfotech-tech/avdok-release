-- Daily inactive-firm check: 23:30 UTC = 05:00 AM IST every day.
-- Day 83 of inactivity -> warning mail to the admin; day 90 (and the warning
-- is at least 7 days old, still no active subscription) -> firm deleted.
-- Same pattern as subscription-expiry-emails: JWT-protected function, public
-- anon key as bearer, callers cannot choose which firm is affected.
select cron.schedule(
  'inactive-firm-cleanup',
  '30 23 * * *',
  $job$
  select net.http_post(
    url := 'https://ivsqcyizadybkkhqzpwp.supabase.co/functions/v1/send-subscription-email',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Iml2c3FjeWl6YWR5YmtraHF6cHdwIiwicm9sZSI6ImFub24iLCJpYXQiOjE3NDYwMzEzNTMsImV4cCI6MjA2MTYwNzM1M30.cjmIIxNOiOmfcgn7ZHrYoS5Vx5CKCXOI7Y5IRd_U_hc'
    ),
    body := '{"type":"inactivity_sweep"}'::jsonb,
    timeout_milliseconds := 60000
  );
  $job$
);
