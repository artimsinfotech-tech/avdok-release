import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

bool _scriptLoaded = false;

Future<void> ensureRazorpayLoaded() async {
  if (_scriptLoaded) return;
  final existing = web.document.querySelector(
    'script[src*="checkout.razorpay"]',
  );
  if (existing != null) {
    _scriptLoaded = true;
    return;
  }

  final completer = Completer<void>();
  final script = web.HTMLScriptElement();
  script.src = 'https://checkout.razorpay.com/v1/checkout.js';
  script.async = true;
  script.addEventListener(
    'load',
    ((web.Event _) {
      _scriptLoaded = true;
      completer.complete();
    }).toJS,
  );
  script.addEventListener(
    'error',
    ((web.Event _) {
      completer.completeError(Exception('Failed to load Razorpay Checkout.js'));
    }).toJS,
  );
  web.document.head?.append(script);
  await completer.future;
}

/// Opens Razorpay Checkout modal and returns a map with
/// `razorpay_payment_id`, `razorpay_order_id`, `razorpay_signature`
/// on success, or `null` if the user dismissed the modal.
Future<Map<String, String>?> openRazorpayCheckout({
  required String keyId,
  required String orderId,
  required int amountPaise,
  required String currency,
  required String prefillName,
  required String prefillEmail,
}) async {
  await ensureRazorpayLoaded();

  final completer = Completer<Map<String, String>?>();

  void handler(JSObject response) {
    final paymentId = (response['razorpay_payment_id'] as JSString?)?.toDart;
    final rzpOrderId = (response['razorpay_order_id'] as JSString?)?.toDart;
    final signature = (response['razorpay_signature'] as JSString?)?.toDart;
    if (!completer.isCompleted) {
      completer.complete({
        'razorpay_payment_id': paymentId ?? '',
        'razorpay_order_id': rzpOrderId ?? orderId,
        'razorpay_signature': signature ?? '',
      });
    }
  }

  void onDismiss() {
    if (!completer.isCompleted) {
      completer.complete(null);
    }
  }

  final options = <String, dynamic>{
    'key': keyId,
    'amount': '$amountPaise',
    'currency': currency,
    'name': 'Avdok',
    'description': 'Subscription Payment',
    'order_id': orderId,
    'handler': handler.toJS,
    'modal': <String, dynamic>{
      'ondismiss': onDismiss.toJS,
      'escape': true,
    }.jsify(),
    'prefill': <String, dynamic>{
      'name': prefillName,
      'email': prefillEmail,
    }.jsify(),
    'theme': <String, dynamic>{'color': '#000000'}.jsify(),
  }.jsify()!;

  final razorpayCtor = globalContext['Razorpay'] as JSFunction?;
  if (razorpayCtor == null) {
    throw Exception('Razorpay Checkout.js not available');
  }

  final rzp = razorpayCtor.callAsConstructor(options) as JSObject;
  rzp.callMethod('open'.toJS);

  return completer.future;
}
