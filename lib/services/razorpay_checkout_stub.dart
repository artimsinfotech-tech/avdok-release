/// Stub for non-web platforms. The web implementation uses dart:js_interop
/// which is only available in web builds.
Future<Map<String, String>?> openRazorpayCheckout({
  required String keyId,
  required String orderId,
  required int amountPaise,
  required String currency,
  required String prefillName,
  required String prefillEmail,
}) async {
  throw UnsupportedError(
    'Razorpay Checkout.js is only available on web. '
    'Use the hosted checkout page for desktop platforms.',
  );
}

Future<void> ensureRazorpayLoaded() async {}
