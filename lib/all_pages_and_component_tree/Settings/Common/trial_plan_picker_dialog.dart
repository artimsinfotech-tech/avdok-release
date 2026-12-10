import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:avdok/Global/toast/toast_service.dart';
import 'package:avdok/models/firm_model.dart';
import 'package:avdok/models/subscription_model.dart';
import 'package:avdok/models/user_model.dart';
import 'package:avdok/services/globals.dart';
import 'package:avdok/services/mobile_payment_gate.dart';
import 'package:avdok/services/plan_access.dart';
import 'package:avdok/services/subscription_guard.dart';

import 'plan_gate_sign_out_button.dart';

bool _isOpen = false;

/// The non-dismissable "pick a plan for your 7-day free trial" dialog shown
/// while the firm has no plan (PlanState.needsTrialPlan). The choice is saved
/// on the server, so until it is made the dialog comes back on every launch.
///
/// Admins pick a plan; anyone else is asked to wait for the admin. It closes by
/// itself once the firm has a trial (also when started on another device).
///
/// Starting a trial costs nothing, so Android / iOS show it too, without
/// prices; desktop and web also show what the plan costs after the trial.
void showTrialPlanPickerDialog(BuildContext context) {
  if (_isOpen) return;
  _isOpen = true;
  showDialog(
    context: context,
    barrierDismissible: false,
    // Hide the app behind it: nothing is usable until a plan is picked.
    barrierColor: planGateBarrierColor(context),
    builder: (_) => const _TrialPlanPickerDialog(),
  ).then((_) => _isOpen = false);
}

class _TrialPlanPickerDialog extends StatefulWidget {
  const _TrialPlanPickerDialog();

  @override
  State<_TrialPlanPickerDialog> createState() => _TrialPlanPickerDialogState();
}

class _TrialPlanPickerDialogState extends State<_TrialPlanPickerDialog> {
  final SupabaseClient _supa = Supabase.instance.client;
  List<SubscriptionModel> _plans = const [];
  bool _loading = true;
  String? _error;

  /// Plan whose trial is being started (spinner on its button).
  String? _startingId;

  @override
  void initState() {
    super.initState();
    Globals.firmDetailsListenable.addListener(_onFirmChanged);
    _loadPlans();
  }

  @override
  void dispose() {
    Globals.firmDetailsListenable.removeListener(_onFirmChanged);
    super.dispose();
  }

  void _onFirmChanged() {
    if (!mounted) return;
    final firm = Globals.firmDetails;
    if (firm == null || PlanAccess.stateOf(firm) != PlanState.needsTrialPlan) {
      Navigator.of(context).pop();
    }
  }

  bool get _isAdmin {
    final user = Globals.userDetails;
    return user?.admin == true || user?.adminAdvocate == true;
  }

  Future<void> _loadPlans() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await _supa
          .from('subscriptions')
          .select()
          .order('monthly_price_without_gst', ascending: true);
      final plans = rows
          .map((r) => SubscriptionModel.fromJson(r))
          .where(
            (p) => p.monthlyPriceWithoutGst > 0 || p.yearlyPriceWithoutGst > 0,
          )
          .toList();
      if (!mounted) return;
      setState(() {
        _plans = plans;
        _loading = false;
        if (plans.isEmpty) _error = 'No plans are available right now.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error =
            "Couldn't load the plans. Check your connection and try again.";
      });
    }
  }

  Future<void> _startTrial(SubscriptionModel plan) async {
    if (_startingId != null) return;
    if (!Globals.internet.value) {
      ToastService.show(
        'No internet connection. Please reconnect and try again.',
        type: ToastType.error,
      );
      return;
    }
    setState(() => _startingId = plan.id);
    try {
      final rows = await _supa.rpc(
        'start_free_trial',
        params: {'p_subscription_id': plan.id},
      );
      final row = (rows is List && rows.isNotEmpty) ? rows.first : rows;
      if (row is! Map<String, dynamic>) {
        throw StateError('start_free_trial returned no firm');
      }
      // Plan first: the firm change below closes this dialog, and the banner
      // that then appears reads the plan name.
      Globals.subscriptionDetails = plan;
      Globals.firmDetails = FirmModel.fromJson(row);
      Globals.firmConfirmedByServer.value = true;
      ToastService.show(
        'Your 7-day free trial of ${plan.subscriptionName} has started.',
        type: ToastType.success,
      );
    } on PostgrestException catch (e) {
      // Already started (e.g. on another device): reload the firm so the
      // dialog closes, otherwise show the server's reason.
      if (e.message.contains('already used')) {
        await _refreshFirm();
      }
      if (mounted) ToastService.show(e.message, type: ToastType.error);
    } catch (_) {
      if (mounted) {
        ToastService.show(
          "Couldn't start the free trial. Please try again.",
          type: ToastType.error,
        );
      }
    } finally {
      if (mounted) setState(() => _startingId = null);
    }
  }

  Future<void> _refreshFirm() async {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;
    try {
      final row = await _supa
          .from('firms')
          .select()
          .eq('id', firmId)
          .maybeSingle();
      if (row != null) {
        Globals.firmDetails = FirmModel.fromJson(row);
        Globals.firmConfirmedByServer.value = true;
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final isDark = theme.brightness == Brightness.dark;
    final size = MediaQuery.of(context).size;
    final isPhone = size.width < 600;

    return PopScope(
      canPop: false,
      child: Dialog(
        clipBehavior: Clip.antiAlias,
        backgroundColor: Colors.transparent,
        insetPadding: EdgeInsets.symmetric(
          horizontal: isPhone ? 12 : 24,
          vertical: isPhone ? 24 : 32,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
            child: Container(
              constraints: BoxConstraints(
                maxWidth: 980,
                maxHeight: size.height * 0.92,
              ),
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF1A1A1A).withValues(alpha: 0.97)
                    : Colors.white.withValues(alpha: 0.97),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.07)
                      : Colors.black.withValues(alpha: 0.06),
                ),
              ),
              child: ValueListenableBuilder<UserModel?>(
                // A stale cached admin flag must not pick the wrong view.
                valueListenable: Globals.userDetailsListenable,
                builder: (context, _, _) => SingleChildScrollView(
                  padding: EdgeInsets.all(isPhone ? 20 : 32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _header(colorScheme, textTheme),
                      const SizedBox(height: 24),
                      if (!_isAdmin)
                        _waitForAdmin(colorScheme, textTheme)
                      else if (_loading)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 40),
                          child: CircularProgressIndicator(),
                        )
                      else if (_error != null)
                        _errorView(colorScheme, textTheme)
                      else
                        _planGrid(colorScheme, textTheme, isDark, isPhone),
                      const SizedBox(height: 16),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 320),
                        child: const PlanGateSignOutButton(),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(ColorScheme colorScheme, TextTheme textTheme) {
    return Column(
      children: [
        Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            color: colorScheme.tertiary.withValues(alpha: 0.12),
            shape: BoxShape.circle,
          ),
          child: Icon(
            Icons.workspace_premium_rounded,
            size: 32,
            color: colorScheme.tertiary,
          ),
        ),
        const SizedBox(height: 18),
        Text(
          'Start your 7-day free trial',
          textAlign: TextAlign.center,
          style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Text(
          _isAdmin
              ? 'Choose a plan to try free for 7 days. Every feature of the plan '
                    'is unlocked during the trial. To keep using Avdok after '
                    'that, subscribe to a plan.'
              : 'Your firm admin needs to choose a plan to start the 7-day '
                    'free trial before Avdok can be used.',
          textAlign: TextAlign.center,
          style: textTheme.bodyMedium?.copyWith(
            color: colorScheme.onSurface.withValues(alpha: 0.65),
            height: 1.4,
          ),
        ),
      ],
    );
  }

  Widget _waitForAdmin(ColorScheme colorScheme, TextTheme textTheme) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(
          Icons.hourglass_top_rounded,
          size: 18,
          color: colorScheme.onSurface.withValues(alpha: 0.5),
        ),
        const SizedBox(width: 8),
        Text(
          'Waiting for your firm admin…',
          style: textTheme.bodyMedium?.copyWith(
            color: colorScheme.onSurface.withValues(alpha: 0.6),
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  Widget _errorView(ColorScheme colorScheme, TextTheme textTheme) {
    return Column(
      children: [
        Text(
          _error!,
          textAlign: TextAlign.center,
          style: textTheme.bodyMedium?.copyWith(color: colorScheme.error),
        ),
        const SizedBox(height: 14),
        FilledButton.icon(
          onPressed: _loadPlans,
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Retry'),
        ),
      ],
    );
  }

  Widget _planGrid(
    ColorScheme colorScheme,
    TextTheme textTheme,
    bool isDark,
    bool isPhone,
  ) {
    final proIdx = _plans.indexWhere(
      (p) => p.subscriptionName.toLowerCase() == 'pro',
    );
    final popularIdx = proIdx >= 0 ? proIdx : (_plans.length > 1 ? 1 : 0);
    final cards = [
      for (var i = 0; i < _plans.length; i++)
        _planCard(
          colorScheme,
          textTheme,
          isDark,
          _plans[i],
          isPopular: i == popularIdx,
          // Equal-height cards side by side push the button to the bottom; a
          // phone's stacked cards sit in a scroll view, where a Spacer can't.
          pinButtonToBottom: !isPhone,
        ),
    ];
    if (isPhone) {
      return Column(
        children: [
          for (final c in cards) ...[c, const SizedBox(height: 14)],
        ],
      );
    }
    // Up to three plans fit side by side in the dialog; more than that (four
    // with UltraMax) would squeeze the cards, so they go two to a row.
    final perRow = cards.length > 3 ? 2 : cards.length;
    return Column(
      children: [
        for (var start = 0; start < cards.length; start += perRow) ...[
          if (start > 0) const SizedBox(height: 16),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var j = 0; j < perRow; j++) ...[
                  if (j > 0) const SizedBox(width: 16),
                  Expanded(
                    child: start + j < cards.length
                        ? cards[start + j]
                        : const SizedBox(),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _planCard(
    ColorScheme colorScheme,
    TextTheme textTheme,
    bool isDark,
    SubscriptionModel plan, {
    required bool isPopular,
    required bool pinButtonToBottom,
  }) {
    final accent = isPopular ? const Color(0xFF5C6BC0) : colorScheme.tertiary;
    final starting = _startingId == plan.id;
    final busy = _startingId != null;
    final showPrice = !paymentsHandledOutsideApp;

    return Container(
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.03)
            : Colors.black.withValues(alpha: 0.015),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isPopular
              ? accent.withValues(alpha: 0.6)
              : colorScheme.onSurface.withValues(alpha: 0.1),
          width: isPopular ? 1.5 : 1,
        ),
      ),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  plan.subscriptionName,
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (isPopular)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    'Popular',
                    style: textTheme.labelSmall?.copyWith(
                      color: accent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Free for 7 days',
            style: textTheme.titleSmall?.copyWith(
              color: accent,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (showPrice) ...[
            const SizedBox(height: 2),
            Text(
              _afterTrialPrice(plan),
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.55),
              ),
            ),
          ],
          const SizedBox(height: 14),
          _feature(
            colorScheme,
            textTheme,
            Icons.people_alt_rounded,
            _limit(plan.maxActiveEmployeeUser, 'active employees'),
          ),
          _feature(
            colorScheme,
            textTheme,
            Icons.gavel_rounded,
            _limit(plan.maxCases, 'cases'),
          ),
          _feature(
            colorScheme,
            textTheme,
            Icons.receipt_long_rounded,
            _limit(plan.maxInvoice, 'invoices per FY'),
          ),
          _feature(
            colorScheme,
            textTheme,
            Icons.receipt_outlined,
            _limit(plan.maxExpenceRecord, 'expenses per FY'),
          ),
          _feature(
            colorScheme,
            textTheme,
            Icons.cloud_rounded,
            '${SubscriptionGuard.formatBytes(plan.storageSize)} storage',
          ),
          _feature(
            colorScheme,
            textTheme,
            Icons.backup_rounded,
            _limit(plan.maxDataBackupOfFinantialYear, 'FY backups'),
          ),
          _feature(
            colorScheme,
            textTheme,
            Icons.mail_outline_rounded,
            _limit(plan.maxEmailsPerMonth, 'client emails per month'),
          ),
          // Every plan; the USB-token signing runs on desktop only.
          _feature(
            colorScheme,
            textTheme,
            Icons.draw_rounded,
            'Digital signature (Windows & Mac only)',
          ),
          const SizedBox(height: 8),
          if (pinButtonToBottom) const Spacer(),
          SizedBox(
            width: double.infinity,
            height: 44,
            child: ElevatedButton(
              onPressed: busy ? null : () => _startTrial(plan),
              style: ElevatedButton.styleFrom(
                backgroundColor: accent,
                foregroundColor: Colors.white,
                disabledBackgroundColor: accent.withValues(alpha: 0.35),
                disabledForegroundColor: Colors.white70,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                textStyle: textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: starting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Text('Start free trial'),
            ),
          ),
        ],
      ),
    );
  }

  String _limit(int value, String label) =>
      value <= 0 ? 'Unlimited $label' : '$value $label';

  String _afterTrialPrice(SubscriptionModel plan) {
    String rupees(double v) =>
        '₹${v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2)}';
    final m = plan.monthlyPriceWithoutGst;
    final y = plan.yearlyPriceWithoutGst;
    if (m > 0 && y > 0) {
      return 'Then ${rupees(m)}/month or ${rupees(y)}/year + GST';
    }
    if (m > 0) return 'Then ${rupees(m)}/month + GST';
    return 'Then ${rupees(y)}/year + GST';
  }

  Widget _feature(
    ColorScheme colorScheme,
    TextTheme textTheme,
    IconData icon,
    String label,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Icon(icon, size: 15, color: colorScheme.tertiary),
          const SizedBox(width: 8),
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
}
