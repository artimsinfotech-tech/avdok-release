-- Rollback for 20261207140000_hide_coupon_codes.sql: every signed-in user can
-- read coupon_codes again (the old behaviour) and check_coupon is removed.
DROP FUNCTION IF EXISTS public.check_coupon(text, uuid);
DROP POLICY IF EXISTS "Firms can view coupons they used" ON public.coupon_codes;
CREATE POLICY "Authenticated users can view active coupons" ON public.coupon_codes
  FOR SELECT TO authenticated USING (true);
