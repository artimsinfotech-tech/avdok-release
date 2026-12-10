import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../../../../Global/Components/section_card.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../database/database.dart' as db
    show AppDatabase, LoanConfiguration;
import '../../../../database/local_to_cloud.dart';
import '../../../../services/globals.dart';

/// Panel for configuring the firm's loan rules: the eligibility waiting
/// period after an employee's joining date, the minimum and maximum loan
/// amounts, the minimum and maximum repayment tenure (in months), whether
/// multiple active loans are allowed, and whether pending requests are
/// auto denied after a grace period (in days).
///
/// Mirrors the Payroll/Attendance Configuration panels' layout: a 480-wide
/// end-drawer with a header and a scrollable stack of [SectionCard]s. Every
/// change is saved to Supabase (`loan_configuration`) via
/// `LocalToCloud.saveLoanConfig` — text fields on focus loss, tab rows
/// immediately — and the live value is mirrored into `DashboardCache.loanConfig`
/// (also restored from SharedPreferences on app start). While offline every
/// input is disabled and taps show a toast.
class LoanConfiguration extends StatefulWidget {
  const LoanConfiguration({super.key, this.asBottomSheet = false});

  /// When true the panel renders full-width with a drag handle and rounded
  /// top corners, suitable for [showModalBottomSheet] on phone layouts.
  final bool asBottomSheet;

  @override
  State<LoanConfiguration> createState() => _LoanConfigurationState();
}

class _LoanConfigurationState extends State<LoanConfiguration> {
  // ── Loan Eligibility (waiting period after joining date) ──────────────────
  final _eligibilityController = TextEditingController(text: '1');
  String _eligibilityUnit = 'months'; // 'days' | 'months' | 'years'

  // ── Loan amount limits (minimum & maximum) ───────────────────────────────
  final _minAmountController = TextEditingController(text: '$_minLoanAmount');
  final _maxAmountController = TextEditingController(text: '10000');

  /// Minimum accepted value for both the minimum and maximum loan amounts.
  static const int _minLoanAmount = 500;

  // ── Loan repayment tenure (minimum & maximum, in months) ──────────────────
  final _minTenureController = TextEditingController(
    text: '$_defaultMinTenure',
  );
  final _maxTenureController = TextEditingController(
    text: '$_defaultMaxTenure',
  );

  /// Floor for both tenure fields: the shortest allowed repayment tenure.
  static const int _minTenureMonths = 1;

  /// Defaults shown for the tenure fields when nothing is configured yet.
  static const int _defaultMinTenure = _minTenureMonths;
  static const int _defaultMaxTenure = 12;

  // ── Multiple loans ────────────────────────────────────────────────────────
  String _multipleLoanMode = 'single'; // 'allow' | 'single'

  // ── Auto deny (pending requests denied automatically) ───────────────
  bool _autoDenyEnabled = false;
  final _autoDenyDaysController = TextEditingController(
    text: '$_defaultAutoDenyDays',
  );

  /// Default number of days for the auto-deny field when nothing is
  /// configured yet, and the value it falls back to when cleared while on.
  static const int _defaultAutoDenyDays = 7;

  /// Floor for the auto-deny days field: at least one day after submission.
  static const int _minAutoDenyDays = 1;

  /// Waiting period parsed from the field; `null` when empty/invalid.
  int? get _eligibilityValue {
    final text = _eligibilityController.text.trim();
    if (text.isEmpty) return null;
    return int.tryParse(text);
  }

  /// Min amount parsed from the field; `null` when empty/invalid (no minimum).
  int? get _minAmountValue {
    final text = _minAmountController.text.trim();
    if (text.isEmpty) return null;
    return int.tryParse(text);
  }

  /// Max amount parsed from the field; `null` when empty/invalid (no limit).
  int? get _maxAmountValue {
    final text = _maxAmountController.text.trim();
    if (text.isEmpty) return null;
    return int.tryParse(text);
  }

  /// Min repayment tenure parsed from the field (months); `null` when
  /// empty/invalid (no minimum).
  int? get _minTenureValue {
    final text = _minTenureController.text.trim();
    if (text.isEmpty) return null;
    return int.tryParse(text);
  }

  /// Max repayment tenure parsed from the field (months); `null` when
  /// empty/invalid (no limit).
  int? get _maxTenureValue {
    final text = _maxTenureController.text.trim();
    if (text.isEmpty) return null;
    return int.tryParse(text);
  }

  /// Auto-deny grace period parsed from the field (days); `null` when
  /// empty/invalid.
  int? get _autoDenyDaysValue {
    final text = _autoDenyDaysController.text.trim();
    if (text.isEmpty) return null;
    return int.tryParse(text);
  }

  // ── Persistence (mirrors Attendance Configuration) ─────────────────────────
  final _eligibilityFocusNode = FocusNode();
  final _minAmountFocusNode = FocusNode();
  final _maxAmountFocusNode = FocusNode();
  final _minTenureFocusNode = FocusNode();
  final _maxTenureFocusNode = FocusNode();
  final _autoDenyDaysFocusNode = FocusNode();
  bool _isSaving = false;

  String _id() => DashboardCache.loanConfig?.id ?? const Uuid().v4();

  @override
  void initState() {
    super.initState();
    _applyConfig(DashboardCache.loanConfig);
    DashboardCache.loanConfigNotifier.addListener(_onConfigChanged);
    _eligibilityFocusNode.addListener(_onEligibilityFocusChanged);
    _minAmountFocusNode.addListener(_onMinAmountFocusChanged);
    _maxAmountFocusNode.addListener(_onMaxAmountFocusChanged);
    _minTenureFocusNode.addListener(_onMinTenureFocusChanged);
    _maxTenureFocusNode.addListener(_onMaxTenureFocusChanged);
    _autoDenyDaysFocusNode.addListener(_onAutoDenyDaysFocusChanged);
    if (DashboardCache.loanConfig == null) {
      _loadInitialConfig();
    }
  }

  /// Loads configuration from local Drift database or Supabase if
  /// not already cached in [DashboardCache.loanConfig]. If no configuration
  /// exists in either place, initializes and saves the default configuration.
  Future<void> _loadInitialConfig() async {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;
    try {
      final dbInst = db.AppDatabase.instance;
      final local = await (dbInst.select(dbInst.loanConfigurations)
            ..where((t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false)))
          .getSingleOrNull();
      if (local != null) {
        DashboardCache.loanConfig = local;
        if (mounted) _applyConfig(local);
        return;
      }
      if (Globals.internet.value) {
        final row = await Supabase.instance.client
            .from('loan_configuration')
            .select()
            .eq('firm_id', firmId)
            .maybeSingle();
        if (row != null) {
          final cfg = db.LoanConfiguration(
            id: row['id'] as String,
            createdAt: DateTime.tryParse(row['created_at']?.toString() ?? '') ??
                DateTime.now(),
            updatedAt: DateTime.tryParse(row['updated_at']?.toString() ?? ''),
            rowDeleted: row['row_deleted'] as bool? ?? false,
            firmId: row['firm_id'] as String?,
            eligibilityValue: row['eligibility_value'] as int? ?? 1,
            eligibilityUnit: row['eligibility_unit'] as String? ?? 'months',
            minLoanAmount: row['min_loan_amount'] as int?,
            maxLoanAmount: row['max_loan_amount'] as int?,
            minTenureMonths: row['min_tenure_months'] as int?,
            maxTenureMonths: row['max_tenure_months'] as int?,
            multipleLoansAllowed:
                row['multiple_loans_allowed'] as bool? ?? false,
            autoDenyEnabled: row['auto_deny_enabled'] as bool? ?? false,
            autoDenyDays: row['auto_deny_days'] as int?,
          );
          DashboardCache.loanConfig = cfg;
          if (mounted) _applyConfig(cfg);
          return;
        } else {
          // No configuration row in cloud or local — auto-save defaults
          await _saveConfig();
        }
      }
    } catch (e) {
      debugPrint('Error loading loan configuration: $e');
    }
  }

  /// Populates the form from the last-known configuration
  /// (cache/prefs/sync); keeps the current defaults when null.
  void _applyConfig(db.LoanConfiguration? cfg) {
    if (cfg == null) return;
    void apply() {
      _eligibilityController.text = cfg.eligibilityValue.toString();
      _eligibilityUnit = cfg.eligibilityUnit;
      _minAmountController.text = cfg.minLoanAmount?.toString() ?? '';
      _maxAmountController.text = cfg.maxLoanAmount?.toString() ?? '';
      _minTenureController.text = cfg.minTenureMonths?.toString() ?? '';
      _maxTenureController.text = cfg.maxTenureMonths?.toString() ?? '';
      _multipleLoanMode = cfg.multipleLoansAllowed ? 'allow' : 'single';
      _autoDenyEnabled = cfg.autoDenyEnabled;
      _autoDenyDaysController.text =
          cfg.autoDenyDays?.toString() ?? '$_defaultAutoDenyDays';
    }

    // From initState: set fields directly (build() reads them right after).
    // From the notifier listener: rebuild.
    if (mounted) {
      setState(apply);
    } else {
      apply();
    }
  }

  void _onConfigChanged() {
    if (_isSaving) return;
    _applyConfig(DashboardCache.loanConfig);
  }

  void _onEligibilityFocusChanged() {
    if (_eligibilityFocusNode.hasFocus) return;
    // Fields are readOnly while offline — skip the redundant toast.
    if (!Globals.internet.value) return;
    _saveConfig();
  }

  void _onMinAmountFocusChanged() {
    if (_minAmountFocusNode.hasFocus) return;
    _clampAmountFields();
    if (!Globals.internet.value) return;
    _saveConfig();
  }

  void _onMaxAmountFocusChanged() {
    if (_maxAmountFocusNode.hasFocus) return;
    _clampAmountFields();
    if (!Globals.internet.value) return;
    _saveConfig();
  }

  void _onMinTenureFocusChanged() {
    if (_minTenureFocusNode.hasFocus) return;
    _clampTenureFields();
    if (!Globals.internet.value) return;
    _saveConfig();
  }

  void _onMaxTenureFocusChanged() {
    if (_maxTenureFocusNode.hasFocus) return;
    _clampTenureFields();
    if (!Globals.internet.value) return;
    _saveConfig();
  }

  void _onAutoDenyDaysFocusChanged() {
    if (_autoDenyDaysFocusNode.hasFocus) return;
    _clampAutoDenyDays();
    if (!Globals.internet.value) return;
    _saveConfig();
  }

  /// Clamps the auto-deny days field on focus loss so a valid grace period
  /// is always saved while the toggle is on: a cleared field falls back to
  /// [_defaultAutoDenyDays], and values below [_minAutoDenyDays] are raised
  /// to it. Does nothing while the toggle is off — the value is unused then.
  void _clampAutoDenyDays() {
    if (!_autoDenyEnabled) return;

    final text = _autoDenyDaysController.text.trim();
    final parsed = text.isEmpty ? null : int.tryParse(text);
    if (parsed != null && parsed >= _minAutoDenyDays) return;

    _autoDenyDaysController.text =
        parsed == null ? '$_defaultAutoDenyDays' : '$_minAutoDenyDays';
    ToastService.show(
      parsed == null
          ? 'Enter a valid number of days (at least $_minAutoDenyDays)'
          : 'Auto deny days must be at least $_minAutoDenyDays '
                'day${_minAutoDenyDays == 1 ? '' : 's'}',
      type: ToastType.error,
    );
    if (mounted) setState(() {});
  }

  /// Rejects auto-deny values below the one-day minimum as soon as they are
  /// entered. Empty is allowed while typing and handled on focus loss.
  void _onAutoDenyDaysChanged(String value) {
    final parsed = int.tryParse(value.trim());
    if (parsed != null && parsed < _minAutoDenyDays) {
      _autoDenyDaysController.value = _autoDenyDaysController.value.copyWith(
        text: '$_minAutoDenyDays',
        selection: TextSelection.collapsed(offset: '$_minAutoDenyDays'.length),
        composing: TextRange.empty,
      );
      ToastService.show(
        'Auto deny days must be at least $_minAutoDenyDays '
        'day${_minAutoDenyDays == 1 ? '' : 's'}',
        type: ToastType.error,
      );
    }
    setState(() {});
  }

  /// Toggle handler: persists immediately so the rule takes effect (or
  /// stops) right away, mirroring the tab rows' behaviour.
  void _onAutoDenyToggled(bool value) {
    setState(() => _autoDenyEnabled = value);
    _saveConfig();
  }

  /// Clamps the amount fields to their floors on focus loss so only valid
  /// limits are ever saved: the minimum cannot go below [_minLoanAmount],
  /// and the maximum cannot go below the minimum (or [_minLoanAmount] when
  /// no minimum is set) — a lower maximum is raised up to that floor.
  void _clampAmountFields() {
    var changed = false;

    final minText = _minAmountController.text.trim();
    final minParsed = minText.isEmpty ? null : int.tryParse(minText);
    if (minParsed != null && minParsed < _minLoanAmount) {
      _minAmountController.text = '$_minLoanAmount';
      changed = true;
      ToastService.show(
        'Minimum loan amount must be at least $_minLoanAmount',
        type: ToastType.error,
      );
    }

    // Re-read after the clamp above so a just-raised minimum is respected.
    final minAmount = _minAmountValue;
    final maxText = _maxAmountController.text.trim();
    final maxParsed = maxText.isEmpty ? null : int.tryParse(maxText);
    if (maxParsed != null) {
      final maxFloor = minAmount ?? _minLoanAmount;
      if (maxParsed < maxFloor) {
        _maxAmountController.text = '$maxFloor';
        changed = true;
        // Message depends on whether a minimum is actually set — when the
        // minimum is empty the maximum's floor is [_minLoanAmount] instead.
        ToastService.show(
          minAmount != null
              ? 'Maximum loan amount cannot be less than the minimum '
                    'loan amount'
              : 'Maximum loan amount must be at least $_minLoanAmount',
          type: ToastType.error,
        );
      }
    }

    if (changed && mounted) setState(() {});
  }

  /// Clamps the tenure fields to their floors on focus loss so only valid
  /// limits are ever saved: the minimum cannot go below [_minTenureMonths],
  /// and the maximum cannot go below the minimum (or [_minTenureMonths] when
  /// no minimum is set) — a lower maximum is raised up to that floor.
  void _clampTenureFields() {
    var changed = false;

    final minText = _minTenureController.text.trim();
    final minParsed = minText.isEmpty ? null : int.tryParse(minText);
    if (minParsed != null && minParsed < _minTenureMonths) {
      _minTenureController.text = '$_minTenureMonths';
      changed = true;
      ToastService.show(
        'Minimum loan tenure must be at least $_minTenureMonths '
        'month${_minTenureMonths == 1 ? '' : 's'}',
        type: ToastType.error,
      );
    }

    // Re-read after the clamp above so a just-raised minimum is respected.
    final minTenure = _minTenureValue;
    final maxText = _maxTenureController.text.trim();
    final maxParsed = maxText.isEmpty ? null : int.tryParse(maxText);
    if (maxParsed != null) {
      final maxFloor = minTenure ?? _minTenureMonths;
      if (maxParsed < maxFloor) {
        _maxTenureController.text = '$maxFloor';
        changed = true;
        // Message depends on whether a minimum is actually set — when the
        // minimum is empty the maximum's floor is [_minTenureMonths] instead.
        ToastService.show(
          minTenure != null
              ? 'Maximum loan tenure cannot be less than the minimum '
                    'loan tenure'
              : 'Maximum loan tenure must be at least $_minTenureMonths '
                    'month${_minTenureMonths == 1 ? '' : 's'}',
          type: ToastType.error,
        );
      }
    }

    if (changed && mounted) setState(() {});
  }

  /// Live (per-keystroke) enforcement for the minimum field: the moment the
  /// typed minimum is a valid value (≥ [_minLoanAmount]) that exceeds the
  /// maximum, the maximum is raised to match — in realtime, with an error
  /// toast. The typed field's own floor is enforced on focus loss instead,
  /// since clamping mid-typing would make values like "3000" untypeable.
  void _onMinAmountChanged(String _) {
    setState(() {});
    _enforceMaxFloorLive();
  }

  void _enforceMaxFloorLive() {
    final minAmount = _minAmountValue;
    if (minAmount == null || minAmount < _minLoanAmount) return;

    final maxText = _maxAmountController.text.trim();
    final maxParsed = maxText.isEmpty ? null : int.tryParse(maxText);
    if (maxParsed == null || maxParsed >= minAmount) return;

    _maxAmountController.text = '$minAmount';
    ToastService.show(
      'Maximum loan amount cannot be less than the minimum loan amount',
      type: ToastType.error,
    );
    if (mounted) setState(() {});
  }

  /// Rejects numeric tenure values below the one-month minimum as soon as
  /// they are entered. Empty is still allowed to represent no limit.
  bool _rejectTenureBelowMinimum(
    TextEditingController controller,
    String value,
  ) {
    final parsed = int.tryParse(value.trim());
    if (parsed == null || parsed >= _minTenureMonths) return false;

    controller.value = controller.value.copyWith(
      text: '$_minTenureMonths',
      selection: TextSelection.collapsed(offset: '$_minTenureMonths'.length),
      composing: TextRange.empty,
    );
    ToastService.show(
      'Loan tenure must be at least $_minTenureMonths month',
      type: ToastType.error,
    );
    return true;
  }

  /// Live (per-keystroke) enforcement for the minimum tenure field: the
  /// moment the typed minimum is a valid value (≥ [_minTenureMonths] months)
  /// that exceeds the maximum, the maximum is raised to match.
  void _onMinTenureChanged(String value) {
    _rejectTenureBelowMinimum(_minTenureController, value);
    setState(() {});
    _enforceMaxTenureFloorLive();
  }

  void _onMaxTenureChanged(String value) {
    _rejectTenureBelowMinimum(_maxTenureController, value);
    setState(() {});
  }

  void _enforceMaxTenureFloorLive() {
    final minTenure = _minTenureValue;
    if (minTenure == null || minTenure < _minTenureMonths) return;

    final maxText = _maxTenureController.text.trim();
    final maxParsed = maxText.isEmpty ? null : int.tryParse(maxText);
    if (maxParsed == null || maxParsed >= minTenure) return;

    _maxTenureController.text = '$minTenure';
    ToastService.show(
      'Maximum loan tenure cannot be less than the minimum loan tenure',
      type: ToastType.error,
    );
    if (mounted) setState(() {});
  }

  /// Persists the current form values to Supabase (`loan_configuration`).
  Future<void> _saveConfig() async {
    if (!Globals.checkInternetWithToast()) return;
    _isSaving = true;
    try {
      await LocalToCloud.saveLoanConfig({
        'id': _id(),
        'firm_id': Globals.firmDetails?.id,
        'eligibility_value': _eligibilityValue ?? 1,
        'eligibility_unit': _eligibilityUnit,
        'min_loan_amount': _minAmountValue,
        'max_loan_amount': _maxAmountValue,
        'min_tenure_months': _minTenureValue,
        'max_tenure_months': _maxTenureValue,
        'multiple_loans_allowed': _multipleLoanMode == 'allow',
        'auto_deny_enabled': _autoDenyEnabled,
        'auto_deny_days': _autoDenyDaysValue,
      });
    } finally {
      _isSaving = false;
    }
  }

  /// Shown when the user taps a field/tab while offline.
  void _showOfflineToast() {
    ToastService.show(
      "Action cannot be done because you don't have internet connection",
      type: ToastType.error,
    );
  }

  @override
  void dispose() {
    DashboardCache.loanConfigNotifier.removeListener(_onConfigChanged);
    _eligibilityFocusNode.removeListener(_onEligibilityFocusChanged);
    _minAmountFocusNode.removeListener(_onMinAmountFocusChanged);
    _maxAmountFocusNode.removeListener(_onMaxAmountFocusChanged);
    _minTenureFocusNode.removeListener(_onMinTenureFocusChanged);
    _maxTenureFocusNode.removeListener(_onMaxTenureFocusChanged);
    _autoDenyDaysFocusNode.removeListener(_onAutoDenyDaysFocusChanged);
    _eligibilityController.dispose();
    _minAmountController.dispose();
    _maxAmountController.dispose();
    _minTenureController.dispose();
    _maxTenureController.dispose();
    _autoDenyDaysController.dispose();
    _eligibilityFocusNode.dispose();
    _minAmountFocusNode.dispose();
    _maxAmountFocusNode.dispose();
    _minTenureFocusNode.dispose();
    _maxTenureFocusNode.dispose();
    _autoDenyDaysFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // React live to connectivity changes while the drawer is open — when the
    // connection drops, every field and tab disables and taps show a toast.
    return ValueListenableBuilder<bool>(
      valueListenable: Globals.internet,
      builder: _buildPanel,
    );
  }

  Widget _buildPanel(BuildContext context, bool hasInternet, Widget? child) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isOffline = !hasInternet;

    final asSheet = widget.asBottomSheet;

    return SafeArea(
      child: Container(
        width: asSheet ? double.infinity : 480,
        decoration: BoxDecoration(
          color: colorScheme.surface,
          borderRadius: asSheet
              ? const BorderRadius.only(
                  topLeft: Radius.circular(20),
                  topRight: Radius.circular(20),
                )
              : const BorderRadius.only(
                  topLeft: Radius.circular(12),
                  bottomLeft: Radius.circular(12),
                ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (asSheet)
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(top: 10, bottom: 2),
                  decoration: BoxDecoration(
                    color: colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            // ── Header ────────────────────────────────────────────────────
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: colorScheme.outline.withValues(alpha: 0.6),
                  ),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: colorScheme.primary.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(
                          Icons.settings_rounded,
                          color: colorScheme.primary,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Loan Configurations',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            'Manage loan settings',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                    tooltip: 'Close',
                  ),
                ],
              ),
            ),

            // ── Body ──────────────────────────────────────────────────────
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildEligibilityCard(
                      context,
                      theme,
                      colorScheme,
                      isOffline,
                    ),
                    const SizedBox(height: 12),
                    _buildLoanAmountCard(context, theme, colorScheme, isOffline),
                    const SizedBox(height: 12),
                    _buildLoanTenureCard(
                      context,
                      theme,
                      colorScheme,
                      isOffline,
                    ),
                    const SizedBox(height: 12),
                    _buildMultipleLoansCard(
                      context,
                      theme,
                      colorScheme,
                      isOffline,
                    ),
                    const SizedBox(height: 12),
                    _buildAutoDenyCard(context, theme, colorScheme, isOffline),
                    const SizedBox(height: 20),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Card 1: Loan Eligibility ───────────────────────────────────────────────

  Widget _buildEligibilityCard(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
    bool isOffline,
  ) {
    final value = _eligibilityValue;

    final String statusText;
    final Color statusColor;
    if (value == null) {
      statusText = 'No eligibility period set yet';
      statusColor = colorScheme.error;
    } else if (value == 0) {
      statusText = 'Employees can apply for a loan immediately after joining';
      statusColor = colorScheme.tertiary;
    } else {
      statusText =
          'Employees can apply for a loan ${_unitLabel(value, _eligibilityUnit)} '
          'after joining';
      statusColor = colorScheme.tertiary;
    }

    return SectionCard(
      title: 'Loan Eligibility',
      icon: Icons.event_available_rounded,
      children: [
        Text(
          'Choose how long an employee must wait after their joining date '
          'before they can apply for a loan.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          statusText,
          style: theme.textTheme.bodySmall?.copyWith(
            color: statusColor,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 12),
        CustomTextField(
          controller: _eligibilityController,
          focusNode: _eligibilityFocusNode,
          title: 'Waiting period after joining',
          hintText: 'e.g. 6',
          showLeadingIcon: true,
          leadingIcon: Icons.hourglass_bottom_rounded,
          isOnlyNumber: true,
          maxLength: 3,
          validate: false,
          readOnly: isOffline,
          enableInteractiveSelection: !isOffline,
          onTap: isOffline ? _showOfflineToast : null,
          fillColor: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
          borderColor: colorScheme.outline.withValues(alpha: 0.5),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 12),
        _ModeTabRow(
          selected: _eligibilityUnit,
          theme: theme,
          cs: colorScheme,
          options: const [
            ('days', 'Days', Icons.calendar_view_day_rounded),
            ('months', 'Months', Icons.calendar_view_month_rounded),
            ('years', 'Years', Icons.calendar_today_rounded),
          ],
          onSelect: (unit) {
            setState(() => _eligibilityUnit = unit);
            _saveConfig();
          },
          disabled: isOffline,
          onDisabledTap: _showOfflineToast,
        ),
        if (value == 0) ...[
          const SizedBox(height: 12),
          const _ModeTip(
            message:
                'A waiting period of 0 means employees can apply for a loan '
                'as soon as they join the firm.',
          ),
        ],
      ],
    );
  }

  // ── Card 2: Loan Amount (minimum & maximum) ────────────────────────────────

  Widget _buildLoanAmountCard(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
    bool isOffline,
  ) {
    final minAmount = _minAmountValue;
    final maxAmount = _maxAmountValue;

    final String statusText;
    final Color statusColor;
    if (minAmount != null && minAmount < _minLoanAmount) {
      statusText = 'Minimum loan amount must be at least $_minLoanAmount';
      statusColor = colorScheme.error;
    } else if (maxAmount != null && maxAmount < _minLoanAmount) {
      statusText = 'Maximum loan amount must be at least $_minLoanAmount';
      statusColor = colorScheme.error;
    } else if (minAmount != null &&
        maxAmount != null &&
        minAmount > maxAmount) {
      statusText = 'Minimum loan amount cannot be greater than the maximum';
      statusColor = colorScheme.error;
    } else if (minAmount == null && maxAmount == null) {
      statusText = 'No loan amount limits set yet';
      statusColor = colorScheme.error;
    } else if (minAmount != null && maxAmount != null) {
      statusText =
          'Employees can apply for a loan between $minAmount and $maxAmount';
      statusColor = colorScheme.tertiary;
    } else if (minAmount != null) {
      statusText = 'Employees must request at least $minAmount (no maximum)';
      statusColor = colorScheme.tertiary;
    } else {
      statusText = 'Employees can apply for a maximum loan of $maxAmount';
      statusColor = colorScheme.tertiary;
    }

    return SectionCard(
      title: 'Loan Amount',
      icon: Icons.account_balance_wallet_rounded,
      children: [
        Text(
          'Set the minimum and maximum loan amount an employee can apply for.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          statusText,
          style: theme.textTheme.bodySmall?.copyWith(
            color: statusColor,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 12),
        CustomTextField(
          controller: _minAmountController,
          focusNode: _minAmountFocusNode,
          title: 'Minimum loan amount',
          hintText: 'e.g. 1000',
          showLeadingIcon: true,
          leadingIcon: Icons.currency_rupee_rounded,
          isOnlyNumber: true,
          maxLength: 9,
          validate: false,
          readOnly: isOffline,
          enableInteractiveSelection: !isOffline,
          onTap: isOffline ? _showOfflineToast : null,
          fillColor: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
          borderColor: colorScheme.outline.withValues(alpha: 0.5),
          onChanged: _onMinAmountChanged,
        ),
        if (minAmount != null) ...[
          const SizedBox(height: 8),
          _AmountInWordsRow(amount: minAmount),
        ],
        const SizedBox(height: 12),
        CustomTextField(
          controller: _maxAmountController,
          focusNode: _maxAmountFocusNode,
          title: 'Maximum loan amount',
          hintText: 'e.g. 500000',
          showLeadingIcon: true,
          leadingIcon: Icons.account_balance_wallet_rounded,
          isOnlyNumber: true,
          maxLength: 9,
          validate: false,
          readOnly: isOffline,
          enableInteractiveSelection: !isOffline,
          onTap: isOffline ? _showOfflineToast : null,
          fillColor: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
          borderColor: colorScheme.outline.withValues(alpha: 0.5),
          onChanged: (_) => setState(() {}),
        ),
        if (maxAmount != null) ...[
          const SizedBox(height: 8),
          _AmountInWordsRow(amount: maxAmount),
        ],
        if (minAmount == null && maxAmount == null) ...[
          const SizedBox(height: 12),
          const _ModeTip(
            message:
                'Minimum accepted value is 500. Leave a field empty for no '
                'limit.',
          ),
        ],
      ],
    );
  }

  // ── Card 3: Loan Tenure (repayment period in months) ───────────────────────

  Widget _buildLoanTenureCard(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
    bool isOffline,
  ) {
    final minTenure = _minTenureValue;
    final maxTenure = _maxTenureValue;

    final String statusText;
    final Color statusColor;
    if (minTenure != null && minTenure < _minTenureMonths) {
      statusText =
          'Minimum loan tenure must be at least $_minTenureMonths '
          'month${_minTenureMonths == 1 ? '' : 's'}';
      statusColor = colorScheme.error;
    } else if (maxTenure != null && maxTenure < _minTenureMonths) {
      statusText =
          'Maximum loan tenure must be at least $_minTenureMonths '
          'month${_minTenureMonths == 1 ? '' : 's'}';
      statusColor = colorScheme.error;
    } else if (minTenure != null &&
        maxTenure != null &&
        minTenure > maxTenure) {
      statusText = 'Minimum loan tenure cannot be greater than the maximum';
      statusColor = colorScheme.error;
    } else if (minTenure == null && maxTenure == null) {
      statusText = 'No repayment tenure limits set yet';
      statusColor = colorScheme.error;
    } else if (minTenure != null && maxTenure != null) {
      statusText =
          'Employees can repay a loan in a minimum of '
          '${_unitLabel(minTenure, 'months')} and a maximum of '
          '${_unitLabel(maxTenure, 'months')}';
      statusColor = colorScheme.tertiary;
    } else if (minTenure != null) {
      statusText =
          'Employees must take at least ${_unitLabel(minTenure, 'months')} '
          'to repay a loan (no maximum)';
      statusColor = colorScheme.tertiary;
    } else {
      statusText =
          'Employees can repay a loan over up to '
          '${_unitLabel(maxTenure!, 'months')}';
      statusColor = colorScheme.tertiary;
    }

    return SectionCard(
      title: 'Loan Tenure',
      icon: Icons.hourglass_top_rounded,
      children: [
        Text(
          'Set the shortest and longest time an employee can take to repay '
          'the loan amount.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          statusText,
          style: theme.textTheme.bodySmall?.copyWith(
            color: statusColor,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 12),
        CustomTextField(
          controller: _minTenureController,
          focusNode: _minTenureFocusNode,
          title: 'Minimum loan tenure (months)',
          hintText: 'e.g. 1',
          showLeadingIcon: true,
          leadingIcon: Icons.timelapse_rounded,
          isOnlyNumber: true,
          maxLength: 3,
          validate: false,
          readOnly: isOffline,
          enableInteractiveSelection: !isOffline,
          onTap: isOffline ? _showOfflineToast : null,
          fillColor: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
          borderColor: colorScheme.outline.withValues(alpha: 0.5),
          onChanged: _onMinTenureChanged,
        ),
        const SizedBox(height: 12),
        CustomTextField(
          controller: _maxTenureController,
          focusNode: _maxTenureFocusNode,
          title: 'Maximum loan tenure (months)',
          hintText: 'e.g. 12',
          showLeadingIcon: true,
          leadingIcon: Icons.more_time_rounded,
          isOnlyNumber: true,
          maxLength: 3,
          validate: false,
          readOnly: isOffline,
          enableInteractiveSelection: !isOffline,
          onTap: isOffline ? _showOfflineToast : null,
          fillColor: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
          borderColor: colorScheme.outline.withValues(alpha: 0.5),
          onChanged: _onMaxTenureChanged,
        ),
        if (minTenure == null && maxTenure == null) ...[
          const SizedBox(height: 12),
          const _ModeTip(
            message:
                'Minimum accepted tenure is 1 month. Leave a field empty for '
                'no limit.',
          ),
        ],
      ],
    );
  }

  // ── Card 4: Multiple Loans ─────────────────────────────────────────────────

  Widget _buildMultipleLoansCard(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
    bool isOffline,
  ) {
    final isAllowed = _multipleLoanMode == 'allow';

    return SectionCard(
      title: 'Multiple Loans',
      icon: Icons.repeat_rounded,
      children: [
        Text(
          'Choose whether an employee can apply for another loan while one is '
          'still active.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          isAllowed
              ? 'Employees can hold multiple active loans'
              : 'Employees can have only one active loan at a time',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colorScheme.tertiary,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 12),
        _ModeTabRow(
          selected: _multipleLoanMode,
          theme: theme,
          cs: colorScheme,
          options: const [
            ('allow', 'Allow Multiple', Icons.library_add_rounded),
            ('single', 'One At A Time', Icons.looks_one_rounded),
          ],
          onSelect: (value) {
            setState(() => _multipleLoanMode = value);
            _saveConfig();
          },
          disabled: isOffline,
          onDisabledTap: _showOfflineToast,
        ),
        const SizedBox(height: 12),
        _ModeTip(
          message: isAllowed
              ? 'Employees can apply for a new loan even while an existing '
                    'loan is still active.'
              : 'Employees must wait until their current loan is fully repaid '
                    'before applying for another one.',
        ),
      ],
    );
  }

  // ── Card 5: Auto Deny ─────────────────────────────────────────────

  Widget _buildAutoDenyCard(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
    bool isOffline,
  ) {
    final days = _autoDenyDaysValue;
    final validDays = days != null && days >= _minAutoDenyDays;

    final String statusText;
    final Color statusColor;
    if (!_autoDenyEnabled) {
      statusText = 'Pending requests are never denied automatically';
      statusColor = colorScheme.onSurfaceVariant;
    } else if (!validDays) {
      statusText = 'Set how many days after submission to auto deny';
      statusColor = colorScheme.error;
    } else {
      statusText =
          'Pending requests are auto denied '
          '${_unitLabel(days, 'days')} after submission';
      statusColor = colorScheme.tertiary;
    }

    return SectionCard(
      title: 'Auto Deny',
      icon: Icons.auto_delete_rounded,
      children: [
        Text(
          'Automatically deny loan requests that no admin action has been '
          'taken on.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          statusText,
          style: theme.textTheme.bodySmall?.copyWith(
            color: statusColor,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 12),
        // Toggle row. While offline the switch is disabled and tapping the
        // row shows the offline toast instead.
        MouseRegion(
          cursor: isOffline
              ? SystemMouseCursors.basic
              : SystemMouseCursors.click,
          child: GestureDetector(
            onTap: isOffline ? _showOfflineToast : null,
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHighest.withValues(
                  alpha: 0.3,
                ),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Opacity(
                    opacity: isOffline ? 0.5 : 1,
                    child: Icon(
                      Icons.auto_delete_rounded,
                      size: 18,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Auto deny pending requests',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: isOffline
                            ? colorScheme.onSurfaceVariant.withValues(
                                alpha: 0.5,
                              )
                            : colorScheme.onSurface,
                      ),
                    ),
                  ),
                  Switch.adaptive(
                    value: _autoDenyEnabled,
                    // Same toggle color as the app's other switches
                    // (permissions, settings, invoices).
                    activeTrackColor: colorScheme.tertiary,
                    onChanged: isOffline ? null : _onAutoDenyToggled,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_autoDenyEnabled) ...[
          const SizedBox(height: 12),
          CustomTextField(
            controller: _autoDenyDaysController,
            focusNode: _autoDenyDaysFocusNode,
            title: 'Auto deny after (days)',
            hintText: 'e.g. 7',
            showLeadingIcon: true,
            leadingIcon: Icons.schedule_rounded,
            isOnlyNumber: true,
            maxLength: 3,
            validate: false,
            readOnly: isOffline,
            enableInteractiveSelection: !isOffline,
            onTap: isOffline ? _showOfflineToast : null,
            fillColor: colorScheme.surfaceContainerHighest.withValues(
              alpha: 0.3,
            ),
            borderColor: colorScheme.outline.withValues(alpha: 0.5),
            onChanged: _onAutoDenyDaysChanged,
          ),
          const SizedBox(height: 12),
          const _ModeTip(
            message:
                'If a loan request is still pending after this many days of '
                'submission — with no approval or rejection — it is denied '
                'automatically.',
          ),
        ],
      ],
    );
  }
}

// ── Mode tab row (Payroll Configuration's segmented tabs, minus disabled state)

class _ModeTabRow extends StatelessWidget {
  final String selected;
  final List<(String, String, IconData)> options;
  final ThemeData theme;
  final ColorScheme cs;
  final ValueChanged<String> onSelect;

  /// When true the options cannot be switched — taps are routed to
  /// [onDisabledTap] instead (used while offline).
  final bool disabled;
  final VoidCallback? onDisabledTap;

  const _ModeTabRow({
    required this.selected,
    required this.options,
    required this.theme,
    required this.cs,
    required this.onSelect,
    this.disabled = false,
    this.onDisabledTap,
  });

  @override
  Widget build(BuildContext context) {
    final isLight = cs.brightness == Brightness.light;

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: cs.outline.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: options.map((option) {
          final (value, label, icon) = option;
          final isSel = selected == value;
          return Expanded(
            child: Opacity(
              opacity: disabled ? 0.5 : 1,
              child: MouseRegion(
                cursor: disabled
                    ? SystemMouseCursors.basic
                    : SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: disabled
                      ? (onDisabledTap == null ? null : () => onDisabledTap!())
                      : () => onSelect(value),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: isSel
                          ? (isLight ? Colors.black : Colors.white)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          icon,
                          size: 14,
                          color: isSel
                              ? (isLight ? Colors.white : Colors.black)
                              : cs.onSurfaceVariant,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            label,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: isSel
                                  ? (isLight ? Colors.white : Colors.black)
                                  : cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}

// ── Tertiary tip box (private copy of Payroll Configuration's _ModeTip) ───────

class _ModeTip extends StatelessWidget {
  const _ModeTip({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.tertiaryContainer.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colorScheme.tertiary.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.lightbulb_outline_rounded,
            size: 18,
            color: colorScheme.tertiary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── 'Rupees Ten Thousand only' row (under an amount field) ───────────────────

class _AmountInWordsRow extends StatelessWidget {
  const _AmountInWordsRow({required this.amount});

  final int amount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          Icons.spellcheck_rounded,
          size: 14,
          color: colorScheme.onSurfaceVariant,
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            'Rupees ${_titleCaseWords(_amountInWords(amount))} only',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }
}

// ── Helpers ───────────────────────────────────────────────────────────────────

/// '1 day' / '3 days' / '1 month' / '6 months' / '1 year' / '2 years'.
String _unitLabel(int value, String unit) {
  final noun = switch (unit) {
    'months' => 'month',
    'years' => 'year',
    _ => 'day',
  };
  return value == 1 ? noun : '${noun}s';
}

const List<String> _wordOnes = [
  '',
  'one',
  'two',
  'three',
  'four',
  'five',
  'six',
  'seven',
  'eight',
  'nine',
  'ten',
  'eleven',
  'twelve',
  'thirteen',
  'fourteen',
  'fifteen',
  'sixteen',
  'seventeen',
  'eighteen',
  'nineteen',
];

const List<String> _wordTens = [
  '',
  '',
  'twenty',
  'thirty',
  'forty',
  'fifty',
  'sixty',
  'seventy',
  'eighty',
  'ninety',
];

/// Words for 1–99.
String _twoDigitWords(int n) {
  if (n <= 0) return '';
  if (n < 20) return _wordOnes[n];
  final tens = _wordTens[n ~/ 10];
  final ones = n % 10;
  return ones == 0 ? tens : '$tens ${_wordOnes[ones]}';
}

/// Words for 1–999, e.g. 105 → 'one hundred five'.
String _threeDigitWords(int n) {
  if (n <= 0) return '';
  if (n < 100) return _twoDigitWords(n);
  final hundreds = '${_wordOnes[n ~/ 100]} hundred';
  final rest = _twoDigitWords(n % 100);
  return rest.isEmpty ? hundreds : '$hundreds $rest';
}

/// Amount in words using the Indian numbering system
/// (crore / lakh / thousand), e.g. 10000 → 'ten thousand'.
String _amountInWords(int amount) {
  if (amount <= 0) return 'zero';

  final parts = <String>[];
  final crore = amount ~/ 10000000;
  final lakh = (amount ~/ 100000) % 100;
  final thousand = (amount ~/ 1000) % 100;
  final rest = amount % 1000;

  if (crore > 0) parts.add('${_amountInWords(crore)} crore');
  if (lakh > 0) parts.add('${_twoDigitWords(lakh)} lakh');
  if (thousand > 0) parts.add('${_twoDigitWords(thousand)} thousand');
  if (rest > 0) parts.add(_threeDigitWords(rest));
  return parts.join(' ');
}

/// 'ten thousand' → 'Ten Thousand'.
String _titleCaseWords(String words) {
  return words
      .split(' ')
      .where((w) => w.isNotEmpty)
      .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
      .join(' ');
}

/// Phone entry point: opens [LoanConfiguration] as a full-height modal
/// bottom sheet instead of the desktop right-hand drawer.
void showLoanConfigurationSheet(BuildContext context) {
  // Check internet connection first
  if (!Globals.checkInternetWithToast()) return;

  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => const FractionallySizedBox(
      heightFactor: 1,
      child: LoanConfiguration(asBottomSheet: true),
    ),
  );
}

/// Opens the Loan Configuration panel as a right-side drawer (web/desktop).
void showLoanConfiguration(BuildContext context) {
  // Check internet connection first
  if (!Globals.checkInternetWithToast()) return;

  showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Loan Configuration',
    barrierColor: Colors.black54,
    transitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (context, anim1, anim2) => const Align(
      alignment: Alignment.centerRight,
      child: LoanConfiguration(),
    ),
    transitionBuilder: (context, animation, secondary, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
      );
      return SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(1, 0),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      );
    },
  );
}
