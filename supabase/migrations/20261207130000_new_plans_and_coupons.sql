-- New plan prices and limits, one-time coupons, and a starter set of coupons.
--
-- Plans (prices ex-GST; yearly = 10 x monthly, i.e. 2 months free).
-- Storage is the only limit with a real per-firm cost (Supabase Storage +
-- egress), so it is kept tight; the other limits cost almost nothing and just
-- separate the tiers.
--
--            monthly  yearly  users storage cases inv/FY exp/FY log FY kept
--   Plus       499     4990     5    10 GB   750   1500   1500   30   3
--   Pro        999     9990    15    40 GB  3000   6000   6000   60   5
--   Ultra     1799    17990    40   100 GB  8000  15000  15000   90   7
--
-- "Starter" is renamed "Plus" (same row, so firms and payments keep pointing
-- at it). Firms already paid keep what they paid for until their paid date;
-- the new price applies when they renew.
--
-- Coupons: coupon_codes.one_time_per_firm. When true, a firm that has already
-- paid with the coupon (payment_history.status = 'captured') can't use it
-- again; razorpay-create-order refuses it and the app says so. When false the
-- coupon can be used on every purchase.
--
-- Rollback: supabase/rollback/20261207130000_new_plans_and_coupons_down.sql

-- ── 1. Plans ─────────────────────────────────────────────────────────────────
UPDATE public.subscriptions SET
  subscription_name = 'Plus',
  monthly_price_without_gst = 499,
  yearly_price_without_gst = 4990,
  max_active_employee_user = 5,
  storage_size = 10737418240,          -- 10 GB
  max_cases = 750,
  max_invoice = 1500,
  max_expence_record = 1500,
  max_days_log = 30,
  max_data_backup_of_finantial_year = 3
WHERE id = '5ec4089e-a882-492c-b73a-af92b9b97d64';

UPDATE public.subscriptions SET
  monthly_price_without_gst = 999,
  yearly_price_without_gst = 9990,
  max_active_employee_user = 15,
  storage_size = 42949672960,          -- 40 GB
  max_cases = 3000,
  max_invoice = 6000,
  max_expence_record = 6000,
  max_days_log = 60,
  max_data_backup_of_finantial_year = 5
WHERE id = 'be3d25d6-f19a-4ff3-b405-c0bd8e7cb505';

UPDATE public.subscriptions SET
  monthly_price_without_gst = 1799,
  yearly_price_without_gst = 17990,
  max_active_employee_user = 40,
  storage_size = 107374182400,         -- 100 GB
  max_cases = 8000,
  max_invoice = 15000,
  max_expence_record = 15000,
  max_days_log = 90,
  max_data_backup_of_finantial_year = 7
WHERE id = 'ad766470-c2c1-4f22-941f-692f379e36e5';

-- Firms carry a copy of their plan's storage; refresh it where it changed.
UPDATE public.firms f
   SET allocated_storage = s.storage_size::double precision
  FROM public.subscriptions s
 WHERE s.id = f.subscription_id
   AND f.allocated_storage IS DISTINCT FROM s.storage_size::double precision;

-- ── 2. One-time coupons ──────────────────────────────────────────────────────
ALTER TABLE public.coupon_codes
  ADD COLUMN IF NOT EXISTS one_time_per_firm boolean NOT NULL DEFAULT false;

COMMENT ON COLUMN public.coupon_codes.one_time_per_firm IS
  'true: a firm can pay with this coupon only once (checked against captured '
  'payment_history rows by razorpay-create-order). false: usable on every purchase.';

-- ── 3. Coupons ───────────────────────────────────────────────────────────────
-- Old test coupons lose money (99% off, Rs 699 off a Rs 1,799 month): retire
-- them. Set active = true again to bring one back.
UPDATE public.coupon_codes SET active = false
WHERE coupon_id IN ('WELCOME90', 'WELCPMENET');

-- Every coupon below still leaves a profit on the worst-case cost of its plan
-- (full storage used and downloaded once a month, plus Razorpay's fee).
INSERT INTO public.coupon_codes
  (active, percentage_or_net, percentage, net, coupon_id, details, for_subs, one_time_per_firm)
SELECT v.* FROM (VALUES
  (true, 'percentage', 10, 0::double precision, 'WELCOME10',
   '10% off the first purchase of any plan. Once per firm.',
   '{}'::text[], true),
  (true, 'percentage', 15, 0::double precision, 'PRO15',
   '15% off the Pro plan. Once per firm.',
   ARRAY['be3d25d6-f19a-4ff3-b405-c0bd8e7cb505']::text[], true),
  (true, 'percentage', 15, 0::double precision, 'ULTRA15',
   '15% off the Ultra plan. Once per firm.',
   ARRAY['ad766470-c2c1-4f22-941f-692f379e36e5']::text[], true),
  (true, 'percentage', 5, 0::double precision, 'RENEW5',
   '5% off any plan, every time (loyalty discount on renewals).',
   '{}'::text[], false)
) AS v(active, percentage_or_net, percentage, net, coupon_id, details, for_subs, one_time_per_firm)
WHERE NOT EXISTS (
  SELECT 1 FROM public.coupon_codes c WHERE c.coupon_id = v.coupon_id
);
