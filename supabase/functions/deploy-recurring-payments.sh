#!/bin/bash

# Deploy Professional Recurring Payment Flow to Supabase

echo "🚀 Deploying Professional Recurring Payment Flow"
echo "================================================"
echo ""

# Check if supabase CLI is installed
if ! command -v supabase &> /dev/null; then
    echo "❌ Supabase CLI not found. Install it first:"
    echo "   npm install -g supabase"
    exit 1
fi

echo "📦 Deploying edge functions..."
echo ""

# Deploy subscription creation function
echo "1️⃣  Deploying razorpay-create-subscription..."
supabase functions deploy razorpay-create-subscription
if [ $? -ne 0 ]; then
    echo "❌ Failed to deploy razorpay-create-subscription"
    exit 1
fi
echo "✅ razorpay-create-subscription deployed"
echo ""

# Deploy subscription webhook
echo "2️⃣  Deploying razorpay-subscription-webhook..."
supabase functions deploy razorpay-subscription-webhook
if [ $? -ne 0 ]; then
    echo "❌ Failed to deploy razorpay-subscription-webhook"
    exit 1
fi
echo "✅ razorpay-subscription-webhook deployed"
echo ""

echo "================================================"
echo "✅ Deployment Complete!"
echo ""
echo "📋 Next Steps:"
echo ""
echo "1. Set Razorpay secrets (if not already set):"
echo "   supabase secrets set RAZORPAY_KEY_ID=rzp_live_xxx"
echo "   supabase secrets set RAZORPAY_KEY_SECRET=your_secret"
echo "   supabase secrets set RAZORPAY_WEBHOOK_SECRET=webhook_secret"
echo ""
echo "2. Configure webhook in Razorpay Dashboard:"
echo "   URL: https://YOUR_PROJECT.supabase.co/functions/v1/razorpay-subscription-webhook"
echo "   Secret: (use same as RAZORPAY_WEBHOOK_SECRET)"
echo "   Events: subscription.*, payment.captured"
echo ""
echo "3. Test the flow:"
echo "   - Select a subscription plan in your app"
echo "   - Complete payment"
echo "   - Check Supabase logs for webhook events"
echo ""
echo "📖 Read RECURRING_PAYMENTS.md for detailed documentation"
echo ""
