-- Audit + idempotency log for subscription emails (purchase success and
-- subscription expiry) sent by the `send-subscription-email` edge function.
--
-- The unique (kind, ref) key is the "claim": the function inserts a row
-- before sending, so duplicate webhook events (payment.captured and
-- payment_link.paid both fire for one payment) or repeated cron sweeps
-- can never send the same mail twice.
--   kind = 'purchase_success'     ref = payment_history.id
--   kind = 'subscription_expired' ref = '<firm_id>:<paid_upto_date>'
create table if not exists public.subscription_email_log (
  id uuid primary key default gen_random_uuid(),
  created_at timestamptz not null default now(),
  firm_id uuid references public.firms(id) on delete cascade,
  kind text not null check (kind in ('purchase_success', 'subscription_expired')),
  ref text not null,
  recipient text,
  unique (kind, ref)
);

create index if not exists subscription_email_log_firm_id_idx
  on public.subscription_email_log (firm_id);

-- Server-side only: RLS on with no policies denies anon/authenticated;
-- the edge function uses the service role.
alter table public.subscription_email_log enable row level security;

-- Payments captured before this feature existed must never trigger a
-- "purchase successful" mail if Razorpay re-delivers an old webhook.
insert into public.subscription_email_log (firm_id, kind, ref, recipient)
select ph.firm_id, 'purchase_success', ph.id::text, null
from public.payment_history ph
where ph.status = 'captured'
on conflict (kind, ref) do nothing;
