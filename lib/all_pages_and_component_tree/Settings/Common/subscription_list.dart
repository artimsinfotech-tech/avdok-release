import 'package:avdok/Global/functions/financial_year.dart';
import 'dart:ui';

import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../models/subscription_model.dart';
import '../../../services/globals.dart';
import '../../../services/plan_access.dart';
import '../../../Global/toast/toast_service.dart';
import 'selected_sub_summery.dart';
import '../../../services/mobile_payment_gate.dart';

void showSubscriptionListDialog(
  BuildContext context, {
  double minMonthlyPrice = 0,
}) {
  // No plans, prices or checkout inside the Android / iOS apps.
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
      backgroundColor: Colors.transparent,
      builder: (_) => SubscriptionListDialog(minMonthlyPrice: minMonthlyPrice),
    );
  } else {
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (_) => SubscriptionListDialog(minMonthlyPrice: minMonthlyPrice),
    );
  }
}

class SubscriptionListDialog extends StatefulWidget {
  final double minMonthlyPrice;
  const SubscriptionListDialog({super.key, this.minMonthlyPrice = 0});

  @override
  State<SubscriptionListDialog> createState() => _SubscriptionListDialogState();
}

class _SubscriptionListDialogState extends State<SubscriptionListDialog> {
  final SupabaseClient _supa = Supabase.instance.client;
  bool _isLoading = true;
  String? _error;
  List<SubscriptionModel> _subscriptions = const [];

  @override
  void initState() {
    super.initState();
    _fetchSubscriptions();
  }

  Future<void> _fetchSubscriptions() async {
    if (!mounted) return;

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final rows = await _supa
          .from('subscriptions')
          .select()
          .order('monthly_price_without_gst', ascending: true);

      if (!mounted) return;

      setState(() {
        _subscriptions =
            rows
                .map((row) => SubscriptionModel.fromJson(row))
                // There is no free plan any more (7-day trial instead).
                .where(
                  (p) =>
                      p.monthlyPriceWithoutGst > 0 ||
                      p.yearlyPriceWithoutGst > 0,
                )
                .toList()
              ..sort(
                (a, b) => a.monthlyPriceWithoutGst.compareTo(
                  b.monthlyPriceWithoutGst,
                ),
              );
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _error = 'Unable to load subscriptions';
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final isDark = theme.brightness == Brightness.dark;
    final isPhone = MediaQuery.of(context).size.width < 600;

    final content = ClipRRect(
      borderRadius: isPhone
          ? const BorderRadius.vertical(top: Radius.circular(24))
          : BorderRadius.circular(24),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: Container(
          constraints: isPhone
              ? const BoxConstraints()
              : const BoxConstraints(maxWidth: 820, maxHeight: 760),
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
                // ── Header ──────────────────────────────────────────────────
                _buildHeader(colorScheme, textTheme, isDark),
                Divider(
                  height: 1,
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.07)
                      : Colors.black.withValues(alpha: 0.06),
                ),
                // ── Body ────────────────────────────────────────────────────
                Flexible(
                  child: _isLoading
                      ? const Center(child: CircularProgressIndicator())
                      : _error != null
                      ? _buildError(colorScheme, textTheme)
                      : _subscriptions.isEmpty
                      ? _buildEmpty(colorScheme, textTheme)
                      : _buildGrid(colorScheme, textTheme, isDark),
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

  // ─────────────────────────────────────────────────────────────────────────
  // Header
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildHeader(
    ColorScheme colorScheme,
    TextTheme textTheme,
    bool isDark,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 24, 16, 20),
      child: Row(
        children: [
          // Icon badge
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  colorScheme.tertiary,
                  colorScheme.tertiary.withValues(alpha: 0.7),
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(13),
            ),
            child: const Icon(
              Icons.auto_awesome_rounded,
              color: Colors.white,
              size: 22,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Change Plan',
                  style: textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Choose the plan that fits your firm\'s needs.',
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurface.withValues(alpha: 0.5),
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded),
            splashRadius: 20,
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Grid
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildGrid(ColorScheme colorScheme, TextTheme textTheme, bool isDark) {
    final subs = _subscriptions;
    final proIdx = subs.indexWhere(
      (s) => s.subscriptionName.toLowerCase().contains('pro'),
    );
    final popularIndex = proIdx >= 0 ? proIdx : (subs.length > 1 ? 1 : 0);

    if (subs.isEmpty) return _buildEmpty(colorScheme, textTheme);

    return LayoutBuilder(
      builder: (context, constraints) {
        final isPhone = constraints.maxWidth < 500;

        if (isPhone) {
          // Single column on phone
          return ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            itemCount: subs.length,
            itemBuilder: (context, i) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: _buildCard(
                  colorScheme,
                  textTheme,
                  isDark,
                  subs[i],
                  isPopular: i == popularIndex,
                ),
              );
            },
          );
        }

        // Two-column grid on wider screens
        return ListView.builder(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          itemCount: (subs.length + 1) ~/ 2,
          itemBuilder: (context, rowIndex) {
            final i = rowIndex * 2;
            final first = i < subs.length ? subs[i] : null;
            final second = i + 1 < subs.length ? subs[i + 1] : null;

            return Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: first != null
                          ? _buildCard(
                              colorScheme,
                              textTheme,
                              isDark,
                              first,
                              isPopular: i == popularIndex,
                            )
                          : const SizedBox(),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: second != null
                          ? _buildCard(
                              colorScheme,
                              textTheme,
                              isDark,
                              second,
                              isPopular: i + 1 == popularIndex,
                            )
                          : const SizedBox(),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Card
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildCard(
    ColorScheme colorScheme,
    TextTheme textTheme,
    bool isDark,
    SubscriptionModel sub, {
    bool isPopular = false,
  }) {
    // A trial plan isn't bought yet, so it stays selectable.
    final isCurrent =
        Globals.firmDetails?.subscriptionId == sub.id &&
        !PlanAccess.isTrialFirm(Globals.firmDetails);
    final accent = colorScheme.tertiary; // #FF852F
    final onAccent = colorScheme.onTertiary;

    // Colour tokens per card state
    final headerGradientColors = isCurrent
        ? [accent, accent.withValues(alpha: 0.75)]
        : isPopular
        ? [const Color(0xFF5C6BC0), const Color(0xFF7E57C2)]
        : isDark
        ? [const Color(0xFF2C2C2C), const Color(0xFF242424)]
        : [const Color(0xFFF0F0F0), const Color(0xFFE8E8E8)];

    final headerTextColor = (isCurrent || isPopular)
        ? Colors.white
        : colorScheme.onSurface;

    final cardBorderColor = isCurrent
        ? accent.withValues(alpha: 0.5)
        : isPopular
        ? const Color(0xFF5C6BC0).withValues(alpha: 0.4)
        : isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.07);

    final cardBg = isDark
        ? (isCurrent
              ? accent.withValues(alpha: 0.06)
              : isPopular
              ? const Color(0xFF5C6BC0).withValues(alpha: 0.05)
              : const Color(0xFF1E1E1E))
        : (isCurrent
              ? accent.withValues(alpha: 0.04)
              : isPopular
              ? const Color(0xFF5C6BC0).withValues(alpha: 0.04)
              : Colors.white);

    return MouseRegion(
      cursor: isCurrent ? SystemMouseCursors.basic : SystemMouseCursors.click,
      child: GestureDetector(
        onTap: isCurrent ? null : null, // handled by CTA button
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: cardBorderColor, width: 1.2),
            boxShadow: (isCurrent || isPopular)
                ? [
                    BoxShadow(
                      color: (isCurrent ? accent : const Color(0xFF5C6BC0))
                          .withValues(alpha: 0.15),
                      blurRadius: 24,
                      offset: const Offset(0, 6),
                    ),
                  ]
                : [],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── Coloured header band ───────────────────────────────────────
              Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: headerGradientColors,
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(19),
                  ),
                ),
                padding: const EdgeInsets.fromLTRB(18, 18, 14, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Name row + badges
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            sub.subscriptionName,
                            style: textTheme.titleMedium?.copyWith(
                              color: headerTextColor,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.2,
                            ),
                          ),
                        ),
                        if (isCurrent) ...[
                          const SizedBox(width: 6),
                          _badge('Current', Colors.white, accent),
                        ] else if (isPopular) ...[
                          const SizedBox(width: 6),
                          _badge(
                            '⚡ Popular',
                            Colors.white,
                            Colors.white.withValues(alpha: 0.2),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 10),
                    // Price
                    _buildPrice(sub, headerTextColor, textTheme),
                  ],
                ),
              ),

              // ── Feature list ───────────────────────────────────────────────
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _featureRow(
                      colorScheme,
                      textTheme,
                      isDark,
                      Icons.people_alt_rounded,
                      '${sub.maxActiveEmployeeUser} Active Employees',
                    ),
                    _featureRow(
                      colorScheme,
                      textTheme,
                      isDark,
                      Icons.gavel_rounded,
                      sub.maxCases > 0
                          ? '${sub.maxCases} Cases'
                          : 'Unlimited Cases',
                    ),
                    _featureRow(
                      colorScheme,
                      textTheme,
                      isDark,
                      Icons.receipt_long_rounded,
                      '${sub.maxInvoice} Invoices Per FY',
                    ),
                    _featureRow(
                      colorScheme,
                      textTheme,
                      isDark,
                      Icons.receipt_outlined,
                      '${sub.maxExpenceRecord} Expense Per FY',
                    ),
                    _featureRow(
                      colorScheme,
                      textTheme,
                      isDark,
                      Icons.cloud_rounded,
                      '${_formatBytes(sub.storageSize)} Storage',
                    ),
                    _featureRow(
                      colorScheme,
                      textTheme,
                      isDark,
                      Icons.backup_rounded,
                      '${sub.maxDataBackupOfFinantialYear} FY Backups',
                    ),
                    _featureRow(
                      colorScheme,
                      textTheme,
                      isDark,
                      Icons.mail_outline_rounded,
                      sub.maxEmailsPerMonth > 0
                          ? '${sub.maxEmailsPerMonth} Client Emails Per Month'
                          : 'Unlimited Client Emails',
                    ),
                    // Every plan; the USB-token signing runs on desktop only.
                    _featureRow(
                      colorScheme,
                      textTheme,
                      isDark,
                      Icons.draw_rounded,
                      'Digital Signature (Windows & Mac only)',
                      isLast: true,
                    ),
                  ],
                ),
              ),

              // ── CTA button ─────────────────────────────────────────────────
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 16),
                child: _buildCTA(
                  colorScheme,
                  textTheme,
                  sub,
                  isCurrent,
                  isPopular,
                  accent,
                  onAccent,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Badge pill
  // ─────────────────────────────────────────────────────────────────────────
  Widget _badge(String label, Color textColor, Color bgColor) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: textColor,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Price display
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildPrice(
    SubscriptionModel sub,
    Color textColor,
    TextTheme textTheme,
  ) {
    final monthly = sub.monthlyPriceWithoutGst;
    final yearly = sub.yearlyPriceWithoutGst;
    final dimColor = textColor.withValues(alpha: 0.65);

    if (monthly == 0 && yearly == 0) {
      return Text(
        'Free',
        style: textTheme.headlineMedium?.copyWith(
          color: textColor,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.5,
        ),
      );
    }

    if (monthly > 0) {
      final savingsPercent = (monthly > 0 && yearly > 0)
          ? ((monthly * 12 - yearly) / (monthly * 12) * 100).round()
          : 0;

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          RichText(
            text: TextSpan(
              children: [
                TextSpan(
                  text: '₹${monthly.toStringAsFixed(0)}',
                  style: textTheme.headlineMedium?.copyWith(
                    color: textColor,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5,
                  ),
                ),
                TextSpan(
                  text: ' /mo',
                  style: textTheme.bodySmall?.copyWith(color: dimColor),
                ),
              ],
            ),
          ),
          if (yearly > 0) ...[
            const SizedBox(height: 2),
            Text(
              savingsPercent > 0
                  ? '₹${yearly.toStringAsFixed(0)}/yr · Save $savingsPercent%'
                  : '₹${yearly.toStringAsFixed(0)}/yr',
              style: TextStyle(
                color: dimColor,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ],
      );
    }

    return Text(
      '₹${yearly.toStringAsFixed(0)}/yr',
      style: textTheme.headlineMedium?.copyWith(
        color: textColor,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.5,
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Feature row
  // ─────────────────────────────────────────────────────────────────────────
  Widget _featureRow(
    ColorScheme colorScheme,
    TextTheme textTheme,
    bool isDark,
    IconData icon,
    String label, {
    bool isLast = false,
  }) {
    return Padding(
      padding: EdgeInsets.only(bottom: isLast ? 0 : 10),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: colorScheme.tertiary.withValues(
                alpha: isDark ? 0.12 : 0.08,
              ),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 14, color: colorScheme.tertiary),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.75),
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // CTA button
  // ─────────────────────────────────────────────────────────────────────────
  /// No running paid plan, so any plan may be picked (a trial firm included;
  /// the usage check in [_canDowngradeTo] still applies to smaller plans).
  bool get _isPlanExpired {
    final firm = Globals.firmDetails;
    return firm == null || PlanAccess.stateOf(firm) != PlanState.active;
  }

  bool _isDowngrade(SubscriptionModel sub) {
    final current = Globals.subscriptionDetails;
    if (current == null) return false;
    return sub.monthlyPriceWithoutGst < current.monthlyPriceWithoutGst;
  }

  Widget _buildCTA(
    ColorScheme colorScheme,
    TextTheme textTheme,
    SubscriptionModel sub,
    bool isCurrent,
    bool isPopular,
    Color accent,
    Color onAccent,
  ) {
    if (isCurrent) {
      return Container(
        height: 44,
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: accent.withValues(alpha: 0.3)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.check_circle_rounded, size: 16, color: accent),
            const SizedBox(width: 8),
            Text(
              'Your Current Plan',
              style: textTheme.labelMedium?.copyWith(
                color: accent,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      );
    }

    final isDown = _isDowngrade(sub);
    // Downgrade is only allowed after current plan expires
    final isDisabled = isDown && !_isPlanExpired;

    final btnColor = isDisabled
        ? colorScheme.onSurface.withValues(alpha: 0.12)
        : isPopular
        ? const Color(0xFF5C6BC0)
        : accent;
    final btnFg = isDisabled
        ? colorScheme.onSurface.withValues(alpha: 0.38)
        : Colors.white;

    return SizedBox(
      height: 44,
      child: ElevatedButton.icon(
        onPressed: isDisabled
            ? () => ToastService.show(
                'You can switch to a lower plan once your current plan expires.',
                type: ToastType.error,
              )
            : () => _handleUpgrade(sub),
        icon: Icon(
          isDown ? Icons.arrow_downward_rounded : Icons.bolt_rounded,
          size: 16,
        ),
        label: const Text('Select Plan'),
        style: ElevatedButton.styleFrom(
          backgroundColor: btnColor,
          foregroundColor: btnFg,
          elevation: 0,
          shadowColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: textTheme.labelMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Error state
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildError(ColorScheme colorScheme, TextTheme textTheme) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.error_outline_rounded,
              size: 42,
              color: colorScheme.error,
            ),
            const SizedBox(height: 12),
            Text(
              _error!,
              style: textTheme.bodyMedium?.copyWith(color: colorScheme.error),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _fetchSubscriptions,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Empty state
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildEmpty(ColorScheme colorScheme, TextTheme textTheme) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          'No subscriptions found',
          style: textTheme.bodyMedium?.copyWith(
            color: colorScheme.onSurface.withValues(alpha: 0.5),
          ),
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Helpers
  // ─────────────────────────────────────────────────────────────────────────
  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const suffixes = ['B', 'KB', 'MB', 'GB', 'TB'];
    final index = (bytes.bitLength / 10).floor().clamp(0, suffixes.length - 1);
    final value = bytes / (1 << (index * 10));
    return '${value.toStringAsFixed(value >= 100 ? 0 : 1)} ${suffixes[index]}';
  }

  void _handleUpgrade(SubscriptionModel subscription) {
    final current = Globals.subscriptionDetails;
    final isDown =
        current != null &&
        subscription.monthlyPriceWithoutGst < current.monthlyPriceWithoutGst;

    if (isDown && !_isPlanExpired) {
      ToastService.show(
        'You can switch to a lower plan once your current plan expires.',
        type: ToastType.success,
      );
      return;
    }

    if (isDown) {
      _checkDowngradeEligibility(subscription);
    } else {
      Navigator.of(context).pop();
      showSelectedSubSummeryDialog(context, subscription);
    }
  }

  /// Returns true if usage is within [target] limits, false otherwise
  /// (and shows the blocking dialog itself when false).
  Future<bool> _canDowngradeTo(SubscriptionModel target) async {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return true;

    final supa = Supabase.instance.client;
    final now = DateTime.now();
    final fy = FinancialYear.current;
    final fyStart = fy.startOf(now);
    final fyEnd = fy.lastMoment(fy.startYearOf(now));

    try {
      final results = await Future.wait([
        supa
            .from('users')
            .select('id')
            .eq('firm_id', firmId)
            .eq('row_deleted', false)
            .eq('is_active', true)
            .count(CountOption.exact),
        supa
            .from('cases')
            .select('id')
            .eq('firm_id', firmId)
            .eq('row_deleted', false)
            .count(CountOption.exact),
        supa
            .from('invoice')
            .select('id')
            .eq('firm_id', firmId)
            .eq('row_deleted', false)
            .gte('created_at', fyStart.toIso8601String())
            .lte('created_at', fyEnd.toIso8601String())
            .count(CountOption.exact),
        supa
            .from('expenses')
            .select('id')
            .eq('firm_id', firmId)
            .eq('row_deleted', false)
            .gte('created_at', fyStart.toIso8601String())
            .lte('created_at', fyEnd.toIso8601String())
            .count(CountOption.exact),
      ]);

      final activeUsers = (results[0] as PostgrestResponse).count;
      final activeCases = (results[1] as PostgrestResponse).count;
      final invoiceCount = (results[2] as PostgrestResponse).count;
      final expenseCount = (results[3] as PostgrestResponse).count;
      final usedStorage = (Globals.firmDetails?.usedStorage ?? 0).toInt();

      final reasons = <String>[];
      if (activeUsers > target.maxActiveEmployeeUser) {
        reasons.add(
          '• Active employees: $activeUsers (plan limit: ${target.maxActiveEmployeeUser})',
        );
      }
      if (target.maxCases > 0 && activeCases > target.maxCases) {
        reasons.add('• Cases: $activeCases (plan limit: ${target.maxCases})');
      }
      if (invoiceCount > target.maxInvoice) {
        reasons.add(
          '• Invoices this FY: $invoiceCount (plan limit: ${target.maxInvoice})',
        );
      }
      if (expenseCount > target.maxExpenceRecord) {
        reasons.add(
          '• Expense records this FY: $expenseCount (plan limit: ${target.maxExpenceRecord})',
        );
      }
      if (usedStorage > target.storageSize) {
        reasons.add(
          '• Storage used: ${_formatBytes(usedStorage)} (plan limit: ${_formatBytes(target.storageSize)})',
        );
      }

      if (reasons.isEmpty) return true;

      if (mounted) {
        showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            title: Row(
              children: [
                Icon(
                  Icons.block_rounded,
                  color: Theme.of(ctx).colorScheme.error,
                  size: 22,
                ),
                const SizedBox(width: 10),
                const Text('Cannot Downgrade Plan'),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Your current usage exceeds the limits of the "${target.subscriptionName}" plan. '
                  'Please reduce the following before downgrading:',
                  style: Theme.of(ctx).textTheme.bodyMedium,
                ),
                const SizedBox(height: 12),
                ...reasons.map(
                  (r) => Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      r,
                      style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                        color: Theme.of(ctx).colorScheme.error,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      }
      return false;
    } catch (_) {
      return true; // fail open
    }
  }

  Future<void> _checkDowngradeEligibility(SubscriptionModel target) async {
    final canDowngrade = await _canDowngradeTo(target);
    if (!mounted || !canDowngrade) return;
    Navigator.of(context).pop();
    showSelectedSubSummeryDialog(context, target);
  }
}
