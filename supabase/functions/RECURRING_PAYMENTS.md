# Professional Recurring Payment Flow

## Overview

This implementation uses **Razorpay Subscriptions** to handle recurring payments professionally. Payment methods (cards, UPI mandates) are stored by Razorpay and automatically charged on renewal dates.

## Architecture

### 1. Subscription Creation (Upfront)
**Edge Function**: `razorpay-create-subscription`

- Creates Razorpay Plan (or reuses existing)
- Creates Razorpay Subscription
- Returns checkout URL with subscription ID
- Inserts `payment_history` row with status `created`

### 2. Payment & Mandate Collection
**Razorpay Hosted Page**: User completes first payment

- User enters payment details (card/UPI)
- Razorpay tokenizes payment method
- First payment is processed
- Payment method is saved for auto-renewal

### 3. Webhook Processing
**Edge Function**: `razorpay-subscription-webhook`

Handles subscription lifecycle:

#### `subscription.authenticated`
- Payment method saved
- First charge pending
- Firm status: `pending`

#### `subscription.activated`
- First payment successful
- Subscription is live
- Firm status: `active`
- `auto_pay_enabled`: `true`

#### `subscription.charged`
- Recurring payment successful
- Creates new `payment_history` record
- Updates billing dates

#### `subscription.halted`
- Payment failed
- Razorpay will retry automatically
- Firm status: `past_due`

#### `subscription.cancelled`
- User cancelled subscription
- Firm status: `cancelled`
- Access continues until period end

## Data Storage

### What We Store
- `razorpay_subscription_id` - Razorpay subscription ID
- `auto_pay_enabled` - Whether auto-renewal is active
- `next_billing_at` - Next charge date
- `current_end_at` - Current period end date

### What Razorpay Stores (NOT in our database)
- Card numbers (tokenized)
- UPI VPAs (encrypted)
- Card tokens
- UPI mandate IDs

## Security

✅ **DO**:
- Verify webhook signatures
- Use HTTPS for all endpoints
- Store only subscription IDs and tokens
- Let Razorpay handle PCI compliance

❌ **DON'T**:
- Store raw card numbers
- Store CVVs
- Store UPI PINs
- Store complete payment method details

## Setup Checklist

### 1. Razorpay Dashboard
- [ ] Enable Subscriptions in Settings
- [ ] Configure webhook URL: `https://your-project.supabase.co/functions/v1/razorpay-subscription-webhook`
- [ ] Enable webhook events:
  - `subscription.authenticated`
  - `subscription.activated`
  - `subscription.charged`
  - `subscription.halted`
  - `subscription.cancelled`
  - `subscription.completed`
  - `payment.captured`
- [ ] Copy webhook secret

### 2. Supabase Secrets
```bash
supabase secrets set RAZORPAY_KEY_ID=rzp_live_xxx
supabase secrets set RAZORPAY_KEY_SECRET=your_secret
supabase secrets set RAZORPAY_WEBHOOK_SECRET=webhook_secret
```

### 3. Database Schema
Ensure `firms` table has:
- `razorpay_subscription_id` (text)
- `auto_pay_enabled` (boolean)
- `next_billing_at` (timestamp)
- `current_end_at` (timestamp)
- `cancel_at_period_end` (boolean)

### 4. Deploy Edge Functions
```bash
supabase functions deploy razorpay-create-subscription
supabase functions deploy razorpay-subscription-webhook
```

## Testing

### Test Flow
1. Create a test subscription in Razorpay Dashboard (₹1 monthly)
2. Call `razorpay-create-subscription` from Flutter
3. Complete payment on checkout page
4. Verify webhook events in Supabase logs
5. Check `payment_history` and `firms` tables

### Test Webhooks Locally
```bash
# Use Razorpay's webhook simulator
# Or use ngrok to expose local Supabase
supabase functions serve
ngrok http 54321
# Update webhook URL in Razorpay Dashboard to ngrok URL
```

## Flow Diagram

```
┌──────────────┐
│ User selects │
│     plan     │
└──────┬───────┘
       │
       ▼
┌──────────────────────┐
│ razorpay-create-     │
│    subscription      │
│ • Creates Plan       │
│ • Creates Sub        │
│ • Returns URL        │
└──────┬───────────────┘
       │
       ▼
┌──────────────────────┐
│   Razorpay Hosted    │
│    Checkout Page     │
│ • User pays          │
│ • Method saved       │
└──────┬───────────────┘
       │
       ▼
┌──────────────────────┐
│    Webhook:          │
│ subscription.        │
│   activated          │
│ • Updates status     │
│ • Sets auto_pay      │
└──────┬───────────────┘
       │
       ▼
┌──────────────────────┐
│  Subscription        │
│     Active           │
│ • Auto-renewal on    │
└──────────────────────┘
       │
       │ (on renewal date)
       ▼
┌──────────────────────┐
│    Webhook:          │
│ subscription.charged │
│ • Creates receipt    │
│ • Updates dates      │
└──────────────────────┘
```

## FAQs

**Q: Where is the card data stored?**
A: Razorpay stores it encrypted in their PCI-compliant vault. We only store the subscription ID.

**Q: What if payment fails on renewal?**
A: Razorpay automatically retries (4-5 times over 7 days). `subscription.halted` webhook notifies us.

**Q: Can users change payment method?**
A: Yes, call Razorpay's update subscription API or ask user to cancel and re-subscribe.

**Q: What about refunds?**
A: Use Razorpay Dashboard or API to issue refunds. The payment_id is stored in `payment_history`.

**Q: How to cancel subscription?**
A: Call `razorpay-cancel-subscription` edge function (already exists in your codebase).

## Migration from Old Flow

Your old flow used `razorpay-create-order` which created orders instead of subscriptions. The new flow:

1. ✅ Creates subscription upfront (payment method is saved automatically)
2. ✅ Razorpay handles all renewals
3. ✅ Webhooks keep your database in sync
4. ✅ No manual payment collection needed

### Migration Steps
1. Deploy new edge functions
2. Update Flutter app to call `initiateSubscription`
3. Test with a small test transaction
4. Update webhook URL in Razorpay Dashboard
5. Monitor logs for 24 hours
6. Archive old `razorpay-create-order` function

---

**Need Help?**
- Razorpay Docs: https://razorpay.com/docs/payments/subscriptions/
- Webhook Events: https://razorpay.com/docs/webhooks/
