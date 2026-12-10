import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:webview_all/webview_all.dart';

import '../../../services/razorpay_service.dart';

/// Outcome of an in-app checkout session on macOS, Windows and web.
enum PaymentCheckoutResult {
  /// Payment was captured — the subscription is active.
  success,

  /// Razorpay reported a failed payment.
  failed,

  /// The user confirmed cancellation, or the session was abandoned.
  cancelled,

  /// The user asked to start the whole payment flow again.
  retry,

  /// Closed without a terminal signal. The caller should reconcile.
  unknown,
}

Future<PaymentCheckoutResult?> showPaymentCheckoutDialog(
  BuildContext context, {
  required String paymentHistoryId,
  required Uri checkoutUrl,
  required double amount,
  required String billingCycle,
}) {
  return showDialog<PaymentCheckoutResult>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PaymentCheckoutDialog(
      paymentHistoryId: paymentHistoryId,
      checkoutUrl: checkoutUrl,
      amount: amount,
      billingCycle: billingCycle,
    ),
  );
}

/// Non-dismissable, phone-sized checkout dialog for macOS, Windows and web.
///
/// Replaces the browser hand-off plus [PaymentConfirmationDialog] pair on those
/// platforms: the Razorpay page is rendered inline via `webview_all`, and the
/// terminal status is shown in the same shell.
///
/// Status is resolved from three sources, strongest first:
///  1. Supabase Realtime on the `payment_history` row — authoritative.
///  2. An 8s poll, in case the Realtime socket drops.
///  3. Navigation URLs, a fast best-effort hint. Unavailable on web, where the
///     embedded frame is cross-origin.
///
/// A 15 minute abandonment timeout marks the row cancelled server-side, keeping
/// the safety net the old confirmation dialog provided.
class PaymentCheckoutDialog extends StatefulWidget {
  final String paymentHistoryId;
  final Uri checkoutUrl;
  final double amount;
  final String billingCycle;

  const PaymentCheckoutDialog({
    super.key,
    required this.paymentHistoryId,
    required this.checkoutUrl,
    required this.amount,
    required this.billingCycle,
  });

  @override
  State<PaymentCheckoutDialog> createState() => _PaymentCheckoutDialogState();
}

class _PaymentCheckoutDialogState extends State<PaymentCheckoutDialog> {
  static final SupabaseClient _client = Supabase.instance.client;

  /// Roughly a mid-size phone viewport, clamped to the window in [build].
  static const double _phoneWidth = 435;
  static const double _phoneHeight = 650;

  static const Duration _pollInterval = Duration(seconds: 8);
  static const Duration _abandonmentTimeout = Duration(minutes: 15);

  /// How long to wait for the embedded frame to show signs of life before
  /// offering the browser fallback. Only relevant on web, where Razorpay's
  /// framing headers can block rendering outright.
  static const Duration _frameProbeTimeout = Duration(seconds: 8);

  WebViewController? _controller;
  RealtimeChannel? _channel;

  Timer? _pollTimer;
  Timer? _abandonmentTimer;
  Timer? _countdownTimer;
  Timer? _frameProbeTimer;

  String _status = 'created';
  String? _errorDescription;

  bool _isLoading = true;
  bool _isCancelling = false;
  bool _cancelRequested = false;

  /// True while the cancel confirmation is on screen. Set synchronously before
  /// the dialog is shown so repeated taps on the back / Cancel Payment buttons
  /// cannot stack multiple confirmations on top of each other.
  bool _confirmingCancel = false;
  bool _disposed = false;
  bool _frameBlocked = false;
  bool _controllerFailed = false;

  DateTime? _countdownStartedAt;
  Duration _remainingTime = _abandonmentTimeout;

  bool get _isTerminal =>
      _status == 'captured' || _status == 'failed' || _status == 'cancelled';

  @override
  void initState() {
    super.initState();
    _countdownStartedAt = DateTime.now();
    _initController();
    _refreshStatus();
    _subscribeToChanges();
    _pollTimer = Timer.periodic(_pollInterval, (_) => _refreshStatus());
    _abandonmentTimer = Timer(_abandonmentTimeout, _handleAbandonment);
    _startCountdown();
    _frameProbeTimer = Timer(_frameProbeTimeout, () {
      if (_disposed || !mounted) return;
      // Still nothing rendered — most likely the frame was refused.
      if (_isLoading && !_isTerminal) {
        setState(() => _frameBlocked = true);
      }
    });
  }

  void _initController() {
    try {
      _controller = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setNavigationDelegate(
          NavigationDelegate(
            onProgress: (_) {
              if (_disposed || !mounted) return;
              if (_frameBlocked) setState(() => _frameBlocked = false);
            },
            onPageStarted: (url) {
              if (_disposed || !mounted) return;
              setState(() => _isLoading = true);
              _inspectUrl(url);
            },
            onPageFinished: (url) {
              if (_disposed || !mounted) return;
              setState(() {
                _isLoading = false;
                _frameBlocked = false;
              });
              _inspectUrl(url);
            },
            onUrlChange: (change) {
              final url = change.url;
              if (url != null) _inspectUrl(url);
            },
            onWebResourceError: (error) {
              if (_disposed || !mounted) return;
              debugPrint(
                'PaymentCheckoutDialog web resource error: '
                '${error.errorCode} ${error.description}',
              );
              // Don't call it blocked while something is still rendering; the
              // probe timer covers the genuinely-empty case.
              if (_isLoading && !_isTerminal) {
                setState(() => _frameBlocked = true);
              }
            },
          ),
        )
        ..loadRequest(widget.checkoutUrl);
    } catch (e) {
      // No webview implementation for this platform, or it failed to attach.
      debugPrint('PaymentCheckoutDialog controller init failed: $e');
      _controllerFailed = true;
      _frameBlocked = true;
    }
  }

  /// Re-fetches the row. Initial load plus the polling fallback.
  Future<void> _refreshStatus() async {
    if (_disposed || !mounted || _isTerminal) return;
    try {
      final row = await _client
          .from('payment_history')
          .select('status, error_code, error_description')
          .eq('id', widget.paymentHistoryId)
          .maybeSingle();

      if (_disposed || !mounted) return;
      if (row != null) {
        setState(() {
          _status = (row['status'] as String?) ?? 'created';
          _errorDescription = row['error_description'] as String?;
        });
      }
      if (_isTerminal) _stopTimers();
    } catch (e) {
      debugPrint('PaymentCheckoutDialog fetch status error: $e');
    }
  }

  void _subscribeToChanges() {
    _channel = _client
        .channel('payment_checkout_${widget.paymentHistoryId}')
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
            if (_disposed || !mounted) return;
            final updated = payload.newRecord;
            if (updated.isEmpty) return;
            setState(() {
              _status = (updated['status'] as String?) ?? _status;
              _errorDescription = updated['error_description'] as String?;
            });
            if (_isTerminal) _stopTimers();
          },
        )
        .subscribe();
  }

  /// Best-effort terminal detection from the redirect URL. Never fires on web,
  /// where the cross-origin frame's location is not readable.
  void _inspectUrl(String url) {
    if (_isTerminal) return;
    final uri = Uri.tryParse(url);
    if (uri == null) return;

    final params = uri.queryParameters;
    if (params.containsKey('razorpay_payment_id')) {
      _applyLocalStatus('captured');
      return;
    }

    final status = (params['payment_status'] ?? params['status'] ?? '')
        .toLowerCase();
    if (status == 'paid' || status == 'captured' || status == 'success') {
      _applyLocalStatus('captured');
    } else if (status == 'failed' || status == 'failure') {
      _applyLocalStatus('failed');
    } else if (status == 'cancelled' || status == 'canceled') {
      _applyLocalStatus('cancelled');
    } else if (url.toLowerCase().contains('payment_failed')) {
      _applyLocalStatus('failed');
    }
  }

  void _applyLocalStatus(String status) {
    if (_disposed || !mounted || _isTerminal) return;
    setState(() => _status = status);
    _stopTimers();
    // Confirm against the server — the URL is only a hint.
    _refreshStatusAfterHint();
  }

  Future<void> _refreshStatusAfterHint() async {
    await Future<void>.delayed(const Duration(seconds: 2));
    if (_disposed || !mounted) return;
    try {
      final row = await _client
          .from('payment_history')
          .select('status, error_description')
          .eq('id', widget.paymentHistoryId)
          .maybeSingle();
      if (_disposed || !mounted || row == null) return;
      final serverStatus = row['status'] as String?;
      if (serverStatus == 'captured' ||
          serverStatus == 'failed' ||
          serverStatus == 'cancelled') {
        setState(() {
          _status = serverStatus!;
          _errorDescription = row['error_description'] as String?;
        });
      }
    } catch (_) {
      // Keep the optimistic status; the poll timer is already stopped.
    }
  }

  void _startCountdown() {
    _countdownTimer?.cancel();
    _countdownStartedAt ??= DateTime.now();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_disposed || !mounted || _isTerminal) {
        _countdownTimer?.cancel();
        _countdownTimer = null;
        return;
      }
      final elapsed = DateTime.now().difference(_countdownStartedAt!);
      final remaining = _abandonmentTimeout - elapsed;
      final next = remaining < Duration.zero ? Duration.zero : remaining;
      if (next != _remainingTime) {
        setState(() => _remainingTime = next);
      }
      if (next == Duration.zero) {
        _countdownTimer?.cancel();
        _countdownTimer = null;
      }
    });
  }

  void _stopTimers() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _abandonmentTimer?.cancel();
    _abandonmentTimer = null;
    _countdownTimer?.cancel();
    _countdownTimer = null;
    _frameProbeTimer?.cancel();
    _frameProbeTimer = null;
  }

  /// Fired when the user leaves checkout open past [_abandonmentTimeout].
  Future<void> _handleAbandonment() async {
    if (_disposed || _isTerminal || _cancelRequested) return;
    _cancelRequested = true;
    debugPrint(
      'PaymentCheckoutDialog: abandonment timeout for ${widget.paymentHistoryId}',
    );

    await RazorpayService.instance.cancelPayment(
      widget.paymentHistoryId,
      reason: 'abandoned',
    );

    if (_disposed || !mounted) return;
    setState(() {
      _status = 'cancelled';
      _errorDescription =
          "We didn't receive a response from the payment gateway. "
          'No charges were made. You can close this and try again.';
    });
    _stopTimers();
  }

  /// Back button / Cancel Payment — confirm, cancel server-side, then show the
  /// cancelled state.
  Future<void> _handleUserCancel() async {
    if (_disposed ||
        _isTerminal ||
        _cancelRequested ||
        _isCancelling ||
        _confirmingCancel) {
      return;
    }

    // Native platform views can remain above Flutter routes and consume the
    // confirmation dialog's pointer events. Rebuild without the WebView and
    // wait for that frame before presenting the confirmation route.
    setState(() => _confirmingCancel = true);
    await WidgetsBinding.instance.endOfFrame;

    if (_disposed || !mounted) return;

    final bool? confirmed;
    try {
      confirmed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => _CancelPaymentConfirmDialog(
          amount: widget.amount,
          billingCycle: widget.billingCycle,
        ),
      );
    } finally {
      if (!_disposed && mounted) {
        setState(() => _confirmingCancel = false);
      }
    }

    if (confirmed != true || _disposed || !mounted) return;

    setState(() => _isCancelling = true);
    _cancelRequested = true;

    await RazorpayService.instance.cancelPayment(
      widget.paymentHistoryId,
      reason: 'user_cancelled',
    );

    if (_disposed || !mounted) return;
    setState(() {
      _status = 'cancelled';
      _errorDescription = 'The payment was cancelled. No charges were made.';
      _isCancelling = false;
    });
    _stopTimers();
  }

  Future<void> _openInBrowser() async {
    try {
      await RazorpayService.instance.openCheckoutInBrowser(widget.checkoutUrl);
    } catch (e) {
      debugPrint('PaymentCheckoutDialog openInBrowser failed: $e');
    }
  }

  void _close() {
    if (_disposed || !mounted) return;
    final result = switch (_status) {
      'captured' => PaymentCheckoutResult.success,
      'failed' => PaymentCheckoutResult.failed,
      'cancelled' => PaymentCheckoutResult.cancelled,
      _ => PaymentCheckoutResult.unknown,
    };
    Navigator.of(context).pop(result);
  }

  @override
  void dispose() {
    _disposed = true;
    _stopTimers();
    _channel?.unsubscribe();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final isDark = theme.brightness == Brightness.dark;
    final media = MediaQuery.of(context).size;

    // Phone-sized, but never larger than the window.
    final width = _phoneWidth.clamp(280.0, media.width - 48).toDouble();
    final height = _phoneHeight.clamp(420.0, media.height - 48).toDouble();

    return PopScope(
      // Escape / system back must go through the cancel confirmation.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_isTerminal) {
          _close();
        } else {
          _handleUserCancel();
        }
      },
      child: Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(24),
        child: Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : Colors.black.withValues(alpha: 0.06),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.5 : 0.15),
                blurRadius: 48,
                offset: const Offset(0, 16),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              _buildHeader(colorScheme, textTheme),
              Divider(
                height: 1,
                color: isDark
                    ? Colors.white.withValues(alpha: 0.07)
                    : Colors.black.withValues(alpha: 0.06),
              ),
              Expanded(
                child: _isTerminal
                    ? _buildTerminalPanel(colorScheme, textTheme, isDark)
                    : _buildWebViewArea(colorScheme, textTheme, isDark),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(ColorScheme colorScheme, TextTheme textTheme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 8, 12, 8),
      child: Row(
        children: [
          IconButton(
            icon: Icon(
              Icons.arrow_back_ios_new_rounded,
              size: 18,
              color: colorScheme.onSurface,
            ),
            tooltip: _isTerminal ? 'Close' : 'Cancel payment',
            onPressed: _isCancelling
                ? null
                : _isTerminal
                ? _close
                : _handleUserCancel,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Secure Payment',
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: colorScheme.onSurface,
                  ),
                ),
                Row(
                  children: [
                    Icon(
                      Icons.lock_rounded,
                      size: 10,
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
          ),
          if (!_isTerminal && !_frameBlocked)
            IconButton(
              icon: Icon(
                Icons.open_in_new_rounded,
                size: 16,
                color: colorScheme.onSurface.withValues(alpha: 0.5),
              ),
              tooltip: 'Open in browser instead',
              onPressed: _openInBrowser,
            ),
        ],
      ),
    );
  }

  Widget _buildWebViewArea(
    ColorScheme colorScheme,
    TextTheme textTheme,
    bool isDark,
  ) {
    // Completely unmount the native platform view while another dialog is on
    // top. IgnorePointer is insufficient for platform views on some desktop
    // embedders because they can still receive native pointer events.
    if (_confirmingCancel) {
      return ColoredBox(color: colorScheme.surface);
    }

    if (_frameBlocked || _controllerFailed || _controller == null) {
      return _buildBrowserFallback(colorScheme, textTheme);
    }

    return Stack(
      children: [
        Positioned.fill(child: WebViewWidget(controller: _controller!)),
        if (_isLoading)
          Positioned.fill(
            child: ColoredBox(
              color: colorScheme.surface,
              child: const Center(
                child: SizedBox(
                  width: 26,
                  height: 26,
                  child: CircularProgressIndicator(strokeWidth: 2.4),
                ),
              ),
            ),
          ),
        if (_isCancelling)
          Positioned.fill(
            child: ColoredBox(
              color: colorScheme.surface.withValues(alpha: 0.88),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(
                      width: 26,
                      height: 26,
                      child: CircularProgressIndicator(strokeWidth: 2.4),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Cancelling payment…',
                      style: textTheme.bodySmall?.copyWith(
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
    );
  }

  /// Shown when the embedded frame cannot render — the expected case on web,
  /// where Razorpay refuses to be framed.
  Widget _buildBrowserFallback(ColorScheme colorScheme, TextTheme textTheme) {
    return Padding(
      padding: const EdgeInsets.all(28),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 60,
              height: 60,
              decoration: BoxDecoration(
                color: colorScheme.tertiary.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.open_in_new_rounded,
                size: 28,
                color: colorScheme.tertiary,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              'Continue in your browser',
              style: textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 10),
            Text(
              kIsWeb
                  ? 'For your security the payment gateway cannot be displayed '
                        'inside this window. Open it in a new tab to continue — '
                        'this dialog will update automatically once the payment '
                        'goes through.'
                  : 'The payment gateway could not be displayed here. Open it '
                        'in your browser to continue — this dialog will update '
                        'automatically once the payment goes through.',
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.6),
                height: 1.45,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 22),
            ElevatedButton.icon(
              onPressed: _openInBrowser,
              icon: const Icon(Icons.lock_rounded, size: 15),
              label: const Text('Open payment page'),
              style: ElevatedButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 14,
                ),
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const SizedBox(
                  width: 13,
                  height: 13,
                  child: CircularProgressIndicator(strokeWidth: 1.8),
                ),
                const SizedBox(width: 10),
                Text(
                  'Waiting for payment…',
                  style: textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurface.withValues(alpha: 0.5),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTerminalPanel(
    ColorScheme colorScheme,
    TextTheme textTheme,
    bool isDark,
  ) {
    final isCaptured = _status == 'captured';
    final isCancelled = _status == 'cancelled';

    final String title;
    final String message;
    if (isCaptured) {
      title = 'Payment Successful';
      message =
          'Your subscription has been activated. Thank you for your payment!';
    } else if (isCancelled) {
      title = 'Payment Cancelled';
      message =
          _errorDescription ??
          'The payment was cancelled. No charges were made.';
    } else {
      title = 'Payment Failed';
      message =
          _errorDescription ??
          'The payment could not be processed. Please try again.';
    }

    return Padding(
      padding: const EdgeInsets.all(28),
      child: Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: (isCaptured ? Colors.green : Colors.red).withValues(
                    alpha: 0.12,
                  ),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  isCaptured ? Icons.check_circle_rounded : Icons.error_rounded,
                  size: 34,
                  color: isCaptured
                      ? Colors.green.shade600
                      : Colors.red.shade600,
                ),
              ),
              const SizedBox(height: 18),
              Text(
                title,
                style: textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 10),
              Text(
                message,
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurface.withValues(alpha: 0.6),
                  height: 1.45,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                '₹${widget.amount.toStringAsFixed(2)} · ${widget.billingCycle}',
                style: textTheme.labelSmall?.copyWith(
                  color: colorScheme.onSurface.withValues(alpha: 0.45),
                ),
              ),
              const SizedBox(height: 26),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _close,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: isCaptured
                        ? Colors.green.shade600
                        : (isDark ? Colors.white : Colors.black),
                    foregroundColor: isCaptured
                        ? Colors.white
                        : (isDark ? Colors.black : Colors.white),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: Text(
                    isCaptured ? 'Done' : 'Close',
                    style: textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: isCaptured
                          ? Colors.white
                          : (isDark ? Colors.black : Colors.white),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Confirmation shown before abandoning an in-flight payment.
class _CancelPaymentConfirmDialog extends StatelessWidget {
  final double amount;
  final String billingCycle;

  const _CancelPaymentConfirmDialog({
    required this.amount,
    required this.billingCycle,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      backgroundColor: colorScheme.surface,
      title: Row(
        children: [
          Container(
            width: 36,
            height: 36,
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
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Cancel Payment?',
              style: textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Your payment of ₹${amount.toStringAsFixed(2)} ($billingCycle) is '
              'not complete yet. If you cancel now no amount will be charged.',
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
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(
            'Go Back',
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
          child: const Text('Cancel Payment'),
        ),
      ],
    );
  }
}
