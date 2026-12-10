-- The approval push / email (e2ee-approval-email) record each send in
-- subscription_email_log, so a key is announced once per admin.
alter table public.subscription_email_log
  drop constraint subscription_email_log_kind_check;
alter table public.subscription_email_log
  add constraint subscription_email_log_kind_check check (kind = any (array[
    'purchase_success', 'subscription_expired', 'inactivity_warning',
    'trial_ending', 'trial_ended',
    'e2ee_waiting_push', 'e2ee_waiting_email'
  ]::text[]));
