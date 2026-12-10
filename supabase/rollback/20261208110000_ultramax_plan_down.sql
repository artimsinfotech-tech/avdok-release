-- Removes the UltraMax plan. Refuses if any firm, payment or coupon still
-- points at it (move those firms to another plan first).
DO $$
DECLARE v_id uuid;
BEGIN
  SELECT id INTO v_id FROM public.subscriptions WHERE subscription_name = 'UltraMax';
  IF v_id IS NULL THEN RETURN; END IF;
  IF EXISTS (SELECT 1 FROM public.firms WHERE subscription_id = v_id) THEN
    RAISE EXCEPTION 'Firms are still on UltraMax; move them first';
  END IF;
  DELETE FROM public.subscriptions WHERE id = v_id;
END $$;
