import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'globals.dart';

/// Result of [RazorpayService.initiatePayment] once the Razorpay order and
/// (optionally) hosted Payment Link have been created server-side.
class RazorpayPaymentContext {
  final String paymentHistoryId;
  final String? orderId;
  final String? razorpayKeyId;
  final int amountPaise;
  final String currency;
  final String? paymentLinkShortUrl;

  /// True when the plan had no cost (total_amount === 0). The server
  /// inserts a payment_history row with status: "captured" directly and
  /// the firm is already active. No hosted checkout is launched.
  final bool freePlan;

  const RazorpayPaymentContext({
    required this.paymentHistoryId,
    required this.orderId,
    required this.razorpayKeyId,
    required this.amountPaise,
    required this.currency,
    this.paymentLinkShortUrl,
    this.freePlan = false,
  });
}

enum PaymentFlowStatus {
  idle,
  creating,
  awaitingPayment,
  verifying,
  captured,
  failed,
}

class PaymentFlowState {
  final PaymentFlowStatus status;
  final String paymentHistoryId;
  final String? orderId;
  final String? errorMessage;

  const PaymentFlowState({
    this.status = PaymentFlowStatus.idle,
    this.paymentHistoryId = '',
    this.orderId,
    this.errorMessage,
  });

  PaymentFlowState copyWith({
    PaymentFlowStatus? status,
    String? paymentHistoryId,
    String? orderId,
    String? errorMessage,
  }) {
    return PaymentFlowState(
      status: status ?? this.status,
      paymentHistoryId: paymentHistoryId ?? this.paymentHistoryId,
      orderId: orderId ?? this.orderId,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }
}

class RazorpayService {
  RazorpayService._();
  static final RazorpayService instance = RazorpayService._();

  static const String _supabaseUrl = 'https://ivsqcyizadybkkhqzpwp.supabase.co';
  static final SupabaseClient _client = Supabase.instance.client;

  final ValueNotifier<PaymentFlowState> paymentState =
      ValueNotifier<PaymentFlowState>(const PaymentFlowState());

  /// Creates a Razorpay Subscription with automatic payment method collection.
  /// This is the professional recurring payment flow where Razorpay handles
  /// payment method storage and future auto-renewals.
  Future<RazorpayPaymentContext?> initiateSubscription({
    required double amount,
    required double totalAmount,
    required String billingCycle,
    required String subscriptionId,
    String? gstAmount,
    int? couponId,

    /// The code the user typed: the server only applies [couponId] with it.
    String? couponCode,
    double? originalAmount,
    String? gstNumber,
    String? billedTo,

    /// When renewing the same plan, pass the current paid_upto_date so the
    /// edge function starts billing from the day after expiry instead of today.
    DateTime? renewFrom,
  }) async {
    paymentState.value = const PaymentFlowState(
      status: PaymentFlowStatus.creating,
    );

    try {
      final firmId = Globals.firmDetails?.id;
      if (firmId == null) {
        throw Exception('No firm details available');
      }

      // Check if it's a free plan (totalAmount = 0)
      if (totalAmount == 0) {
        // Call the old endpoint for free plans
        final response = await _client.functions.invoke(
          'razorpay-create-order',
          body: {
            'amount': 0,
            'total_amount': 0,
            'billing_cycle': billingCycle.toLowerCase(),
            'auto_renew': false,
            'subscription_id': subscriptionId,
            'firm_id': firmId,
            'coupon_id': ?couponId,
            'coupon_code': ?couponCode,
            'original_amount': ?originalAmount,
            'gst_number': ?gstNumber,
            'billed_to': ?billedTo,
            if (renewFrom != null)
              'renew_from': renewFrom.toIso8601String().substring(0, 10),
          },
        );

        if (response.status != 200) {
          throw Exception('Failed to activate free plan');
        }

        final data = response.data as Map<String, dynamic>?;
        if (data == null) throw Exception('Empty response from server');

        paymentState.value = PaymentFlowState(
          status: PaymentFlowStatus.captured,
          paymentHistoryId: data['payment_history_id'] as String,
        );

        return RazorpayPaymentContext(
          paymentHistoryId: data['payment_history_id'] as String,
          orderId: null,
          razorpayKeyId: null,
          amountPaise: 0,
          currency: 'INR',
          paymentLinkShortUrl: null,
          freePlan: true,
        );
      }

      // Paid plan: create Razorpay subscription (auto_renew always true)
      final response = await _client.functions.invoke(
        'razorpay-create-order',
        body: {
          'amount': amount,
          'total_amount': totalAmount,
          'billing_cycle': billingCycle.toLowerCase(),
          'auto_renew': false,
          'subscription_id': subscriptionId,
          'firm_id': firmId,
          'gst_amount': gstAmount,
          if (Globals.userDetails?.phoneNumber != null)
            'contact': Globals.userDetails!.phoneNumber,
          'coupon_id': ?couponId,
          'coupon_code': ?couponCode,
          'original_amount': ?originalAmount,
          'gst_number': ?gstNumber,
          'billed_to': ?billedTo,
          if (renewFrom != null)
            'renew_from': renewFrom.toIso8601String().substring(0, 10),
        },
      );

      if (response.status != 200) {
        final errBody = response.data;
        final msg = errBody is Map
            ? (errBody['error'] as String?) ?? 'Unknown error'
            : 'Edge function returned status ${response.status}';
        throw Exception(msg);
      }

      final data = response.data as Map<String, dynamic>?;
      if (data == null) throw Exception('Empty response from server');

      final paymentHistoryId = data['payment_history_id'] as String;
      final subscriptionIdRzp =
          data['order_id'] as String?; // This will be sub_xxx for subscriptions
      final razorpayKeyId = data['razorpay_key_id'] as String?;
      final amountPaise = (data['amount_paise'] as int?) ?? 0;
      final currency = (data['currency'] as String?) ?? 'INR';
      final checkoutUrl = data['payment_link_short_url'] as String?;

      paymentState.value = PaymentFlowState(
        status: PaymentFlowStatus.awaitingPayment,
        paymentHistoryId: paymentHistoryId,
        orderId: subscriptionIdRzp,
      );

      return RazorpayPaymentContext(
        paymentHistoryId: paymentHistoryId,
        orderId: subscriptionIdRzp,
        razorpayKeyId: razorpayKeyId,
        amountPaise: amountPaise,
        currency: currency,
        paymentLinkShortUrl: checkoutUrl,
        freePlan: false,
      );
    } catch (e) {
      debugPrint('RazorpayService.initiateSubscription error: $e');
      paymentState.value = PaymentFlowState(
        status: PaymentFlowStatus.failed,
        errorMessage: e.toString(),
      );
      return null;
    }
  }

  /// Opens the Razorpay checkout for an already-created
  /// [RazorpayPaymentContext]. The caller is expected to have shown any
  /// "Waiting for Payment" UI (e.g. PaymentConfirmationDialog) BEFORE
  /// invoking this, so the user sees the dialog first and the browser
  /// opens second. For free plans, this is a no-op — the row is already
  /// captured server-side.
  Future<void> launchHostedCheckout(RazorpayPaymentContext ctx) async {
    if (ctx.freePlan) {
      return;
    }
    if (_useHostedCheckout) {
      await _handleHostedCheckout(
        paymentLinkShortUrl: ctx.paymentLinkShortUrl,
        keyId: ctx.razorpayKeyId ?? '',
        orderId: ctx.orderId ?? '',
        amountPaise: ctx.amountPaise,
        currency: ctx.currency,
        paymentHistoryId: ctx.paymentHistoryId,
      );
    } else {
      await _handleDesktopCheckout(
        keyId: ctx.razorpayKeyId ?? '',
        orderId: ctx.orderId ?? '',
        amountPaise: ctx.amountPaise,
        currency: ctx.currency,
        paymentHistoryId: ctx.paymentHistoryId,
        paymentLinkShortUrl: ctx.paymentLinkShortUrl,
      );
    }
  }

  /// Returns true when the current platform is one of the desktop or web
  /// targets that should open the official Razorpay hosted payment page
  /// (payment link) instead of the Supabase-hosted wrapper.
  bool get _useHostedCheckout {
    if (kIsWeb) return true;
    return defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.windows;
  }

  /// True on iOS and Android, where checkout is rendered inside a full-screen
  /// in-app WebView (see PaymentWebViewPage) instead of handing off to the
  /// system browser. Callers should check this and push the WebView page
  /// rather than calling [launchHostedCheckout].
  bool get useInAppWebView {
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
  }

  /// True on macOS, Windows and web, where checkout is rendered inside a
  /// phone-sized non-dismissable dialog (see PaymentCheckoutDialog) backed by
  /// the `webview_all` plugin. Callers should check this and show that dialog
  /// rather than calling [launchHostedCheckout].
  ///
  /// Note that on web the embedded frame may be refused by Razorpay's framing
  /// headers; PaymentCheckoutDialog offers an "Open in browser" escape hatch
  /// for that case.
  bool get useInAppCheckoutDialog {
    if (kIsWeb) return true;
    return defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.windows;
  }

  /// Opens [uri] in the user's real browser. Used as the web fallback when
  /// the embedded checkout frame cannot render.
  Future<void> openCheckoutInBrowser(Uri uri) async {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  /// Builds the URL to load for [ctx] — the Razorpay hosted payment link
  /// when the server created one, otherwise the Supabase-hosted checkout
  /// wrapper page. Used by the in-app WebView on mobile.
  Uri buildCheckoutUri(RazorpayPaymentContext ctx) {
    final shortUrl = ctx.paymentLinkShortUrl;
    if (shortUrl != null && shortUrl.isNotEmpty) {
      return Uri.parse(shortUrl);
    }
    return Uri.parse(
      '$_supabaseUrl/functions/v1/razorpay-checkout-page'
      '?key_id=${Uri.encodeComponent(ctx.razorpayKeyId ?? '')}'
      '&order_id=${Uri.encodeComponent(ctx.orderId ?? '')}'
      '&amount=${ctx.amountPaise}'
      '&currency=${Uri.encodeComponent(ctx.currency)}'
      '&payment_history_id=${Uri.encodeComponent(ctx.paymentHistoryId)}'
      '&firm_name=${Uri.encodeComponent(Globals.firmDetails?.firmName ?? '')}'
      '&email=${Uri.encodeComponent(Globals.userDetails?.email ?? '')}',
    );
  }

  /// Opens the official Razorpay hosted payment page (short_url from a
  /// Payment Link). Used on macOS, Windows, and web. On success the webhook
  /// updates payment_history and the PaymentConfirmationDialog picks it up
  /// via Realtime; on failure (e.g. link creation failed server-side) we fall
  /// back to the Supabase-hosted wrapper page.
  Future<void> _handleHostedCheckout({
    required String? paymentLinkShortUrl,
    required String keyId,
    required String orderId,
    required int amountPaise,
    required String currency,
    required String paymentHistoryId,
  }) async {
    if (paymentLinkShortUrl != null && paymentLinkShortUrl.isNotEmpty) {
      final url = Uri.parse(paymentLinkShortUrl);
      if (await canLaunchUrl(url)) {
        await launchUrl(url, mode: LaunchMode.externalApplication);
        return;
      }
    }
    // Fallback to checkout page if no short URL
    await _handleDesktopCheckout(
      keyId: keyId,
      orderId: orderId,
      amountPaise: amountPaise,
      currency: currency,
      paymentHistoryId: paymentHistoryId,
      paymentLinkShortUrl: null,
    );
  }

  Future<void> _handleDesktopCheckout({
    required String keyId,
    required String orderId,
    required int amountPaise,
    required String currency,
    required String paymentHistoryId,
    String? paymentLinkShortUrl,
  }) async {
    final Uri checkoutUrl;
    if (paymentLinkShortUrl != null && paymentLinkShortUrl.isNotEmpty) {
      checkoutUrl = Uri.parse(paymentLinkShortUrl);
    } else {
      checkoutUrl = Uri.parse(
        '$_supabaseUrl/functions/v1/razorpay-checkout-page'
        '?key_id=${Uri.encodeComponent(keyId)}'
        '&order_id=${Uri.encodeComponent(orderId)}'
        '&amount=$amountPaise'
        '&currency=${Uri.encodeComponent(currency)}'
        '&payment_history_id=${Uri.encodeComponent(paymentHistoryId)}'
        '&firm_name=${Uri.encodeComponent(Globals.firmDetails?.firmName ?? '')}'
        '&email=${Uri.encodeComponent(Globals.userDetails?.email ?? '')}',
      );
    }
    if (await canLaunchUrl(checkoutUrl)) {
      await launchUrl(checkoutUrl, mode: LaunchMode.externalApplication);
    } else {
      throw Exception('Could not open checkout page in browser');
    }
  }

  /// Aborts an in-flight payment server-side by invoking the
  /// `razorpay-cancel-payment` edge function. Returns true when the function
  /// reported success. Safe to call more than once — the function is
  /// idempotent for an already-cancelled payment_history row.
  Future<bool> cancelPayment(
    String paymentHistoryId, {
    String reason = 'user_cancelled',
  }) async {
    try {
      await _client.functions.invoke(
        'razorpay-cancel-payment',
        body: {'payment_history_id': paymentHistoryId, 'reason': reason},
      );
      return true;
    } catch (e) {
      debugPrint('RazorpayService.cancelPayment failed: $e');
      return false;
    }
  }

  /// Resolves a payable checkout URL for an EXISTING pending `payment_history`
  /// row, so the payment history list can offer "Continue to Pay".
  ///
  /// This has to round-trip through the `razorpay-resume-payment` edge function
  /// because the row only stores `razorpay_payment_link_id` (a `plink_...`
  /// identifier). Razorpay's payable address is the link's `short_url`, which
  /// is a random slug that cannot be derived from the id — resolving it needs
  /// the key secret. The client also never holds `RAZORPAY_KEY_ID`, which the
  /// hosted checkout wrapper requires.
  ///
  /// Returns a [ResumePaymentResult]. When [ResumePaymentResult.checkoutUrl] is
  /// null the payment is no longer payable and the caller should refresh its
  /// list instead of opening a checkout.
  Future<ResumePaymentResult> resumePayment(String paymentHistoryId) async {
    try {
      final res = await _client.functions.invoke(
        'razorpay-resume-payment',
        body: {'payment_history_id': paymentHistoryId},
      );
      final data = res.data;
      if (data is! Map) {
        return const ResumePaymentResult(
          errorMessage: 'Unexpected response from server',
        );
      }
      if (data['ok'] == true) {
        final url = data['checkout_url'] as String?;
        if (url != null && url.isNotEmpty) {
          return ResumePaymentResult(checkoutUrl: url);
        }
        return const ResumePaymentResult(
          errorMessage: 'Server did not return a checkout URL',
        );
      }
      // Not payable any more — either the local row already reached a terminal
      // state, or Razorpay reports the link as paid/cancelled/expired.
      if (data['already_terminal'] == true || data['link_dead'] == true) {
        return ResumePaymentResult(
          noLongerPayable: true,
          status: (data['link_status'] ?? data['status']) as String?,
        );
      }
      return ResumePaymentResult(
        errorMessage:
            (data['error'] as String?) ?? 'Could not resume this payment',
      );
    } catch (e) {
      debugPrint('RazorpayService.resumePayment failed: $e');
      return const ResumePaymentResult(
        errorMessage: 'Could not reach the payment server',
      );
    }
  }

  void reset() {
    paymentState.value = const PaymentFlowState();
  }
}

/// Outcome of [RazorpayService.resumePayment].
class ResumePaymentResult {
  /// A payable checkout URL, when the payment can still be completed.
  final String? checkoutUrl;

  /// True when the payment is already settled, cancelled or expired.
  final bool noLongerPayable;

  /// The status reported for a [noLongerPayable] payment, when known.
  final String? status;

  /// Set when the lookup itself failed.
  final String? errorMessage;

  const ResumePaymentResult({
    this.checkoutUrl,
    this.noLongerPayable = false,
    this.status,
    this.errorMessage,
  });

  bool get isSuccess => checkoutUrl != null && checkoutUrl!.isNotEmpty;
}
