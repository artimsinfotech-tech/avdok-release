import "jsr:@supabase/supabase-js@2";

const HTML = `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>Avdok – Payment</title>
  <style>
    * { box-sizing: border-box; margin: 0; padding: 0; }
    body {
      font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif;
      background: #f5f5f5;
      display: flex;
      align-items: center;
      justify-content: center;
      min-height: 100vh;
      color: #222;
    }
    .card {
      background: #fff;
      border-radius: 16px;
      box-shadow: 0 4px 24px rgba(0,0,0,0.10);
      padding: 40px 36px;
      max-width: 400px;
      width: 100%;
      text-align: center;
    }
    .spinner {
      border: 4px solid #f3f3f3;
      border-top: 4px solid #222;
      border-radius: 50%;
      width: 40px;
      height: 40px;
      animation: spin 0.8s linear infinite;
      margin: 0 auto 20px;
    }
    @keyframes spin { to { transform: rotate(360deg); } }
    .icon-success { color: #22c55e; font-size: 48px; margin-bottom: 16px; }
    .icon-error { color: #ef4444; font-size: 48px; margin-bottom: 16px; }
    h2 { font-size: 20px; font-weight: 700; margin-bottom: 8px; }
    p { font-size: 14px; color: #666; line-height: 1.5; }
    .hint { margin-top: 24px; font-size: 12px; color: #aaa; }
    #status-area { display: flex; flex-direction: column; align-items: center; }
  </style>
</head>
<body>
  <div class="card">
    <div id="status-area">
      <div class="spinner"></div>
      <h2>Opening Payment Gateway&hellip;</h2>
      <p>Please wait while we redirect you to Razorpay.</p>
    </div>
    <p class="hint">You can close this tab after payment is complete.</p>
  </div>
  <script src="https://checkout.razorpay.com/v1/checkout.js"></script>
  <script>
    (function () {
      var params = new URLSearchParams(window.location.search);
      var keyId = params.get('key_id') || '';
      var orderId = params.get('order_id') || '';
      var amount = parseInt(params.get('amount') || '0', 10);
      var currency = params.get('currency') || 'INR';
      var firmName = params.get('firm_name') || 'Avdok';
      var email = params.get('email') || '';
      var paymentHistoryId = params.get('payment_history_id') || '';
      var statusArea = document.getElementById('status-area');

      function showResult(success, message) {
        statusArea.innerHTML = '';
        var icon = document.createElement('div');
        icon.className = success ? 'icon-success' : 'icon-error';
        icon.innerHTML = success ? '&#10004;' : '&#10008;';
        statusArea.appendChild(icon);
        var title = document.createElement('h2');
        title.textContent = success ? 'Payment Successful' : 'Payment Failed';
        statusArea.appendChild(title);
        var desc = document.createElement('p');
        desc.textContent = message || (success
          ? 'Your subscription has been activated. You may close this tab.'
          : 'The payment could not be completed. Please try again from the app.');
        statusArea.appendChild(desc);
      }

      if (!keyId || !orderId) {
        showResult(false, 'Missing payment details. Please try again from the app.');
        return;
      }

      var description = params.get('description') || 'Subscription Payment';
      var options = {
        key: keyId,
        name: 'Avdok',
        description: description,
        prefill: { name: firmName, email: email },
        theme: { color: '#000000' },
        notes: paymentHistoryId ? { payment_history_id: paymentHistoryId } : {},
        handler: function (response) {
          showResult(true, 'Payment ID: ' + (response.razorpay_payment_id || '-') + '. Your subscription is being activated.');
        },
        modal: {
          ondismiss: function () {
            showResult(false, 'Payment was cancelled. You may close this tab and try again from the app.');
          },
          escape: true
        }
      };

      if (orderId.startsWith('sub_')) {
        options.subscription_id = orderId;
        options.recurring = '1';
      } else {
        options.order_id = orderId;
        options.amount = String(amount);
        options.currency = currency;
      }

      try {
        var rzp = new Razorpay(options);
        rzp.on('payment.failed', function (response) {
          var errDesc = '';
          try { errDesc = response.error.description || ''; } catch (e) {}
          showResult(false, errDesc || 'Payment failed. Please try again.');
        });
        rzp.open();
      } catch (e) {
        showResult(false, 'Could not open payment gateway. Please try again from the app.');
        return;
      }

      setTimeout(function () {
        var modal = document.querySelector('.razorpay-container');
        if (!modal || modal.offsetParent === null) {
          showResult(false, 'The payment gateway could not load. Please close this tab and contact support.');
        }
      }, 6000);
    })();
  </script>
</body>
</html>`;

Deno.serve((req) => {
  return new Response(HTML, {
    headers: {
      "Content-Type": "text/html; charset=utf-8",
      "Cache-Control": "no-store",
    },
  });
});
