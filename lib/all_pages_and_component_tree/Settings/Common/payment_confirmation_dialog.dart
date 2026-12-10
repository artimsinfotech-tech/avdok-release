import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<String?> showPaymentConfirmationDialog(
  BuildContext context, {
  required String paymentHistoryId,
  required double amount,
  required String billingCycle,
}) {
  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PaymentConfirmationDialog(
      paymentHistoryId: paymentHistoryId,
      amount: amount,
      billingCycle: billingCycle,
    ),
  );
}

class PaymentConfirmationDialog extends StatefulWidget {
  final String paymentHistoryId;
  final double amount;
  final String billingCycle;

  const PaymentConfirmationDialog({
    super.key,
    required this.paymentHistoryId,
    required this.amount,
    required this.billingCycle,
  });

  @override
  State<PaymentConfirmationDialog> createState() =>
      _PaymentConfirmationDialogState();
}

class _PaymentConfirmationDialogState extends State<PaymentConfirmationDialog> {
  static final SupabaseClient _client = Supabase.instance.client;

  // Poll the row every 8s as a safety net for cases where the Realtime
  // channel is dropped (e.g. the app was backgrounded and the WS got
  // disconnected) or the user simply closed the Razorpay browser tab
  // without paying. Webhook + Realtime is still the primary path; this
  // just makes the UI catch up if anything falls through.
  static const Duration _pollInterval = Duration(seconds: 8);

  // If no terminal state arrives within 10 minutes, assume the user
  // abandoned the checkout (closed the browser tab) and surface a
  // "Payment Cancelled" state. The cancel edge function is also called
  // so the payment_history row reflects reality.
  static const Duration _abandonmentTimeout = Duration(minutes: 15);

  RealtimeChannel? _channel;
  String _status = 'created';
  String? _errorDescription;
  bool _disposed = false;
  Timer? _pollTimer;
  Timer? _abandonmentTimer;
  Timer? _countdownTimer;
  bool _cancelRequested = false;
  bool _isCancelling = false;
  DateTime? _countdownStartedAt;
  Duration _remainingTime = const Duration(minutes: 10);

  @override
  void initState() {
    super.initState();
    _countdownStartedAt = DateTime.now();
    _refreshStatus();
    _subscribeToChanges();
    _pollTimer = Timer.periodic(_pollInterval, (_) => _refreshStatus());
    _abandonmentTimer = Timer(_abandonmentTimeout, _handleAbandonment);
    _startCountdown();
  }

  /// Re-fetches the row from Supabase. Used as the initial load and as
  /// the periodic polling fallback. No-op once a terminal status is set
  /// locally so we don't churn the dialog with redundant state changes.
  Future<void> _refreshStatus() async {
    if (_disposed || !mounted) return;
    if (_isTerminal) return;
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
      if (_isTerminal) {
        _stopTimers();
      }
    } catch (e) {
      debugPrint('PaymentConfirmationDialog fetch status error: $e');
    }
  }

  /// Stops the poll + abandonment timers. Safe to call multiple times.
  void _stopTimers() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _abandonmentTimer?.cancel();
    _abandonmentTimer = null;
    _countdownTimer?.cancel();
    _countdownTimer = null;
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
      final nextRemaining = remaining < Duration.zero
          ? Duration.zero
          : remaining;

      if (nextRemaining != _remainingTime) {
        setState(() {
          _remainingTime = nextRemaining;
        });
      }

      if (nextRemaining == Duration.zero) {
        _countdownTimer?.cancel();
        _countdownTimer = null;
      }
    });
  }

  String _formatDuration(Duration duration) {
    final totalSeconds = duration.inSeconds;
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  /// Called when the abandonment timeout fires. Marks the row as cancelled
  /// server-side (idempotent — the cancel edge function will refuse to
  /// overwrite a row that's already moved to a terminal state via webhook)
  /// and locally flips the dialog to "cancelled".
  Future<void> _handleAbandonment() async {
    if (_disposed) return;
    if (_isTerminal) return;
    if (_cancelRequested) return;
    _cancelRequested = true;
    debugPrint(
      'PaymentConfirmationDialog: abandonment timeout fired for '
      '${widget.paymentHistoryId}',
    );

    // Best-effort server-side cancel; ignore errors so a transient
    // network blip doesn't prevent us from updating the dialog UI.
    try {
      await _client.functions.invoke(
        'razorpay-cancel-payment',
        body: {
          'payment_history_id': widget.paymentHistoryId,
          'reason': 'abandoned',
        },
      );
    } catch (e) {
      debugPrint('PaymentConfirmationDialog: cancel invoke error: $e');
    }

    if (_disposed || !mounted) return;
    setState(() {
      _status = 'cancelled';
      _errorDescription =
          "We didn't receive a response from the payment gateway. "
          'No charges were made. You can close this and try again.';
    });
    _stopTimers();
  }

  void _subscribeToChanges() {
    _channel = _client
        .channel('payment_confirmation_${widget.paymentHistoryId}')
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
            if (updated.isNotEmpty) {
              setState(() {
                _status = (updated['status'] as String?) ?? _status;
                _errorDescription = updated['error_description'] as String?;
              });
              if (_isTerminal) {
                _stopTimers();
              }
            }
          },
        )
        .subscribe();
  }

  @override
  void dispose() {
    _disposed = true;
    _stopTimers();
    _channel?.unsubscribe();
    super.dispose();
  }

  bool get _isTerminal {
    return _status == 'captured' ||
        _status == 'failed' ||
        _status == 'cancelled';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final isDark = theme.brightness == Brightness.dark;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      backgroundColor: colorScheme.surface,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildStatusIcon(colorScheme, isDark),
              const SizedBox(height: 20),
              _buildStatusTitle(textTheme, colorScheme),
              const SizedBox(height: 10),
              _buildStatusMessage(textTheme, colorScheme),
              const SizedBox(height: 8),
              Text(
                '₹${widget.amount.toStringAsFixed(2)} · ${widget.billingCycle}',
                style: textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurface.withValues(alpha: 0.5),
                ),
              ),
              const SizedBox(height: 24),
              if (!_isTerminal) ...[
                _buildProgressBar(colorScheme),
                const SizedBox(height: 16),
                _buildCancelButton(colorScheme, textTheme, isDark),
              ],
              if (_isTerminal) ...[
                const SizedBox(height: 8),
                _buildCloseButton(colorScheme, textTheme, isDark),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStatusIcon(ColorScheme colorScheme, bool isDark) {
    if (_status == 'captured') {
      return Container(
        width: 64,
        height: 64,
        decoration: BoxDecoration(
          color: Colors.green.withValues(alpha: 0.12),
          shape: BoxShape.circle,
        ),
        child: Icon(
          Icons.check_circle_rounded,
          size: 36,
          color: Colors.green.shade600,
        ),
      );
    }
    if (_status == 'failed' || _status == 'cancelled') {
      return Container(
        width: 64,
        height: 64,
        decoration: BoxDecoration(
          color: Colors.red.withValues(alpha: 0.12),
          shape: BoxShape.circle,
        ),
        child: Icon(Icons.error_rounded, size: 36, color: Colors.red.shade600),
      );
    }
    return SizedBox(
      width: 64,
      height: 64,
      child: CircularProgressIndicator(
        strokeWidth: 3,
        color: isDark ? Colors.white : Colors.black,
      ),
    );
  }

  Widget _buildStatusTitle(TextTheme textTheme, ColorScheme colorScheme) {
    String title;
    if (_status == 'captured') {
      title = 'Payment Successful';
    } else if (_status == 'failed') {
      title = 'Payment Failed';
    } else if (_status == 'cancelled') {
      title = 'Payment Cancelled';
    } else if (_status == 'created') {
      title = 'Waiting for Payment';
    } else {
      title = 'Processing Payment';
    }

    return Text(
      title,
      style: textTheme.titleLarge?.copyWith(
        fontWeight: FontWeight.w700,
        color: colorScheme.onSurface,
      ),
      textAlign: TextAlign.center,
    );
  }

  Widget _buildStatusMessage(TextTheme textTheme, ColorScheme colorScheme) {
    String message;
    if (_status == 'captured') {
      message =
          'Your subscription has been activated. Thank you for your payment!';
    } else if (_status == 'failed') {
      message =
          _errorDescription ??
          'The payment could not be processed. Please try again.';
    } else if (_status == 'cancelled') {
      message = 'The payment was cancelled. No charges were made.';
    } else {
      message =
          'Please complete the payment in the opened window. This dialog will update automatically.';
    }

    return Text(
      message,
      style: textTheme.bodyMedium?.copyWith(
        color: colorScheme.onSurface.withValues(alpha: 0.6),
      ),
      textAlign: TextAlign.center,
    );
  }

  /// Called when the user explicitly taps the Cancel Payment button.
  /// Calls the razorpay-cancel-payment edge function to abort the
  /// Razorpay order server-side, then flips the dialog to "cancelled".
  Future<void> _handleUserCancel() async {
    if (_disposed || _isTerminal) return;
    if (_cancelRequested || _isCancelling) return;

    // Show a confirmation before cancelling
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Cancel Payment?'),
        content: const Text(
          'Are you sure you want to cancel this payment? '
          'No charges will be made.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Go Back'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text(
              'Cancel Payment',
              style: TextStyle(color: Colors.red),
            ),
          ),
        ],
      ),
    );

    if (confirmed != true || _disposed || !mounted) return;

    setState(() {
      _isCancelling = true;
    });
    _cancelRequested = true;

    try {
      await _client.functions.invoke(
        'razorpay-cancel-payment',
        body: {
          'payment_history_id': widget.paymentHistoryId,
          'reason': 'user_cancelled',
        },
      );
    } catch (e) {
      debugPrint('PaymentConfirmationDialog: user cancel invoke error: $e');
    }

    if (_disposed || !mounted) return;
    setState(() {
      _status = 'cancelled';
      _errorDescription = 'The payment was cancelled. No charges were made.';
      _isCancelling = false;
    });
    _stopTimers();
  }

  Widget _buildCancelButton(
    ColorScheme colorScheme,
    TextTheme textTheme,
    bool isDark,
  ) {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton(
        onPressed: _isCancelling ? null : _handleUserCancel,
        style: OutlinedButton.styleFrom(
          foregroundColor: colorScheme.error,
          side: BorderSide(
            color: _isCancelling
                ? colorScheme.onSurface.withValues(alpha: 0.2)
                : colorScheme.error.withValues(alpha: 0.5),
          ),
          padding: const EdgeInsets.symmetric(vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        child: _isCancelling
            ? Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: colorScheme.error,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Cancelling…',
                    style: textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurface.withValues(alpha: 0.5),
                    ),
                  ),
                ],
              )
            : Text(
                'Cancel Payment',
                style: textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: colorScheme.error,
                ),
              ),
      ),
    );
  }

  Widget _buildProgressBar(ColorScheme colorScheme) {
    return Column(
      children: [
        SizedBox(
          width: double.infinity,
          child: LinearProgressIndicator(
            minHeight: 3,
            backgroundColor: colorScheme.onSurface.withValues(alpha: 0.08),
            color: colorScheme.onSurface.withValues(alpha: 0.5),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          'Payment window closes in ${_formatDuration(_remainingTime)}',
          style: TextStyle(
            fontSize: 11,
            color: colorScheme.onSurface.withValues(alpha: 0.4),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Do not close the app while payment is in progress',
          style: TextStyle(
            fontSize: 11,
            color: colorScheme.onSurface.withValues(alpha: 0.4),
          ),
        ),
      ],
    );
  }

  Widget _buildCloseButton(
    ColorScheme colorScheme,
    TextTheme textTheme,
    bool isDark,
  ) {
    final isCaptured = _status == 'captured';
    final isCancelled = _status == 'cancelled';

    return SizedBox(
      width: double.infinity,
      child: ElevatedButton(
        onPressed: () =>
            Navigator.of(context).pop(isCancelled ? 'retry' : null),
        style: ElevatedButton.styleFrom(
          backgroundColor: isCaptured
              ? Colors.green.shade600
              : isCancelled
              ? (isDark ? Colors.white : Colors.black)
              : isDark
              ? Colors.white
              : Colors.black,
          foregroundColor: isCaptured
              ? Colors.white
              : isCancelled
              ? (isDark ? Colors.black : Colors.white)
              : isDark
              ? Colors.black
              : Colors.white,
          padding: const EdgeInsets.symmetric(vertical: 14),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        child: Text(
          isCaptured
              ? 'Done'
              : isCancelled
              ? 'Try Again'
              : 'Close',
          style: textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w700,
            color: isCaptured
                ? Colors.white
                : isCancelled
                ? (isDark ? Colors.black : Colors.white)
                : isDark
                ? Colors.black
                : Colors.white,
          ),
        ),
      ),
    );
  }
}
