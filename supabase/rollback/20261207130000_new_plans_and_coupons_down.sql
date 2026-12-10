-- Rollback for 20261207130000_new_plans_and_coupons.sql: previous plan values,
-- old coupons back on, new coupons and the one-time column removed.

UPDATE public.subscriptions SET
  subscription_name = 'Starter', monthly_price_without_gst = 349, yearly_price_without_gst = 3300,
  storage_size = 10737418240, max_active_employee_user = 12, max_cases = 1000,
  max_invoice = 1700, max_expence_record = 1500, max_days_log = 30,
  max_data_backup_of_finantial_year = 3
WHERE id = '5ec4089e-a882-492c-b73a-af92b9b97d64';

UPDATE public.subscriptions SET
  monthly_price_without_gst = 549, yearly_price_without_gst = 4200,
  storage_size = 59055800320, max_active_employee_user = 25, max_cases = 3500,
  max_invoice = 6800, max_expence_record = 6800, max_days_log = 60,
  max_data_backup_of_finantial_year = 5
WHERE id = 'be3d25d6-f19a-4ff3-b405-c0bd8e7cb505';

UPDATE public.subscriptions SET
  monthly_price_without_gst = 849, yearly_price_without_gst = 7600,
  storage_size = 107374182400, max_active_employee_user = 50, max_cases = 6000,
  max_invoice = 12000, max_expence_record = 12000, max_days_log = 90,
  max_data_backup_of_finantial_year = 7
WHERE id = 'ad766470-c2c1-4f22-941f-692f379e36e5';

UPDATE public.firms f
   SET allocated_storage = s.storage_size::double precision
  FROM public.subscriptions s
 WHERE s.id = f.subscription_id
   AND f.allocated_storage IS DISTINCT FROM s.storage_size::double precision;

-- New coupons go only if no payment used them (payment_history references them).
DELETE FROM public.coupon_codes c
WHERE c.coupon_id IN ('WELCOME10', 'PRO15', 'ULTRA15', 'RENEW5')
  AND NOT EXISTS (SELECT 1 FROM public.payment_history p WHERE p.applied_coupon = c.id);

UPDATE public.coupon_codes SET active = true
WHERE coupon_id IN ('WELCOME90', 'WELCPMENET');

ALTER TABLE public.coupon_codes DROP COLUMN IF EXISTS one_time_per_firm;
