-- Recipient GSTIN on clients.
--
-- GSTR-1 needs the buyer's GSTIN to file a sale as B2B (and to mark legal
-- services to a business as reverse charge). Clients without a GSTIN are
-- treated as unregistered (B2C / exempt). Optional, so existing rows are
-- unaffected and nothing needs backfilling.

alter table public.clients
  add column if not exists gst_number text;

-- 15-character GSTIN: 2-digit state code, 10-character PAN, entity number,
-- 'Z', checksum. Validated loosely here (shape only); the app checks the
-- state code and PAN format.
alter table public.clients
  drop constraint if exists clients_gst_number_format;
alter table public.clients
  add constraint clients_gst_number_format
  check (gst_number is null or gst_number ~ '^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$');

comment on column public.clients.gst_number is
  'Recipient GSTIN (15 chars). Null = unregistered. Used by GSTR-1 reports.';
