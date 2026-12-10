-- Daily subscription-expiry email: 23:30 UTC = 05:00 AM IST every day.
-- send-subscription-email reads firms.paid_upto_date, and for every firm whose
-- date is before today (IST) mails the firm admin once (deduplicated through
-- subscription_email_log). The bearer is the project's public anon key; the
-- function is JWT-protected and callers cannot choose recipient or content.
select cron.schedule(
  'subscription-expiry-emails',
  '30 23 * * *',
  $job$
  select net.http_post(
    url := 'https://ivsqcyizadybkkhqzpwp.supabase.co/functions/v1/send-subscription-email',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Iml2c3FjeWl6YWR5YmtraHF6cHdwIiwicm9sZSI6ImFub24iLCJpYXQiOjE3NDYwMzEzNTMsImV4cCI6MjA2MTYwNzM1M30.cjmIIxNOiOmfcgn7ZHrYoS5Vx5CKCXOI7Y5IRd_U_hc'
    ),
    body := '{"type":"expiry_sweep"}'::jsonb,
    timeout_milliseconds := 30000
  );
  $job$
);
