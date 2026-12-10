-- UltraMax: a fourth plan above Ultra, for large firms.
--
--            monthly  yearly  users storage cases inv/FY exp/FY log FY kept emails/mo
--   Ultra      1799    17990    40   100 GB  8000  15000  15000   90   7     4000
--   UltraMax   3499    34990    80   200 GB 16000  30000  30000  180  10     8000
--
-- Prices are ex-GST, yearly = 10 x monthly like the other plans. Users, cases,
-- invoices, expenses, log days and emails are double Ultra's; FY kept goes to
-- 10. Storage is 2x rather than 2.5x because it is the only limit with a real
-- per-firm cost.
--
-- Worst case for one firm in a month (storage full and downloaded once, all
-- emails sent, Supabase Pro rates, USD 1 = Rs 84): storage 200 GB x 0.021
-- = Rs 353, egress 200 GB x 0.09 = Rs 1,512, emails 8,000 x Rs 0.08 = Rs 640
-- -> about Rs 2,505. Revenue after a 15% coupon and Razorpay's ~2% fee is
-- about Rs 2,914, so even that case stays profitable. The existing WELCOME10
-- and RENEW5 coupons (any plan) apply to it; ULTRA15 stays Ultra-only.
--
-- Plans are data-driven in the app (lists sort by monthly price), so adding
-- the row is all it takes. Idempotent: skipped if UltraMax already exists.
--
-- Rollback: supabase/rollback/20261208110000_ultramax_plan_down.sql

INSERT INTO public.subscriptions (
  subscription_name,
  monthly_price_without_gst, yearly_price_without_gst,
  storage_size,
  max_active_employee_user, max_cases, max_invoice, max_expence_record,
  max_days_log, max_data_backup_of_finantial_year, max_emails_per_month
)
SELECT
  'UltraMax',
  3499, 34990,
  214748364800,                 -- 200 GB
  80, 16000, 30000, 30000,
  180, 10, 8000
WHERE NOT EXISTS (
  SELECT 1 FROM public.subscriptions WHERE subscription_name = 'UltraMax'
);
