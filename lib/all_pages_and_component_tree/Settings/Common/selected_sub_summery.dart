import 'dart:ui';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../Global/toast/toast_service.dart';
import '../../../models/subscription_model.dart';
import '../../../services/razorpay_service.dart';
import '../../../services/globals.dart';
import 'payment_checkout_dialog.dart';
import 'payment_confirmation_dialog.dart';
import 'payment_webview_page.dart';
import '../../../services/mobile_payment_gate.dart';

void showSelectedSubSummeryDialog(
  BuildContext context,
  SubscriptionModel subscription, {
  String? lockedBillingCycle,
}) {
  // No checkout inside the Android / iOS apps.
  if (paymentsHandledOutsideApp) {
    showPaymentsOnWebsiteDialog(context);
    return;
  }
  final isCompact = AppBreakpoints.isCompact(context);

  if (isCompact) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => Padding(
        // Ride above the keyboard so the sticky action bar is never covered.
        padding: MediaQuery.of(sheetContext).viewInsets,
        child: SelectedSubSummeryDialog(
          subscription: subscription,
          lockedBillingCycle: lockedBillingCycle,
        ),
      ),
    );
  } else {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => SelectedSubSummeryDialog(
        subscription: subscription,
        lockedBillingCycle: lockedBillingCycle,
      ),
    );
  }
}

class SelectedSubSummeryDialog extends StatefulWidget {
  final SubscriptionModel subscription;

  /// If set, locks the billing cycle and hides the monthly/yearly toggle.
  final String? lockedBillingCycle; // 'monthly' | 'yearly'

  const SelectedSubSummeryDialog({
    super.key,
    required this.subscription,
    this.lockedBillingCycle,
  });

  @override
  State<SelectedSubSummeryDialog> createState() =>
      _SelectedSubSummeryDialogState();
}

class _SelectedSubSummeryDialogState extends State<SelectedSubSummeryDialog> {
  bool _isYearly = true;
  final TextEditingController _couponController = TextEditingController();
  final TextEditingController _gstController = TextEditingController();
  String? _appliedCoupon;
  int? _appliedCouponId;
  double _discountRate = 0.0;
  double _netDiscountAmount = 0.0;
  String _discountType = 'percentage';
  String? _couponError;
  bool _isPaying = false;
  bool _isCouponLoading = false;

  @override
  void initState() {
    super.initState();
    if (widget.lockedBillingCycle != null) {
      _isYearly = widget.lockedBillingCycle == 'yearly';
    } else if (widget.subscription.yearlyPriceWithoutGst == 0 &&
        widget.subscription.monthlyPriceWithoutGst > 0) {
      _isYearly = false;
    }
    _couponController.addListener(_onCouponTextChanged);
    // Pre-fill GST number if available
    _gstController.text = Globals.firmDetails?.gstNumber ?? '';
  }

  void _onCouponTextChanged() {
    if (_couponError != null) {
      setState(() {
        _couponError = null;
      });
    }
  }

  @override
  void dispose() {
    _couponController.removeListener(_onCouponTextChanged);
    _couponController.dispose();
    _gstController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final isDark = theme.brightness == Brightness.dark;
    final isPhone = MediaQuery.of(context).size.width < 600;

    final sub = widget.subscription;
    final hasMonthly = sub.monthlyPriceWithoutGst > 0;
    final hasYearly = sub.yearlyPriceWithoutGst > 0;

    double basePrice = 0;
    String billingPeriod = '';
    if (_isYearly && hasYearly) {
      basePrice = sub.yearlyPriceWithoutGst;
      billingPeriod = 'Yearly';
    } else if (hasMonthly) {
      basePrice = sub.monthlyPriceWithoutGst;
      billingPeriod = 'Monthly';
    } else {
      // Both are 0 (Free plan)
      basePrice = 0;
      billingPeriod = 'Free';
    }

    final discountAmount = _discountType == 'net'
        ? _netDiscountAmount.clamp(0.0, basePrice).toDouble()
        : basePrice * _discountRate;
    final discountedBasePrice = basePrice - discountAmount;

    // Proration: if upgrading from a different plan mid-period, subtract
    // unused credit from the current plan.
    double prorationCredit = 0.0;
    final currentSub = Globals.subscriptionDetails;
    final paidUpto = Globals.firmDetails?.paidUptoDate;
    final isUpgrade =
        currentSub != null &&
        currentSub.id != widget.subscription.id &&
        paidUpto != null &&
        paidUpto.isAfter(DateTime.now());
    if (isUpgrade) {
      final currentPlanPrice = _isYearly
          ? currentSub.yearlyPriceWithoutGst
          : currentSub.monthlyPriceWithoutGst;
      final totalDays = _isYearly ? 365 : 30;
      final remainingDays = paidUpto
          .difference(DateTime.now())
          .inDays
          .clamp(0, totalDays);
      prorationCredit = (currentPlanPrice / totalDays) * remainingDays;
      prorationCredit = prorationCredit.clamp(0, discountedBasePrice);
    }

    final afterProration = discountedBasePrice - prorationCredit;
    final gstAmount = afterProration * 0.18;
    final totalAmount = afterProration + gstAmount;

    // On phones the sheet must have a bounded height — otherwise the
    // Column has unbounded height, the Flexible body can't pin the footer,
    // and long content pushes the action bar off-screen. 92% of the screen
    // keeps the sheet near-full-height with the footer stuck at the bottom.
    final screenHeight = MediaQuery.of(context).size.height;

    final content = ClipRRect(
      borderRadius: isPhone
          ? const BorderRadius.vertical(top: Radius.circular(24))
          : BorderRadius.circular(24),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: Container(
          constraints: isPhone
              ? BoxConstraints(maxHeight: screenHeight * 0.92)
              : const BoxConstraints(maxWidth: 500, maxHeight: 680),
          decoration: BoxDecoration(
            color: isDark
                ? const Color(0xFF1A1A1A).withValues(alpha: 0.97)
                : Colors.white.withValues(alpha: 0.97),
            borderRadius: isPhone
                ? const BorderRadius.vertical(top: Radius.circular(24))
                : BorderRadius.circular(24),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.07)
                  : Colors.black.withValues(alpha: 0.06),
            ),
            boxShadow: isPhone
                ? []
                : [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: isDark ? 0.5 : 0.15,
                      ),
                      blurRadius: 60,
                      offset: const Offset(0, 20),
                    ),
                  ],
          ),
          child: SafeArea(
            top: isPhone,
            bottom: false,
            child: Column(
              mainAxisSize: isPhone ? MainAxisSize.max : MainAxisSize.min,
              children: [
                if (isPhone)
                  Container(
                    margin: const EdgeInsets.only(top: 12, bottom: 8),
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.2)
                          : Colors.black.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                // Header
                _buildHeader(colorScheme, textTheme, isDark),
                Divider(
                  height: 1,
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.07)
                      : Colors.black.withValues(alpha: 0.06),
                ),
                // Body — tight fit on phones so it fills the remaining sheet
                // height and pushes the action bar below to the very bottom,
                // even when the content is short. Loose on desktop so the
                // dialog sizes to its content.
                Flexible(
                  fit: isPhone ? FlexFit.tight : FlexFit.loose,
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(24, 24, 24, isPhone ? 24 : 24),
                    child: AbsorbPointer(
                      absorbing: _isPaying,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Plan Details Card
                          _buildPlanOverview(colorScheme, textTheme, isDark),
                          const SizedBox(height: 20),

                          // Billing Cycle Selector
                          if (widget.lockedBillingCycle == null)
                            _buildBillingCycleSelector(
                              colorScheme,
                              textTheme,
                              isDark,
                            ),
                          if (widget.lockedBillingCycle == null)
                            const SizedBox(height: 20),

                          // Coupon Card
                          _buildCouponCard(colorScheme, textTheme, isDark),
                          const SizedBox(height: 20),

                          // GST Number Field
                          _buildGstNumberField(colorScheme, textTheme, isDark),
                          const SizedBox(height: 20),

                          // Price Breakdown
                          _buildPriceBreakdown(
                            basePrice,
                            discountAmount,
                            prorationCredit,
                            gstAmount,
                            totalAmount,
                            billingPeriod,
                            colorScheme,
                            textTheme,
                            isDark,
                          ),
                          const SizedBox(height: 20),
                        ],
                      ),
                    ),
                  ),
                ),
                // Sticky bottom action bar — pinned above the system
                // navigation / keyboard while the body above scrolls.
                Container(
                  decoration: BoxDecoration(
                    border: Border(
                      top: BorderSide(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.07)
                            : Colors.black.withValues(alpha: 0.06),
                      ),
                    ),
                  ),
                  child: SafeArea(
                    top: false,
                    child: _buildActionButtons(
                      colorScheme,
                      textTheme,
                      totalAmount,
                      billingPeriod,
                      isDark,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (isPhone) {
      return content;
    }

    return Dialog(
      clipBehavior: Clip.antiAlias,
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
      child: content,
    );
  }

  Widget _buildHeader(
    ColorScheme colorScheme,
    TextTheme textTheme,
    bool isDark,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 20, 16, 16),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: colorScheme.primary,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              Icons.receipt_long_rounded,
              color: colorScheme.onPrimary,
              size: 20,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              'Subscription Summary',
              style: textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
              ),
            ),
          ),
          IconButton(
            onPressed: _isPaying ? null : () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded),
            splashRadius: 20,
          ),
        ],
      ),
    );
  }

  Widget _buildPlanOverview(
    ColorScheme colorScheme,
    TextTheme textTheme,
    bool isDark,
  ) {
    final sub = widget.subscription;

    // Compute billing start and end for display
    final DateTime billingStart;
    if (widget.lockedBillingCycle != null &&
        Globals.firmDetails?.paidUptoDate != null) {
      billingStart = Globals.firmDetails!.paidUptoDate!.add(
        const Duration(days: 1),
      );
    } else {
      billingStart = DateTime.now();
    }
    final DateTime billingEnd = _isYearly
        ? DateTime(billingStart.year + 1, billingStart.month, billingStart.day)
        : DateTime(billingStart.year, billingStart.month + 1, billingStart.day);

    String fmt(DateTime d) =>
        '${d.day.toString().padLeft(2, '0')} ${_monthAbbr[d.month - 1]} ${d.year}';

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.03)
            : Colors.black.withValues(alpha: 0.02),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.05)
              : Colors.black.withValues(alpha: 0.04),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  sub.subscriptionName,
                  style: textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: colorScheme.primary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Selected Plan',
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurface.withValues(alpha: 0.5),
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Icon(
                      Icons.calendar_today_rounded,
                      size: 12,
                      color: colorScheme.tertiary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '${fmt(billingStart)} – ${fmt(billingEnd)}',
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.tertiary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Icon(Icons.verified_rounded, color: colorScheme.tertiary, size: 28),
        ],
      ),
    );
  }

  static const _monthAbbr = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  Widget _buildBillingCycleSelector(
    ColorScheme colorScheme,
    TextTheme textTheme,
    bool isDark,
  ) {
    final monthly = widget.subscription.monthlyPriceWithoutGst;
    final yearly = widget.subscription.yearlyPriceWithoutGst;
    final hasYearly = yearly > 0;
    final hasMonthly = monthly > 0;
    final savingsPercent = (hasMonthly && hasYearly && monthly * 12 > yearly)
        ? ((monthly * 12 - yearly) / (monthly * 12) * 100).round()
        : 0;

    return Container(
      height: 48,
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.04)
            : Colors.black.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(12),
      ),
      padding: const EdgeInsets.all(4),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth / 2;
          return Stack(
            children: [
              // Sliding background pill
              AnimatedAlign(
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeInOutCubic,
                alignment: _isYearly
                    ? Alignment.centerRight
                    : Alignment.centerLeft,
                child: Container(
                  width: width,
                  height: double.infinity,
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF2C2C2C) : Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.08),
                        blurRadius: 4,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                ),
              ),
              // Interactive tabs on top
              Positioned.fill(
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: Row(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          onTap: () {
                            setState(() {
                              _isYearly = false;
                            });
                          },
                          behavior: HitTestBehavior.opaque,
                          child: Center(
                            child: Text(
                              'Monthly',
                              style: textTheme.labelLarge?.copyWith(
                                fontWeight: !_isYearly
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: !_isYearly
                                    ? colorScheme.onSurface
                                    : colorScheme.onSurface.withValues(
                                        alpha: 0.6,
                                      ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: GestureDetector(
                          onTap: hasYearly
                              ? () {
                                  setState(() {
                                    _isYearly = true;
                                  });
                                }
                              : null,
                          behavior: HitTestBehavior.opaque,
                          child: Center(
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  'Yearly',
                                  style: textTheme.labelLarge?.copyWith(
                                    fontWeight: _isYearly
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: !hasYearly
                                        ? colorScheme.onSurface.withValues(
                                            alpha: 0.3,
                                          )
                                        : _isYearly
                                        ? colorScheme.onSurface
                                        : colorScheme.onSurface.withValues(
                                            alpha: 0.6,
                                          ),
                                  ),
                                ),
                                if (savingsPercent > 0) ...[
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: colorScheme.tertiary,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      '-$savingsPercent%',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 9,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _applyCoupon() async {
    final code = _couponController.text.trim().toUpperCase();
    if (code.isEmpty) {
      setState(() {
        _couponError = 'Please enter a coupon code';
        _appliedCoupon = null;
        _discountRate = 0.0;
        _netDiscountAmount = 0.0;
      });
      return;
    }

    setState(() {
      _isCouponLoading = true;
      _couponError = null;
    });

    // Coupons can't be listed: the server checks just the typed code
    // (active, valid for this plan, not already used by a one-time firm).
    try {
      final rows = await Supabase.instance.client.rpc(
        'check_coupon',
        params: {'p_code': code, 'p_subscription_id': widget.subscription.id},
      );
      if (!mounted) return;
      final response = (rows is List && rows.isNotEmpty)
          ? Map<String, dynamic>.from(rows.first as Map)
          : null;
      if (response == null) {
        throw const PostgrestException(
          message: 'Invalid or inactive coupon code',
        );
      }
      // Refusals (wrong code, wrong plan, already used, too many tries) come
      // back in `error` so the server can count the wrong try.
      final refusal = response['error'] as String?;
      if (refusal != null && refusal.isNotEmpty) {
        throw PostgrestException(message: refusal);
      }

      final type = response['percentage_or_net'] as String;
      setState(() {
        _appliedCoupon = code;
        _appliedCouponId = (response['id'] as num?)?.toInt();
        _discountType = type;
        if (type == 'percentage') {
          _discountRate = (response['percentage'] as int).toDouble() / 100;
          _netDiscountAmount = 0.0;
        } else {
          _discountRate = 0.0;
          _netDiscountAmount = (response['net'] as num).toDouble();
        }
        _couponError = null;
        _isCouponLoading = false;
      });
      ToastService.show('Coupon $code applied!', type: ToastType.success);
    } on PostgrestException catch (e) {
      // The server's reason: invalid, wrong plan or already used.
      if (!mounted) return;
      setState(() {
        _couponError = e.message;
        _appliedCoupon = null;
        _appliedCouponId = null;
        _discountRate = 0.0;
        _netDiscountAmount = 0.0;
        _isCouponLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _couponError = 'Failed to verify coupon. Try again.';
        _appliedCoupon = null;
        _discountRate = 0.0;
        _netDiscountAmount = 0.0;
        _isCouponLoading = false;
      });
    }
  }

  void _removeCoupon() {
    setState(() {
      _appliedCoupon = null;
      _appliedCouponId = null;
      _discountRate = 0.0;
      _netDiscountAmount = 0.0;
      _discountType = 'percentage';
      _couponError = null;
      _couponController.clear();
    });
    ToastService.show('Coupon removed', type: ToastType.success);
  }

  Widget _buildCouponCard(
    ColorScheme colorScheme,
    TextTheme textTheme,
    bool isDark,
  ) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.02)
            : Colors.black.withValues(alpha: 0.01),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: _couponError != null
              ? colorScheme.error.withValues(alpha: 0.4)
              : _appliedCoupon != null
              ? Colors.green.withValues(alpha: 0.4)
              : isDark
              ? Colors.white.withValues(alpha: 0.05)
              : Colors.black.withValues(alpha: 0.04),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.local_offer_rounded,
                size: 16,
                color: _appliedCoupon != null
                    ? Colors.green
                    : colorScheme.tertiary,
              ),
              const SizedBox(width: 8),
              Text(
                'Apply Coupon',
                style: textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: colorScheme.onSurface.withValues(alpha: 0.8),
                ),
              ),
              if (_appliedCoupon != null) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.green.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: Colors.green.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Text(
                    _appliedCoupon!,
                    style: const TextStyle(
                      color: Colors.green,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 40,
                  child: TextField(
                    selectAllOnFocus: false,
                    controller: _couponController,
                    enabled: _appliedCoupon == null,
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[a-zA-Z0-9]')),
                      TextInputFormatter.withFunction((oldValue, newValue) {
                        return TextEditingValue(
                          text: newValue.text.toUpperCase(),
                          selection: newValue.selection,
                        );
                      }),
                    ],
                    decoration: InputDecoration(
                      hintText: 'Enter coupon code (e.g. WELCOME10)',
                      hintStyle: textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.4),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      filled: true,
                      fillColor: isDark
                          ? Colors.white.withValues(alpha: 0.02)
                          : Colors.black.withValues(alpha: 0.02),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.08)
                              : Colors.black.withValues(alpha: 0.08),
                        ),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.08)
                              : Colors.black.withValues(alpha: 0.08),
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(
                          color: colorScheme.tertiary.withValues(alpha: 0.5),
                        ),
                      ),
                    ),
                    style: textTheme.bodyMedium,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              SizedBox(
                height: 40,
                child: _appliedCoupon != null
                    ? TextButton(
                        onPressed: _removeCoupon,
                        style: TextButton.styleFrom(
                          foregroundColor: colorScheme.error,
                        ),
                        child: const Text('Remove'),
                      )
                    : ElevatedButton(
                        onPressed: _isCouponLoading ? null : _applyCoupon,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: isDark ? Colors.white : Colors.black,
                          foregroundColor: isDark ? Colors.black : Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        child: _isCouponLoading
                            ? SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  valueColor: AlwaysStoppedAnimation<Color>(
                                    isDark ? Colors.black : Colors.white,
                                  ),
                                ),
                              )
                            : const Text('Apply'),
                      ),
              ),
            ],
          ),
          if (_couponError != null) ...[
            const SizedBox(height: 6),
            Text(
              _couponError!,
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.error,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
          if (_appliedCoupon != null) ...[
            const SizedBox(height: 6),
            Text(
              _discountType == 'net'
                  ? 'Coupon applied successfully! You saved ₹${_netDiscountAmount.toStringAsFixed(2)}'
                  : 'Coupon applied successfully! You saved ${(_discountRate * 100).round()}%',
              style: textTheme.bodySmall?.copyWith(
                color: Colors.green,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildGstNumberField(
    ColorScheme colorScheme,
    TextTheme textTheme,
    bool isDark,
  ) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.02)
            : Colors.black.withValues(alpha: 0.01),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.05)
              : Colors.black.withValues(alpha: 0.04),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.receipt_rounded,
                size: 16,
                color: colorScheme.tertiary,
              ),
              const SizedBox(width: 8),
              Text(
                'GST Number (Optional)',
                style: textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: colorScheme.onSurface.withValues(alpha: 0.8),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 40,
            child: TextField(
              selectAllOnFocus: false,
              controller: _gstController,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[a-zA-Z0-9]')),
                TextInputFormatter.withFunction((oldValue, newValue) {
                  return TextEditingValue(
                    text: newValue.text.toUpperCase(),
                    selection: newValue.selection,
                  );
                }),
                LengthLimitingTextInputFormatter(15),
              ],
              decoration: InputDecoration(
                hintText: 'Enter GST number (e.g. 22AAAAA0000A1Z5)',
                hintStyle: textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurface.withValues(alpha: 0.4),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                filled: true,
                fillColor: isDark
                    ? Colors.white.withValues(alpha: 0.02)
                    : Colors.black.withValues(alpha: 0.02),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.08)
                        : Colors.black.withValues(alpha: 0.08),
                  ),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.08)
                        : Colors.black.withValues(alpha: 0.08),
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(
                    color: colorScheme.tertiary.withValues(alpha: 0.5),
                  ),
                ),
              ),
              style: textTheme.bodyMedium,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Provide your GST number to include it in the invoice',
            style: textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurface.withValues(alpha: 0.5),
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPriceBreakdown(
    double basePrice,
    double discountAmount,
    double prorationCredit,
    double gstAmount,
    double totalAmount,
    String billingPeriod,
    ColorScheme colorScheme,
    TextTheme textTheme,
    bool isDark,
  ) {
    String formatCurrency(double val) => '₹${val.toStringAsFixed(2)}';

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF242424) : const Color(0xFFF9F9F9),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.04)
              : Colors.black.withValues(alpha: 0.03),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Price Breakdown',
            style: textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w700,
              color: colorScheme.onSurface.withValues(alpha: 0.8),
            ),
          ),
          const SizedBox(height: 14),
          _buildBreakdownRow(
            'Base Plan Price ($billingPeriod)',
            formatCurrency(basePrice),
            textTheme,
            colorScheme,
          ),
          if (discountAmount > 0) ...[
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _discountType == 'net'
                      ? 'Coupon Discount'
                      : 'Discount (${(_discountRate * 100).round()}%)',
                  style: textTheme.bodyMedium?.copyWith(
                    color: Colors.green,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(
                  '-${formatCurrency(discountAmount)}',
                  style: textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: Colors.green,
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          _buildBreakdownRow(
            'GST (18%)',
            formatCurrency(gstAmount),
            textTheme,
            colorScheme,
          ),
          if (prorationCredit > 0) ...[
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Upgrade credit (unused days)',
                  style: textTheme.bodyMedium?.copyWith(
                    color: Colors.blue,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(
                  '-${formatCurrency(prorationCredit)}',
                  style: textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: Colors.blue,
                  ),
                ),
              ],
            ),
          ],
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Divider(height: 1),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Total Amount',
                style: textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                formatCurrency(totalAmount),
                style: textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: colorScheme.tertiary,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBreakdownRow(
    String label,
    String value,
    TextTheme textTheme,
    ColorScheme colorScheme,
  ) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: textTheme.bodyMedium?.copyWith(
            color: colorScheme.onSurface.withValues(alpha: 0.6),
            fontWeight: FontWeight.w500,
          ),
        ),
        Text(
          value,
          style: textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w600,
            color: colorScheme.onSurface,
          ),
        ),
      ],
    );
  }

  Widget _buildActionButtons(
    ColorScheme colorScheme,
    TextTheme textTheme,
    double totalAmount,
    String billingPeriod,
    bool isDark,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton(
              onPressed: _isPaying ? null : () => Navigator.of(context).pop(),
              style:
                  OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    side: BorderSide(
                      color: colorScheme.onSurface.withValues(alpha: 0.12),
                    ),
                  ).copyWith(
                    mouseCursor: WidgetStateProperty.all(
                      SystemMouseCursors.click,
                    ),
                  ),
              child: Text(
                'Cancel',
                style: textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSurface.withValues(alpha: 0.7),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: ElevatedButton(
              onPressed: _isPaying
                  ? null
                  : () => _handlePayment(totalAmount, billingPeriod),
              style: ElevatedButton.styleFrom(
                backgroundColor: isDark ? Colors.white : Colors.black,
                foregroundColor: isDark ? Colors.black : Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                elevation: 0,
                disabledBackgroundColor: isDark
                    ? Colors.white.withValues(alpha: 0.6)
                    : Colors.black.withValues(alpha: 0.6),
                disabledForegroundColor: isDark
                    ? Colors.black.withValues(alpha: 0.7)
                    : Colors.white.withValues(alpha: 0.7),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: _isPaying
                  ? Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              isDark ? Colors.black : Colors.white,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          'Opening Gateway…',
                          style: textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: isDark ? Colors.black : Colors.white,
                          ),
                        ),
                      ],
                    )
                  : Text(
                      'Proceed to Pay',
                      style: textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: isDark ? Colors.black : Colors.white,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _handlePayment(double totalAmount, String billingPeriod) async {
    final navigator = Navigator.of(context);

    final baseAmount = totalAmount / 1.18;
    final gstAmount = totalAmount - baseAmount;

    final service = RazorpayService.instance;
    service.reset();

    setState(() {
      _isPaying = true;
    });

    // Compute original (pre-discount) base price
    final sub = widget.subscription;
    final originalBase = _isYearly
        ? sub.yearlyPriceWithoutGst
        : sub.monthlyPriceWithoutGst;

    // Use the new professional subscription flow
    final ctx = await service.initiateSubscription(
      amount: baseAmount,
      totalAmount: totalAmount,
      billingCycle: billingPeriod.toLowerCase(),
      subscriptionId: widget.subscription.id,
      gstAmount: gstAmount.toStringAsFixed(2),
      couponId: _appliedCouponId,
      couponCode: _appliedCouponId != null ? _appliedCoupon : null,
      originalAmount: _appliedCouponId != null ? originalBase : null,
      gstNumber: _gstController.text.trim().isNotEmpty
          ? _gstController.text.trim()
          : null,
      billedTo: Globals.firmDetails?.firmName,
      renewFrom: widget.lockedBillingCycle != null
          ? Globals.firmDetails?.paidUptoDate
          : null,
    );

    if (ctx == null) {
      if (!mounted) return;
      setState(() {
        _isPaying = false;
      });
      final msg = service.paymentState.value.errorMessage ?? 'Payment failed';
      ToastService.show(msg, type: ToastType.error);
      return;
    }

    // For free plans, close immediately
    if (ctx.freePlan) {
      if (!mounted) return;
      navigator.pop();
      ToastService.show('Free plan activated!', type: ToastType.success);
      return;
    }

    // On iOS/Android the checkout page is rendered inside the app in a
    // WebView instead of handing off to the system browser.
    if (service.useInAppWebView) {
      final checkoutUri = service.buildCheckoutUri(ctx);

      if (!mounted) return;
      setState(() => _isPaying = false);
      navigator.pop();

      final overlayContext = navigator.context;
      if (!overlayContext.mounted) return;

      final webResult = await Navigator.of(overlayContext)
          .push<PaymentWebViewResult>(
            MaterialPageRoute(
              builder: (_) => PaymentWebViewPage(
                paymentHistoryId: ctx.paymentHistoryId,
                checkoutUrl: checkoutUri,
                amount: totalAmount,
                billingCycle: billingPeriod,
              ),
            ),
          );

      if (!overlayContext.mounted) return;

      switch (webResult) {
        case PaymentWebViewResult.success:
          ToastService.show('Payment successful!', type: ToastType.success);
          return;
        case PaymentWebViewResult.cancelled:
          ToastService.show('Payment cancelled', type: ToastType.error);
          return;
        case PaymentWebViewResult.failed:
        case PaymentWebViewResult.unknown:
        case null:
          // Fall back to the shared confirmation dialog so the real status is
          // reconciled against the server and the user can retry.
          final result = await showPaymentConfirmationDialog(
            overlayContext,
            paymentHistoryId: ctx.paymentHistoryId,
            amount: totalAmount,
            billingCycle: billingPeriod,
          );
          if (result == 'retry' && overlayContext.mounted) {
            _handlePayment(totalAmount, billingPeriod);
          }
          return;
      }
    }

    // On macOS, Windows and web the checkout page is rendered inside a
    // phone-sized non-dismissable dialog, which also reports the terminal
    // status — so the separate PaymentConfirmationDialog is not used there.
    if (service.useInAppCheckoutDialog) {
      final checkoutUri = service.buildCheckoutUri(ctx);

      if (!mounted) return;
      setState(() => _isPaying = false);
      navigator.pop();

      final overlayContext = navigator.context;
      if (!overlayContext.mounted) return;

      final checkoutResult = await showPaymentCheckoutDialog(
        overlayContext,
        paymentHistoryId: ctx.paymentHistoryId,
        checkoutUrl: checkoutUri,
        amount: totalAmount,
        billingCycle: billingPeriod,
      );

      if (!overlayContext.mounted) return;

      switch (checkoutResult) {
        case PaymentCheckoutResult.success:
          ToastService.show('Payment successful!', type: ToastType.success);
        case PaymentCheckoutResult.cancelled:
          ToastService.show('Payment cancelled', type: ToastType.error);
        case PaymentCheckoutResult.retry:
          showSelectedSubSummeryDialog(
            overlayContext,
            widget.subscription,
            lockedBillingCycle: widget.lockedBillingCycle,
          );
        case PaymentCheckoutResult.failed:
          ToastService.show('Payment failed', type: ToastType.error);
        case PaymentCheckoutResult.unknown:
        case null:
          break;
      }
      return;
    }

    // Launch checkout
    try {
      await service.launchHostedCheckout(ctx);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isPaying = false);
      ToastService.show(e.toString(), type: ToastType.error);
      return;
    }

    if (!mounted) return;
    setState(() => _isPaying = false);
    navigator.pop();

    final overlayContext = navigator.context;
    if (!overlayContext.mounted) return;

    // Show the confirmation dialog and re-run the whole payment flow if
    // the user taps "Try Again" after cancelling.
    final result = await showPaymentConfirmationDialog(
      overlayContext,
      paymentHistoryId: ctx.paymentHistoryId,
      amount: totalAmount,
      billingCycle: billingPeriod,
    );

    if (result == 'retry' && mounted) {
      _handlePayment(totalAmount, billingPeriod);
    }
  }
}
