import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../../Global/toast/toast_service.dart';
import '../../../services/razorpay_service.dart';
import 'payment_checkout_dialog.dart';
import 'payment_webview_page.dart';
import '../../../services/mobile_payment_gate.dart';

class PaymentHistoryEntry {
  final String id;
  final DateTime createdAt;
  final double amount;
  final String method;
  final String status;
  final String billingCycle;
  final String orderId;
  final DateTime? billingStart;
  final DateTime? billingEnd;
  final double? originalAmount;
  final String? couponCode;
  final String? paymentLink;

  const PaymentHistoryEntry({
    required this.id,
    required this.createdAt,
    required this.amount,
    required this.method,
    required this.status,
    required this.billingCycle,
    required this.orderId,
    this.billingStart,
    this.billingEnd,
    this.originalAmount,
    this.couponCode,
    this.paymentLink,
  });

  factory PaymentHistoryEntry.fromMap(Map<String, dynamic> row) {
    final raw = row['created_at'];
    final created = raw is String
        ? DateTime.tryParse(raw)?.toLocal() ?? DateTime.now()
        : DateTime.now();
    DateTime? parseDate(dynamic v) {
      if (v is String && v.isNotEmpty) return DateTime.tryParse(v)?.toLocal();
      return null;
    }

    final couponJoin = row['coupon_codes'];
    return PaymentHistoryEntry(
      id: (row['id'] as String?) ?? '',
      createdAt: created,
      amount: (row['amount'] as num?)?.toDouble() ?? 0,
      method: (row['method'] as String?) ?? '-',
      status: (row['status'] as String?) ?? 'unknown',
      billingCycle: (row['billing_cycle'] as String?) ?? '-',
      orderId: (row['razorpay_order_id'] as String?) ?? '-',
      billingStart: parseDate(row['billing_start']),
      billingEnd: parseDate(row['billing_end']),
      originalAmount: (row['original_amount'] as num?)?.toDouble(),
      couponCode: couponJoin is Map ? couponJoin['coupon_id'] as String? : null,
      paymentLink: (row['payment_link'] as String?),
    );
  }

  /// Discount = original base price − paid base price (pre-GST).
  double? get discountAmount {
    if (originalAmount == null) return null;
    final basePaid = amount / 1.18;
    final diff = originalAmount! - basePaid;
    return diff > 0 ? diff : null;
  }
}

class PaymentHistoryCard extends StatefulWidget {
  final PaymentHistoryEntry entry;
  final int index;

  /// Called after the payment reaches a new state, so the list can reload.
  final VoidCallback? onPaymentUpdated;

  const PaymentHistoryCard({
    super.key,
    required this.entry,
    required this.index,
    this.onPaymentUpdated,
  });

  @override
  State<PaymentHistoryCard> createState() => _PaymentHistoryCardState();
}

class _PaymentHistoryCardState extends State<PaymentHistoryCard> {
  bool _isCancelling = false;
  bool _isResuming = false;

  /// Guards the cancel confirmation so repeated taps cannot stack dialogs.
  bool _confirmingCancel = false;

  PaymentHistoryEntry get entry => widget.entry;

  /// A payment that is still awaiting completion.
  bool get _isPending {
    final s = entry.status.toLowerCase();
    return s == 'created' || s == 'pending';
  }

  bool get _busy => _isCancelling || _isResuming;

  /// Confirms, then cancels the payment server-side.
  Future<void> _handleCancel() async {
    if (_busy || _confirmingCancel) return;

    // Set synchronously — an await would otherwise let a second tap stack
    // another confirmation on top of this one.
    _confirmingCancel = true;
    final bool? confirmed;
    try {
      confirmed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _CancelPendingPaymentDialog(
          amount: entry.amount,
          billingCycle: entry.billingCycle,
        ),
      );
    } finally {
      _confirmingCancel = false;
    }

    if (confirmed != true || !mounted) return;

    setState(() => _isCancelling = true);
    final ok = await RazorpayService.instance.cancelPayment(
      entry.id,
      reason: 'user_cancelled',
    );
    if (!mounted) return;
    setState(() => _isCancelling = false);

    if (ok) {
      ToastService.show('Payment cancelled', type: ToastType.success);
      widget.onPaymentUpdated?.call();
    } else {
      ToastService.show(
        'Could not cancel this payment. Please try again.',
        type: ToastType.error,
      );
    }
  }

  /// Resolves a checkout URL for this pending row and reopens checkout using
  /// the same platform routing as a fresh payment.
  Future<void> _handleContinueToPay() async {
    if (_busy) return;

    final service = RazorpayService.instance;
    final Uri checkoutUrl;

    // If we have a stored payment_link, use it directly without calling the API
    if (entry.paymentLink != null && entry.paymentLink!.isNotEmpty) {
      final parsed = Uri.tryParse(entry.paymentLink!);
      if (parsed == null) {
        ToastService.show('Invalid payment link', type: ToastType.error);
        return;
      }
      checkoutUrl = parsed;
    } else {
      // Fallback: call the API to generate a new payment link
      setState(() => _isResuming = true);
      final resumed = await service.resumePayment(entry.id);
      if (!mounted) return;
      setState(() => _isResuming = false);

      if (resumed.noLongerPayable) {
        ToastService.show(
          'This payment is no longer pending.',
          type: ToastType.error,
        );
        widget.onPaymentUpdated?.call();
        return;
      }
      if (!resumed.isSuccess) {
        ToastService.show(
          resumed.errorMessage ?? 'Could not resume this payment',
          type: ToastType.error,
        );
        return;
      }

      checkoutUrl = Uri.parse(resumed.checkoutUrl!);
    }

    // Mobile → full-screen in-app page.
    if (service.useInAppWebView) {
      final result = await Navigator.of(context).push<PaymentWebViewResult>(
        MaterialPageRoute(
          builder: (_) => PaymentWebViewPage(
            paymentHistoryId: entry.id,
            checkoutUrl: checkoutUrl,
            amount: entry.amount,
            billingCycle: entry.billingCycle,
          ),
        ),
      );
      if (!mounted) return;
      _reportMobileResult(result);
      widget.onPaymentUpdated?.call();
      return;
    }

    // macOS / Windows / web → phone-sized non-dismissable dialog.
    if (service.useInAppCheckoutDialog) {
      final result = await showPaymentCheckoutDialog(
        context,
        paymentHistoryId: entry.id,
        checkoutUrl: checkoutUrl,
        amount: entry.amount,
        billingCycle: entry.billingCycle,
      );
      if (!mounted) return;
      _reportDialogResult(result);
      widget.onPaymentUpdated?.call();
      return;
    }

    // Anything else keeps the browser hand-off.
    await service.openCheckoutInBrowser(checkoutUrl);
    if (!mounted) return;
    widget.onPaymentUpdated?.call();
  }

  void _reportMobileResult(PaymentWebViewResult? result) {
    switch (result) {
      case PaymentWebViewResult.success:
        ToastService.show('Payment successful', type: ToastType.success);
        break;
      case PaymentWebViewResult.failed:
        ToastService.show('Payment failed', type: ToastType.error);
        break;
      case PaymentWebViewResult.cancelled:
        ToastService.show('Payment cancelled', type: ToastType.success);
        break;
      case PaymentWebViewResult.unknown:
      case null:
        break;
    }
  }

  void _reportDialogResult(PaymentCheckoutResult? result) {
    switch (result) {
      case PaymentCheckoutResult.success:
        ToastService.show('Payment successful', type: ToastType.success);
        break;
      case PaymentCheckoutResult.failed:
        ToastService.show('Payment failed', type: ToastType.error);
        break;
      case PaymentCheckoutResult.cancelled:
        ToastService.show('Payment cancelled', type: ToastType.success);
        break;
      case PaymentCheckoutResult.retry:
        // Re-resolve and reopen checkout for the same row.
        _handleContinueToPay();
        break;
      case PaymentCheckoutResult.unknown:
      case null:
        break;
    }
  }

  ({Color bg, Color fg, IconData icon, String label}) get _statusMeta {
    switch (entry.status.toLowerCase()) {
      case 'captured':
      case 'success':
      case 'paid':
        return (
          bg: Colors.green.withValues(alpha: 0.12),
          fg: Colors.green.shade700,
          icon: Icons.check_circle_rounded,
          label: 'Paid',
        );
      case 'created':
      case 'pending':
        return (
          bg: Colors.orange.withValues(alpha: 0.12),
          fg: Colors.orange.shade700,
          icon: Icons.schedule_rounded,
          label: 'Pending',
        );
      case 'failed':
        return (
          bg: Colors.red.withValues(alpha: 0.1),
          fg: Colors.red.shade700,
          icon: Icons.cancel_rounded,
          label: 'Failed',
        );
      case 'refunded':
        return (
          bg: Colors.blue.withValues(alpha: 0.1),
          fg: Colors.blue.shade700,
          icon: Icons.replay_rounded,
          label: 'Refunded',
        );
      default:
        return (
          bg: Colors.grey.withValues(alpha: 0.15),
          fg: Colors.grey.shade700,
          icon: Icons.help_outline_rounded,
          label: entry.status,
        );
    }
  }

  IconData get _methodIcon {
    switch (entry.method.toLowerCase()) {
      case 'upi':
        return Icons.phone_android_rounded;
      case 'card':
      case 'credit_card':
      case 'debit_card':
        return Icons.credit_card_rounded;
      case 'netbanking':
      case 'net_banking':
        return Icons.account_balance_rounded;
      case 'wallet':
        return Icons.account_balance_wallet_rounded;
      default:
        return Icons.payment_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tt = theme.textTheme;
    final status = _statusMeta;
    final isDark = theme.brightness == Brightness.dark;

    final isYearly = entry.billingCycle.toLowerCase() == 'yearly';
    final cycleBg = isYearly
        ? Colors.blue.withValues(alpha: 0.08)
        : Colors.purple.withValues(alpha: 0.08);
    final cycleFg = isYearly ? Colors.blue.shade700 : Colors.purple.shade700;
    final cycleLabel = entry.billingCycle.isEmpty
        ? '-'
        : entry.billingCycle[0].toUpperCase() + entry.billingCycle.substring(1);

    final discount = entry.discountAmount;
    final original = entry.originalAmount;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark
            ? cs.surfaceContainerHighest.withValues(alpha: 0.35)
            : cs.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.outline.withValues(alpha: 0.6)),
        boxShadow: [
          BoxShadow(
            color: cs.shadow.withValues(alpha: 0.04),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Amount + status ──
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(7),
                ),
                alignment: Alignment.center,
                child: Text(
                  '${widget.index + 1}',
                  style: tt.labelSmall?.copyWith(
                    color: cs.onSurface.withValues(alpha: 0.4),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '₹${entry.amount.toStringAsFixed(2)}',
                      style: tt.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: cs.tertiary,
                      ),
                    ),
                    if (discount != null &&
                        discount > 0 &&
                        original != null) ...[
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Text(
                            '₹${original.toStringAsFixed(2)}',
                            style: tt.bodySmall?.copyWith(
                              color: cs.onSurface.withValues(alpha: 0.4),
                              decoration: TextDecoration.lineThrough,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.green.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              '-₹${discount.toStringAsFixed(2)}',
                              style: tt.labelSmall?.copyWith(
                                color: Colors.green.shade700,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: status.bg,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(status.icon, size: 13, color: status.fg),
                    const SizedBox(width: 5),
                    Text(
                      status.label,
                      style: tt.labelSmall?.copyWith(
                        color: status.fg,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          // ── Coupon Applied tag ──
          if (entry.couponCode != null) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.green.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: Colors.green.withValues(alpha: 0.25)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.local_offer_rounded,
                    size: 12,
                    color: Colors.green.shade600,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    'Coupon Applied',
                    style: tt.labelSmall?.copyWith(
                      color: Colors.green.shade700,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 10),

          // ── Date ──
          Row(
            children: [
              Icon(
                Icons.calendar_today_rounded,
                size: 14,
                color: cs.onSurface.withValues(alpha: 0.45),
              ),
              const SizedBox(width: 6),
              Text(
                DateFormat('dd MMM yyyy').format(entry.createdAt),
                style: tt.bodySmall?.copyWith(fontWeight: FontWeight.w500),
              ),
              const SizedBox(width: 8),
              Text(
                '· ${DateFormat('hh:mm a').format(entry.createdAt)}',
                style: tt.labelSmall?.copyWith(
                  color: cs.onSurface.withValues(alpha: 0.4),
                ),
              ),
            ],
          ),

          const SizedBox(height: 10),
          Divider(height: 1, color: cs.outline.withValues(alpha: 0.6)),
          const SizedBox(height: 10),

          // ── Method + Cycle ──
          Wrap(
            spacing: 16,
            runSpacing: 10,
            children: [
              _metaItem(
                context,
                icon: _methodIcon,
                label: 'Method',
                value: entry.method.toUpperCase(),
              ),
              _metaItem(
                context,
                icon: Icons.autorenew_rounded,
                label: 'Cycle',
                valueWidget: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: cycleBg,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    cycleLabel,
                    style: tt.labelSmall?.copyWith(
                      color: cycleFg,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 8),

          // ── Order ID ──
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.tag_rounded,
                size: 14,
                color: cs.onSurface.withValues(alpha: 0.45),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Order ID',
                      style: tt.labelSmall?.copyWith(
                        color: cs.onSurface.withValues(alpha: 0.4),
                        letterSpacing: 0.4,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      entry.orderId,
                      style: tt.bodySmall?.copyWith(
                        fontFamily: 'monospace',
                        color: cs.onSurface.withValues(alpha: 0.6),
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),

          // ── Billing Period ──
          if (entry.billingStart != null || entry.billingEnd != null) ...[
            const SizedBox(height: 10),
            _BillingPeriodRow(start: entry.billingStart, end: entry.billingEnd),
          ],

          // ── Pending actions ──
          if (_isPending) ...[
            const SizedBox(height: 12),
            Divider(height: 1, color: cs.outline.withValues(alpha: 0.6)),
            const SizedBox(height: 10),
            _buildPendingActions(context),
          ],
        ],
      ),
    );
  }

  Widget _buildPendingActions(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return LayoutBuilder(
      builder: (context, constraints) {
        final cancelButton = OutlinedButton.icon(
          onPressed: _busy ? null : _handleCancel,
          icon: _isCancelling
              ? SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: cs.error,
                  ),
                )
              : Icon(Icons.close_rounded, size: 16, color: cs.error),
          label: Text(
            _isCancelling ? 'Cancelling…' : 'Cancel Payment',
            style: TextStyle(color: cs.error, fontWeight: FontWeight.w600),
          ),
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            side: BorderSide(color: cs.error.withValues(alpha: 0.5)),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
        );

        // Android / iOS never offer in-app payment: pending payments can be
        // cancelled here but are completed on the web or the desktop apps.
        if (paymentsHandledOutsideApp) return cancelButton;

        final payButton = FilledButton.icon(
          onPressed: _busy ? null : _handleContinueToPay,
          icon: _isResuming
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Icon(Icons.lock_rounded, size: 15),
          label: Text(
            _isResuming ? 'Opening…' : 'Continue to Pay',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
        );

        // Stack the buttons when there is not enough width to sit them side by
        // side (narrow phones, split-view tablets).
        if (constraints.maxWidth < 320) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [payButton, const SizedBox(height: 8), cancelButton],
          );
        }

        return Row(
          children: [
            Expanded(child: cancelButton),
            const SizedBox(width: 10),
            Expanded(child: payButton),
          ],
        );
      },
    );
  }

  Widget _metaItem(
    BuildContext context, {
    required IconData icon,
    required String label,
    String? value,
    Widget? valueWidget,
  }) {
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 14, color: cs.onSurface.withValues(alpha: 0.45)),
        const SizedBox(width: 6),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: tt.labelSmall?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.4),
                letterSpacing: 0.4,
              ),
            ),
            const SizedBox(height: 2),
            valueWidget ??
                Text(
                  value ?? '-',
                  style: tt.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.3,
                  ),
                ),
          ],
        ),
      ],
    );
  }
}

class _BillingPeriodRow extends StatelessWidget {
  final DateTime? start;
  final DateTime? end;
  const _BillingPeriodRow({required this.start, required this.end});

  String _fmt(DateTime? d) =>
      d == null ? '—' : DateFormat('dd MMM yyyy').format(d);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: cs.primary.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: cs.primary.withValues(alpha: 0.12)),
      ),
      child: Row(
        children: [
          Icon(
            Icons.event_available_rounded,
            size: 15,
            color: cs.primary.withValues(alpha: 0.8),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Billing Period',
                  style: tt.labelSmall?.copyWith(
                    color: cs.onSurface.withValues(alpha: 0.5),
                    letterSpacing: 0.4,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    Expanded(child: _dateCell(context, 'Start', _fmt(start))),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Icon(
                        Icons.arrow_right_alt_rounded,
                        size: 16,
                        color: cs.onSurface.withValues(alpha: 0.35),
                      ),
                    ),
                    Expanded(child: _dateCell(context, 'End', _fmt(end))),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _dateCell(BuildContext context, String label, String value) {
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: tt.labelSmall?.copyWith(
            color: cs.onSurface.withValues(alpha: 0.4),
            letterSpacing: 0.3,
          ),
        ),
        const SizedBox(height: 1),
        Text(
          value,
          style: tt.bodySmall?.copyWith(fontWeight: FontWeight.w600),
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }
}

/// Confirmation shown before cancelling a pending payment from the history list.
class _CancelPendingPaymentDialog extends StatelessWidget {
  final double amount;
  final String billingCycle;

  const _CancelPendingPaymentDialog({
    required this.amount,
    required this.billingCycle,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tt = theme.textTheme;

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: cs.error.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.warning_amber_rounded, color: cs.error, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Cancel this payment?',
              style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'This will cancel the pending payment of '
            '₹${amount.toStringAsFixed(2)} ($billingCycle). '
            'You can start a new payment any time.',
            style: tt.bodyMedium?.copyWith(
              color: cs.onSurface.withValues(alpha: 0.75),
              height: 1.4,
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: cs.error.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: cs.error.withValues(alpha: 0.15)),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 15,
                  color: cs.error.withValues(alpha: 0.8),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'If money was already debited, it will be refunded '
                    'automatically by your bank.',
                    style: tt.labelSmall?.copyWith(
                      color: cs.onSurface.withValues(alpha: 0.7),
                      height: 1.3,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Keep Payment'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          style: FilledButton.styleFrom(backgroundColor: cs.error),
          child: const Text('Cancel Payment'),
        ),
      ],
    );
  }
}
