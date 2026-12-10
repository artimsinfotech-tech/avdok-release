import 'package:avdok/all_pages_and_component_tree/Settings/Common/plan_usage_panel.dart';
import 'package:avdok/services/plan_access.dart';
import 'package:avdok/Global/Components/trial_status_pill.dart';
import 'package:avdok/Global/widgets/app_back_button.dart';
import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../services/globals.dart';
import '../../../models/subscription_model.dart';
import '../../../models/firm_model.dart';
import '../Common/payment_history_card.dart';
import '../Common/subscription_list.dart';
import '../Common/selected_sub_summery.dart';
import '../../../services/mobile_payment_gate.dart';

class SubscriptionPhonePage extends StatefulWidget {
  const SubscriptionPhonePage({super.key});

  @override
  State<SubscriptionPhonePage> createState() => _SubscriptionPhonePageState();
}

class _SubscriptionPhonePageState extends State<SubscriptionPhonePage> {
  static const int _pageSize = 20;
  final SupabaseClient _supa = Supabase.instance.client;

  Map<String, dynamic>? _subscriptionFetched;

  final List<Map<String, dynamic>> _payments = [];
  bool _loadingPayments = false;
  bool _hasMorePayments = true;
  int _paymentOffset = 0;
  late final ScrollController _paymentScrollController;
  RealtimeChannel? _paymentChannel;
  RealtimeChannel? _firmChannel;
  bool _attemptedFetch = false;

  @override
  void initState() {
    super.initState();
    _paymentScrollController = ScrollController()..addListener(_onScroll);
    if (Globals.subscriptionDetails == null) {
      _fetchSubscription();
    } else {
      _attemptedFetch = true;
    }
    _fetchPayments();
    _subscribeToPayments();
    _subscribeToFirm();
  }

  @override
  void dispose() {
    _paymentScrollController.removeListener(_onScroll);
    _paymentScrollController.dispose();
    _paymentChannel?.unsubscribe();
    _firmChannel?.unsubscribe();
    super.dispose();
  }

  void _subscribeToPayments() {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;

    _paymentChannel = _supa
        .channel('payment_history_phone_realtime')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'payment_history',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'firm_id',
            value: firmId,
          ),
          callback: (payload) {
            if (!mounted) return;
            final newRow = payload.newRecord;
            if (newRow.isNotEmpty) {
              setState(() {
                _payments.insert(0, newRow);
                _paymentOffset++;
              });
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'payment_history',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'firm_id',
            value: firmId,
          ),
          callback: (payload) {
            if (!mounted) return;
            final updated = payload.newRecord;
            if (updated.isEmpty) return;
            final id = updated['id'];
            setState(() {
              final idx = _payments.indexWhere((p) => p['id'] == id);
              if (idx != -1) _payments[idx] = updated;
            });
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.delete,
          schema: 'public',
          table: 'payment_history',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'firm_id',
            value: firmId,
          ),
          callback: (payload) {
            if (!mounted) return;
            final id = payload.oldRecord['id'];
            if (id == null) return;
            setState(() {
              _payments.removeWhere((p) => p['id'] == id);
              _paymentOffset = _payments.length;
            });
          },
        )
        .subscribe();
  }

  void _subscribeToFirm() {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;

    _firmChannel = _supa
        .channel('firm_subscription_phone_realtime')
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'firms',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: firmId,
          ),
          callback: (payload) {
            if (!mounted) return;
            final updated = payload.newRecord;
            if (updated.isEmpty) return;
            try {
              final current = Globals.firmDetails;
              if (current == null) return;
              final newSubId = updated['subscription_id'] as String?;
              final merged = current.copyWith(
                subscriptionId: newSubId ?? current.subscriptionId,
                paidUptoDate: updated['paid_upto_date'] != null
                    ? DateTime.tryParse(updated['paid_upto_date'] as String)
                    : current.paidUptoDate,
                trialEndsAt: updated['trial_ends_at'] != null
                    ? DateTime.tryParse(
                        updated['trial_ends_at'] as String,
                      )?.toUtc()
                    : current.trialEndsAt,
              );
              Globals.firmDetails = merged;
              if (newSubId != null && newSubId != current.subscriptionId) {
                _supa
                    .from('subscriptions')
                    .select()
                    .eq('id', newSubId)
                    .maybeSingle()
                    .then((data) {
                      if (data != null) {
                        Globals.subscriptionDetails =
                            SubscriptionModel.fromJson(data);
                      }
                    });
              }
            } catch (e) {
              debugPrint('firm realtime patch failed: $e');
            }
          },
        )
        .subscribe();
  }

  void _onScroll() {
    if (_paymentScrollController.position.pixels >=
            _paymentScrollController.position.maxScrollExtent - 100 &&
        !_loadingPayments &&
        _hasMorePayments) {
      _fetchPayments();
    }
  }

  Future<void> _fetchSubscription() async {
    final subId = Globals.firmDetails?.subscriptionId;
    if (subId == null) {
      if (mounted) setState(() => _attemptedFetch = true);
      return;
    }
    try {
      final data = await _supa
          .from('subscriptions')
          .select()
          .eq('id', subId)
          .maybeSingle();
      if (mounted) {
        setState(() {
          _subscriptionFetched = data;
          _attemptedFetch = true;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _attemptedFetch = true);
    }
  }

  Future<void> _fetchPayments() async {
    if (_loadingPayments || !_hasMorePayments) return;
    setState(() => _loadingPayments = true);

    final firmId = Globals.firmDetails?.id;
    if (firmId == null) {
      setState(() {
        _loadingPayments = false;
        _hasMorePayments = false;
      });
      return;
    }

    try {
      final data = await _supa
          .from('payment_history')
          .select('*, coupon_codes(coupon_id)')
          .eq('firm_id', firmId)
          .eq('row_deleted', false)
          .order('created_at', ascending: false)
          .range(_paymentOffset, _paymentOffset + _pageSize - 1);

      if (mounted) {
        setState(() {
          _payments.addAll(List<Map<String, dynamic>>.from(data));
          _paymentOffset += data.length;
          _hasMorePayments = data.length == _pageSize;
          _loadingPayments = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _loadingPayments = false);
    }
  }

  Map<String, dynamic>? _activeSubscriptionMap() {
    final global = Globals.subscriptionDetails;
    if (global != null) {
      return {
        'subscription_name': global.subscriptionName,
        'monthly_price_without_gst': global.monthlyPriceWithoutGst,
        'yearly_price_without_gst': global.yearlyPriceWithoutGst,
        'max_active_employee_user': global.maxActiveEmployeeUser,
        'max_cases': global.maxCases,
        'max_invoice': global.maxInvoice,
        'storage_size': global.storageSize,
        'max_expence_record': global.maxExpenceRecord,
        'max_data_backup_of_finantial_year':
            global.maxDataBackupOfFinantialYear,
        'max_days_log': global.maxDaysLog,
        'max_emails_per_month': global.maxEmailsPerMonth,
      };
    }
    return _subscriptionFetched;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final user = Globals.userDetails;

    final isAdmin = user?.admin == true || user?.adminAdvocate == true;

    return PhoneScaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        leading: const AppBackButton(),
        backgroundColor: colorScheme.surface,
        elevation: 0,
        title: Align(
          alignment: Alignment.centerRight,
          child: Text(
            'Subscription',
            style: textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurface,
            ),
          ),
        ),
      ),
      body: !isAdmin
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainerHighest.withValues(
                          alpha: 0.4,
                        ),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.lock_outline_rounded,
                        size: 30,
                        color: colorScheme.onSurface.withValues(alpha: 0.2),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Access Restricted',
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Subscription management is only available to firm administrators.',
                      textAlign: TextAlign.center,
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.5),
                      ),
                    ),
                  ],
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              children: [
                // ── Current Plan ──
                ValueListenableBuilder<SubscriptionModel?>(
                  valueListenable: Globals.subscriptionDetailsListenable,
                  builder: (context, sub, _) {
                    return ValueListenableBuilder<FirmModel?>(
                      valueListenable: Globals.firmDetailsListenable,
                      builder: (context, firm, _) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _sectionLabel(
                              textTheme,
                              colorScheme,
                              'CURRENT PLAN',
                            ),
                            const SizedBox(height: 8),
                            _buildSubscriptionCard(colorScheme, textTheme),
                            const SizedBox(height: 32),
                          ],
                        );
                      },
                    );
                  },
                ),

                // ── Usage (admins) ──
                const PlanUsagePanel(),

                // ── Payment History ──
                _sectionLabel(textTheme, colorScheme, 'PAYMENT HISTORY'),
                const SizedBox(height: 8),
                _buildPaymentHistory(colorScheme, textTheme),
                const SizedBox(height: 32),
              ],
            ),
    );
  }

  Widget _buildSubscriptionCard(ColorScheme colorScheme, TextTheme textTheme) {
    final sub = _activeSubscriptionMap();
    final planName = (sub?['subscription_name'] as String?) ?? 'No Active Plan';

    if (sub == null && !_attemptedFetch) {
      return Container(
        height: 180,
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: colorScheme.outline.withValues(alpha: 0.2)),
        ),
        child: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }

    final maxEmployees =
        (sub?['max_active_employee_user'] as num?)?.toInt() ?? 0;
    final maxCases = (sub?['max_cases'] as num?)?.toInt() ?? 0;
    final maxInvoice = (sub?['max_invoice'] as num?)?.toInt() ?? 0;
    final storageSize = (sub?['storage_size'] as num?)?.toInt() ?? 0;
    final maxExpence = (sub?['max_expence_record'] as num?)?.toInt() ?? 0;
    final maxBackup =
        (sub?['max_data_backup_of_finantial_year'] as num?)?.toInt() ?? 0;
    final maxDaysLog = (sub?['max_days_log'] as num?)?.toInt() ?? 0;
    final maxEmails = (sub?['max_emails_per_month'] as num?)?.toInt() ?? 0;

    final accentColor = colorScheme.onSurface;

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: accentColor.withValues(alpha: 0.45)),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header band
            Container(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    accentColor.withValues(alpha: 0.16),
                    accentColor.withValues(alpha: 0.04),
                  ],
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: accentColor,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Icon(
                      Icons.workspace_premium_rounded,
                      color: colorScheme.surface,
                      size: 28,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                planName,
                                style: textTheme.titleLarge?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.2,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (sub != null)
                              ValueListenableBuilder<FirmModel?>(
                                valueListenable: Globals.firmDetailsListenable,
                                builder: (context, firm, _) {
                                  final paidUpto = firm?.paidUptoDate;
                                  if (paidUpto == null) {
                                    return const TrialStatusPill();
                                  }
                                  final now = DateTime.now();
                                  final todayDate = DateTime(
                                    now.year,
                                    now.month,
                                    now.day,
                                  );
                                  final paidUptoDate = DateTime(
                                    paidUpto.year,
                                    paidUpto.month,
                                    paidUpto.day,
                                  );
                                  final isExpired = todayDate.isAfter(
                                    paidUptoDate,
                                  );
                                  final daysUntilExpiry = paidUptoDate
                                      .difference(todayDate)
                                      .inDays;
                                  final color = isExpired
                                      ? Colors.red.shade600
                                      : Colors.green.shade600;

                                  String? expiryText;
                                  if (!isExpired && daysUntilExpiry <= 5) {
                                    expiryText = switch (daysUntilExpiry) {
                                      0 => 'Will expire today',
                                      1 => 'Will expire tomorrow',
                                      _ =>
                                        'Will expire in $daysUntilExpiry days',
                                    };
                                  }

                                  return Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: color,
                                          borderRadius: BorderRadius.circular(
                                            999,
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              isExpired
                                                  ? Icons.cancel_rounded
                                                  : Icons.check_rounded,
                                              size: 11,
                                              color: Colors.white,
                                            ),
                                            const SizedBox(width: 3),
                                            Text(
                                              isExpired ? 'Expired' : 'Active',
                                              style: textTheme.labelSmall
                                                  ?.copyWith(
                                                    color: Colors.white,
                                                    fontWeight: FontWeight.w700,
                                                    fontSize: 10,
                                                  ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      if (expiryText != null) ...[
                                        const SizedBox(height: 4),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: colorScheme.error,
                                            borderRadius: BorderRadius.circular(
                                              999,
                                            ),
                                          ),
                                          child: Text(
                                            expiryText,
                                            style: textTheme.labelSmall
                                                ?.copyWith(
                                                  color: Colors.white,
                                                  fontWeight: FontWeight.w700,
                                                  fontSize: 10,
                                                ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  );
                                },
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        ValueListenableBuilder<FirmModel?>(
                          valueListenable: Globals.firmDetailsListenable,
                          builder: (context, firm, _) {
                            final paidUpto = firm?.paidUptoDate;
                            if (paidUpto == null) {
                              return const TrialStatusPill(compact: false);
                            }
                            final tertiary = colorScheme.tertiary;
                            return Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: tertiary.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: tertiary.withValues(alpha: 0.3),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.event_rounded,
                                    size: 14,
                                    color: tertiary,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    'Expires on ${DateFormat('dd MMM yyyy').format(paidUpto)}',
                                    style: textTheme.labelSmall?.copyWith(
                                      color: tertiary,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (sub != null) ...[
              // Feature chips — 2-column grid for mobile
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final chipWidth = (constraints.maxWidth - 8) / 2;
                    return Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        SizedBox(
                          width: chipWidth,
                          child: _buildLimitChip(
                            colorScheme,
                            textTheme,
                            accentColor,
                            Icons.people_outline_rounded,
                            'Active Employees',
                            '$maxEmployees',
                          ),
                        ),
                        SizedBox(
                          width: chipWidth,
                          child: _buildLimitChip(
                            colorScheme,
                            textTheme,
                            accentColor,
                            Icons.gavel_rounded,
                            'Cases',
                            maxCases > 0 ? '$maxCases' : 'Unlimited',
                          ),
                        ),
                        SizedBox(
                          width: chipWidth,
                          child: _buildLimitChip(
                            colorScheme,
                            textTheme,
                            accentColor,
                            Icons.receipt_long_rounded,
                            'Invoices Per FY',
                            '$maxInvoice',
                          ),
                        ),
                        SizedBox(
                          width: chipWidth,
                          child: _buildLimitChip(
                            colorScheme,
                            textTheme,
                            accentColor,
                            Icons.cloud_outlined,
                            'Storage',
                            _formatBytes(storageSize),
                          ),
                        ),
                        SizedBox(
                          width: chipWidth,
                          child: _buildLimitChip(
                            colorScheme,
                            textTheme,
                            accentColor,
                            Icons.money_off_csred_outlined,
                            'Expenses Per FY',
                            '$maxExpence',
                          ),
                        ),
                        SizedBox(
                          width: chipWidth,
                          child: _buildLimitChip(
                            colorScheme,
                            textTheme,
                            accentColor,
                            Icons.backup_outlined,
                            'FY Backups',
                            '$maxBackup Fin. Year${maxBackup == 1 ? '' : 's'}',
                          ),
                        ),
                        SizedBox(
                          width: chipWidth,
                          child: _buildLimitChip(
                            colorScheme,
                            textTheme,
                            accentColor,
                            Icons.history_rounded,
                            'Log Days',
                            '$maxDaysLog',
                          ),
                        ),
                        SizedBox(
                          width: chipWidth,
                          child: _buildLimitChip(
                            colorScheme,
                            textTheme,
                            accentColor,
                            Icons.mail_outline_rounded,
                            'Emails Per Month',
                            maxEmails > 0 ? '$maxEmails' : 'Unlimited',
                          ),
                        ),
                        // Every plan; USB-token signing is desktop only.
                        SizedBox(
                          width: chipWidth,
                          child: _buildLimitChip(
                            colorScheme,
                            textTheme,
                            accentColor,
                            Icons.draw_rounded,
                            'Digital Signature',
                            'Windows & Mac only',
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              // Footer
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 20),
                child: ValueListenableBuilder<FirmModel?>(
                  valueListenable: Globals.firmDetailsListenable,
                  builder: (context, firm, _) {
                    final sub = Globals.subscriptionDetails;
                    final paidUpto = firm?.paidUptoDate;
                    final isYearlyRenewal =
                        paidUpto != null &&
                        paidUpto.difference(DateTime.now()).inDays > 60;
                    final renewCycle = isYearlyRenewal ? 'yearly' : 'monthly';

                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: accentColor.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: accentColor.withValues(alpha: 0.2),
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.info_outline_rounded,
                                size: 18,
                                color: accentColor,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Prepaid subscription — you will need to recharge manually once your current cycle ends. This plan does not auto-renew.',
                                  style: textTheme.labelSmall?.copyWith(
                                    color: colorScheme.onSurface.withValues(
                                      alpha: 0.75,
                                    ),
                                    fontWeight: FontWeight.w500,
                                    height: 1.35,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        if (paymentsHandledOutsideApp)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Text(
                              kPaymentsNotice,
                              textAlign: TextAlign.center,
                              style: textTheme.labelSmall?.copyWith(
                                color: colorScheme.onSurface.withValues(
                                  alpha: 0.7,
                                ),
                              ),
                            ),
                          ),
                        if (!paymentsHandledOutsideApp ||
                            kMobileOpenWebsiteButton)
                          SizedBox(
                            height: 44,
                            child: ElevatedButton.icon(
                              onPressed: () => paymentsHandledOutsideApp
                                  ? openPaymentsWebsite()
                                  : showSubscriptionListDialog(context),
                              icon: Icon(
                                paymentsHandledOutsideApp
                                    ? Icons.open_in_browser_rounded
                                    : Icons.swap_horiz_rounded,
                                size: 16,
                              ),
                              label: Text(
                                paymentsHandledOutsideApp
                                    ? 'Open in browser'
                                    : PlanAccess.isTrialFirm(firm)
                                    ? 'Choose a Plan'
                                    : 'Change Plan',
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: accentColor,
                                foregroundColor: colorScheme.surface,
                                elevation: 0,
                                shadowColor: Colors.transparent,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                            ),
                          ),
                        // Nothing to renew while on the free trial.
                        if (!paymentsHandledOutsideApp &&
                            sub != null &&
                            !PlanAccess.isTrialFirm(firm) &&
                            (sub.monthlyPriceWithoutGst > 0 ||
                                sub.yearlyPriceWithoutGst > 0)) ...[
                          const SizedBox(height: 10),
                          SizedBox(
                            height: 44,
                            child: OutlinedButton.icon(
                              onPressed: () {
                                showSelectedSubSummeryDialog(
                                  context,
                                  sub,
                                  lockedBillingCycle: renewCycle,
                                );
                              },
                              icon: const Icon(Icons.refresh_rounded, size: 16),
                              label: Text(
                                paidUpto != null &&
                                        !DateTime(
                                          DateTime.now().year,
                                          DateTime.now().month,
                                          DateTime.now().day,
                                        ).isAfter(
                                          DateTime(
                                            paidUpto.year,
                                            paidUpto.month,
                                            paidUpto.day,
                                          ),
                                        )
                                    ? 'Renew for next ${renewCycle == 'yearly' ? 'year' : 'month'}'
                                    : 'Renew',
                              ),
                              style: OutlinedButton.styleFrom(
                                side: BorderSide(
                                  color: accentColor.withValues(alpha: 0.4),
                                ),
                                foregroundColor: accentColor,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildLimitChip(
    ColorScheme colorScheme,
    TextTheme textTheme,
    Color accentColor,
    IconData icon,
    String label,
    String value,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: accentColor.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accentColor.withValues(alpha: 0.22)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: accentColor.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(8),
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: 16, color: accentColor),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  value,
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: colorScheme.onSurface,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 1),
                Text(
                  label,
                  style: textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurface.withValues(alpha: 0.6),
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPaymentHistory(ColorScheme colorScheme, TextTheme textTheme) {
    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          if (_payments.isEmpty && !_loadingPayments)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 48),
              child: Center(
                child: Column(
                  children: [
                    Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainerHighest.withValues(
                          alpha: 0.4,
                        ),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.receipt_long_rounded,
                        size: 30,
                        color: colorScheme.onSurface.withValues(alpha: 0.2),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'No payment history found',
                      style: textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.45),
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Payments will appear here once a subscription is purchased',
                      style: textTheme.labelSmall?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.3),
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            ...List.generate(_payments.length, (i) {
              return PaymentHistoryCard(
                entry: PaymentHistoryEntry.fromMap(_payments[i]),
                index: i,
                onPaymentUpdated: _fetchPayments,
              );
            }),
          if (_loadingPayments)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            ),
        ],
      ),
    );
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const suffixes = ['B', 'KB', 'MB', 'GB', 'TB'];
    final i = (bytes == 0) ? 0 : (bytes.bitLength / 10).floor();
    final value = bytes / (1 << (i * 10));
    return '${value.toStringAsFixed(value >= 100 ? 0 : 1)} ${suffixes[i]}';
  }

  Widget _sectionLabel(
    TextTheme textTheme,
    ColorScheme colorScheme,
    String title,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12, left: 4),
      child: Text(
        title,
        style: textTheme.labelSmall?.copyWith(
          fontWeight: FontWeight.bold,
          letterSpacing: 1.2,
          color: colorScheme.onSurface.withValues(alpha: 0.6),
        ),
      ),
    );
  }
}
