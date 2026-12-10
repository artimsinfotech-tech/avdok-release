import 'package:avdok/Global/widgets/app_back_button.dart';
import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_all/webview_all.dart';

import '../../../services/razorpay_service.dart';

/// Outcome of an in-app checkout session.
enum PaymentWebViewResult {
  /// Payment was captured — the firm is now active.
  success,

  /// Razorpay reported a failed payment.
  failed,

  /// The user backed out and confirmed cancellation.
  cancelled,

  /// The page was closed without a terminal signal. The caller should fall
  /// back to polling / the confirmation dialog.
  unknown,
}

/// Full-screen in-app checkout for iOS and Android.
///
/// Instead of handing the user off to the system browser, the Razorpay hosted
/// payment page is rendered in a [WebViewWidget]. The page closes itself as
/// soon as the payment reaches a terminal state, which it learns from two
/// independent signals:
///
///  1. Supabase Realtime on the `payment_history` row — authoritative, and the
///     same signal the desktop confirmation dialog listens to.
///  2. Navigation URLs — a faster, best-effort hint from Razorpay's redirect.
///
/// Tapping back (app bar or system gesture) asks for confirmation and, once
/// confirmed, invokes the `razorpay-cancel-payment` edge function before
/// popping.
class PaymentWebViewPage extends StatefulWidget {
  final String paymentHistoryId;
  final Uri checkoutUrl;
  final double amount;
  final String billingCycle;

  const PaymentWebViewPage({
    super.key,
    required this.paymentHistoryId,
    required this.checkoutUrl,
    required this.amount,
    required this.billingCycle,
  });

  @override
  State<PaymentWebViewPage> createState() => _PaymentWebViewPageState();
}

class _PaymentWebViewPageState extends State<PaymentWebViewPage> {
  late final WebViewController _controller;
  RealtimeChannel? _statusChannel;

  bool _isLoading = true;
  int _progress = 0;
  bool _isCancelling = false;

  /// Guards against popping twice (e.g. realtime and URL detection racing).
  bool _closed = false;

  /// True while the cancel confirmation is on screen. Set synchronously before
  /// the dialog is shown so repeated taps on back cannot stack confirmations.
  bool _confirmingCancel = false;

  /// URL schemes that belong to external payment apps. A WebView cannot load
  /// these, so they are forwarded to the OS instead.
  static const _externalSchemes = <String>{
    'upi',
    'tez',
    'phonepe',
    'paytm',
    'paytmmp',
    'gpay',
    'bhim',
    'credpay',
    'intent',
    'mailto',
    'tel',
  };

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (progress) {
            if (!mounted) return;
            setState(() => _progress = progress);
          },
          onPageStarted: (url) {
            if (!mounted) return;
            setState(() => _isLoading = true);
            _inspectUrl(url);
          },
          onPageFinished: (url) {
            if (!mounted) return;
            setState(() => _isLoading = false);
            _inspectUrl(url);
          },
          onNavigationRequest: (request) {
            final uri = Uri.tryParse(request.url);
            if (uri != null && _externalSchemes.contains(uri.scheme)) {
              _openExternally(uri);
              return NavigationDecision.prevent;
            }
            _inspectUrl(request.url);
            return NavigationDecision.navigate;
          },
          onWebResourceError: (error) {
            // Sub-resource failures are common on payment pages (analytics,
            // fonts). Only surface a hard failure of the main document.
            if (!mounted) return;
            if (error.isForMainFrame ?? false) {
              setState(() => _isLoading = false);
            }
          },
        ),
      )
      ..loadRequest(widget.checkoutUrl);

    _subscribeToStatus();
  }

  @override
  void dispose() {
    _statusChannel?.unsubscribe();
    super.dispose();
  }

  Future<void> _openExternally(Uri uri) async {
    try {
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } catch (_) {
      // A missing UPI app is not fatal — the user can pick another method.
    }
  }

  /// Watches the `payment_history` row so the page can close the instant the
  /// webhook records a terminal status.
  void _subscribeToStatus() {
    _statusChannel = Supabase.instance.client
        .channel('payment_webview_${widget.paymentHistoryId}')
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'payment_history',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: widget.paymentHistoryId,
          ),
          callback: (payload) {
            final status = payload.newRecord['status'] as String?;
            if (status == null) return;
            switch (status) {
              case 'captured':
                _finish(PaymentWebViewResult.success);
                break;
              case 'failed':
                _finish(PaymentWebViewResult.failed);
                break;
              case 'cancelled':
                _finish(PaymentWebViewResult.cancelled);
                break;
            }
          },
        )
        .subscribe();
  }

  /// Best-effort terminal detection from the redirect URL, so the page can
  /// close without waiting for the webhook round-trip.
  void _inspectUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return;

    final params = uri.queryParameters;
    final haystack = url.toLowerCase();

    // Razorpay appends razorpay_payment_id on a successful redirect.
    if (params.containsKey('razorpay_payment_id')) {
      _finish(PaymentWebViewResult.success);
      return;
    }

    final status = (params['payment_status'] ?? params['status'] ?? '')
        .toLowerCase();
    if (status == 'paid' || status == 'captured' || status == 'success') {
      _finish(PaymentWebViewResult.success);
      return;
    }
    if (status == 'failed' || status == 'failure') {
      _finish(PaymentWebViewResult.failed);
      return;
    }
    if (status == 'cancelled' || status == 'canceled') {
      _finish(PaymentWebViewResult.cancelled);
      return;
    }

    if (haystack.contains('payment_failed') ||
        haystack.contains('payment-failed')) {
      _finish(PaymentWebViewResult.failed);
    }
  }

  /// Pops the page exactly once with [result].
  void _finish(PaymentWebViewResult result) {
    if (_closed || !mounted) return;
    _closed = true;
    Navigator.of(context).pop(result);
  }

  /// Asks for confirmation, cancels server-side, then closes.
  Future<void> _confirmCancel() async {
    if (_isCancelling || _closed || _confirmingCancel) return;

    // Set synchronously — the await below would otherwise let a second tap
    // through before _isCancelling is raised, stacking confirmation dialogs on
    // top of each other so the screen looks frozen.
    _confirmingCancel = true;

    final bool? shouldCancel;
    try {
      shouldCancel = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => _CancelPaymentDialog(
          amount: widget.amount,
          billingCycle: widget.billingCycle,
        ),
      );
    } finally {
      _confirmingCancel = false;
    }

    if (shouldCancel != true || !mounted) return;

    setState(() => _isCancelling = true);

    final ok = await RazorpayService.instance.cancelPayment(
      widget.paymentHistoryId,
      reason: 'user_cancelled',
    );

    if (!mounted) return;
    setState(() => _isCancelling = false);

    // Even when the edge function call fails the user has clearly abandoned
    // checkout, so leave the page. The caller reconciles the real status.
    _finish(ok ? PaymentWebViewResult.cancelled : PaymentWebViewResult.unknown);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return PopScope(
      // Never let the OS pop directly — cancellation must be confirmed and
      // the server told about it first.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmCancel();
      },
      child: PhoneScaffold(
        backgroundColor: colorScheme.surface,
        appBar: AppBar(
          backgroundColor: colorScheme.surface,
          elevation: 0,
          leading: AppBackButton(
            tooltip: 'Cancel payment',
            enabled: !_isCancelling,
            onPressed: _confirmCancel,
          ),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Secure Payment',
                style: textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: colorScheme.onSurface,
                ),
              ),
              Row(
                children: [
                  Icon(
                    Icons.lock_rounded,
                    size: 11,
                    color: Colors.green.shade600,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '₹${widget.amount.toStringAsFixed(2)} · ${widget.billingCycle}',
                    style: textTheme.labelSmall?.copyWith(
                      color: colorScheme.onSurface.withValues(alpha: 0.6),
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ],
          ),
          bottom: _isLoading
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(2),
                  child: LinearProgressIndicator(
                    value: _progress == 0 ? null : _progress / 100,
                    minHeight: 2,
                    backgroundColor: Colors.transparent,
                  ),
                )
              : null,
        ),
        body: Stack(
          children: [
            WebViewWidget(controller: _controller),
            if (_isCancelling)
              Positioned.fill(
                child: ColoredBox(
                  color: colorScheme.surface.withValues(alpha: 0.85),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(
                          width: 28,
                          height: 28,
                          child: CircularProgressIndicator(strokeWidth: 2.4),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'Cancelling payment…',
                          style: textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onSurface.withValues(alpha: 0.7),
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Confirmation shown before abandoning an in-flight payment.
class _CancelPaymentDialog extends StatelessWidget {
  final double amount;
  final String billingCycle;

  const _CancelPaymentDialog({
    required this.amount,
    required this.billingCycle,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      backgroundColor: colorScheme.surface,
      title: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: colorScheme.error.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              Icons.warning_amber_rounded,
              color: colorScheme.error,
              size: 20,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              'Cancel payment?',
              style: textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Your payment of ₹${amount.toStringAsFixed(2)} ($billingCycle) is not '
            'complete yet. If you leave now the payment will be cancelled and '
            'no amount will be charged.',
            style: textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurface.withValues(alpha: 0.7),
              height: 1.4,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'If money has already left your account, do not cancel — wait for '
            'the confirmation instead.',
            style: textTheme.bodySmall?.copyWith(
              color: colorScheme.error,
              fontWeight: FontWeight.w600,
              height: 1.35,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(
            'Keep paying',
            style: textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w600,
              color: colorScheme.onSurface.withValues(alpha: 0.7),
            ),
          ),
        ),
        ElevatedButton(
          onPressed: () => Navigator.of(context).pop(true),
          style: ElevatedButton.styleFrom(
            backgroundColor: colorScheme.error,
            foregroundColor: colorScheme.onError,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          child: const Text('Yes, cancel'),
        ),
      ],
    );
  }
}
