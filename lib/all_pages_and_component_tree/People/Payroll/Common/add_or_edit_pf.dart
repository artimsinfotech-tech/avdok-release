import 'dart:convert';
import 'package:avdok/Global/layout/responsive_layout.dart';

import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/Components/section_card.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../services/globals.dart';

/// Statutory EPF contribution rates (percentages of the PF wage).
const double kEmployeePfPct = 12.0;
const double kEmployerEpsPct = 8.33;
const double kEmployerEpfPct = 3.67;

/// Where the monthly PF wage comes from.
/// - 'basic_salary' — resolved live from the employee's per_emp_salary
///   breakup ("Basic Salary" component).
/// - 'custom' — a manually entered amount.
const String kWageTypeBasicSalary = 'basic_salary';
const String kWageTypeCustom = 'custom';

/// One PF wage-configuration snapshot, stored as JSON in
/// `per_employee_pf_config.active_pf` and archived in `pf_history`.
///
/// JSON shape (keys mirror the former flat columns):
/// `{id, pf_wage_for_calculation, pf_wage_type, employee_pf_percentage,
/// employeer_eps_percentage, employeer_epf_percentage}`.
class PfSnapshot {
  /// UUID regenerated every time the wage amount changes.
  final String id;

  /// 'basic_salary' or 'custom'.
  final String pfWageType;

  /// Monthly wage all PF percentages are calculated on.
  final double pfWageForCalculation;

  final double employeePfPercentage;
  final double employerEpsPercentage;
  final double employerEpfPercentage;

  PfSnapshot({
    String? id,
    required this.pfWageType,
    required this.pfWageForCalculation,
    this.employeePfPercentage = kEmployeePfPct,
    this.employerEpsPercentage = kEmployerEpsPct,
    this.employerEpfPercentage = kEmployerEpfPct,
  }) : id = id ?? const Uuid().v4();

  Map<String, dynamic> toJson() => {
    'id': id,
    'pf_wage_for_calculation': pfWageForCalculation,
    'pf_wage_type': pfWageType,
    'employee_pf_percentage': employeePfPercentage,
    'employeer_eps_percentage': employerEpsPercentage,
    'employeer_epf_percentage': employerEpfPercentage,
  };

  factory PfSnapshot.fromJson(Map<String, dynamic> json) => PfSnapshot(
    id: json['id'] as String?,
    pfWageType: json['pf_wage_type'] as String? ?? kWageTypeBasicSalary,
    pfWageForCalculation:
        (json['pf_wage_for_calculation'] as num?)?.toDouble() ?? 0,
    employeePfPercentage:
        (json['employee_pf_percentage'] as num?)?.toDouble() ?? kEmployeePfPct,
    employerEpsPercentage:
        (json['employeer_eps_percentage'] as num?)?.toDouble() ??
        kEmployerEpsPct,
    employerEpfPercentage:
        (json['employeer_epf_percentage'] as num?)?.toDouble() ??
        kEmployerEpfPct,
  );

  /// Null-safe decoder for the TEXT/JSONB column.
  static PfSnapshot? decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return PfSnapshot.fromJson(decoded);
      if (decoded is Map) {
        return PfSnapshot.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {
      // Malformed snapshot — treat as absent.
    }
    return null;
  }

  /// Decodes the archived `pf_history` JSON list (oldest first).
  static List<PfSnapshot> decodeHistory(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final snapshots = <PfSnapshot>[];
      for (final item in decoded) {
        if (item is Map<String, dynamic>) {
          snapshots.add(PfSnapshot.fromJson(item));
        } else if (item is Map) {
          snapshots.add(PfSnapshot.fromJson(Map<String, dynamic>.from(item)));
        }
      }
      return snapshots;
    } catch (_) {
      return const [];
    }
  }
}

class AddOrEditPf extends StatefulWidget {
  final bool edit;

  /// Employee (users.id) the PF configuration belongs to.
  final String employeeId;

  /// Existing PF configuration when editing.
  final PerEmployeePfConfig? initialConfig;

  /// The employee's monthly Basic Salary (resolved from their salary
  /// structure). When null, the panel loads it from per_emp_salary itself.
  final double? initialBasicSalary;

  /// Called after a successful save.
  final VoidCallback? onSaved;

  const AddOrEditPf({
    super.key,
    this.edit = false,
    required this.employeeId,
    this.initialConfig,
    this.initialBasicSalary,
    this.onSaved,
  });

  @override
  State<AddOrEditPf> createState() => _AddOrEditPfState();
}

class _AddOrEditPfState extends State<AddOrEditPf> {
  final NumberFormat _currency = NumberFormat('#,##0.00');

  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  final TextEditingController _uanController = TextEditingController();
  final TextEditingController _pfMemberIdController = TextEditingController();
  final TextEditingController _pfJoiningDateController =
      TextEditingController();
  final TextEditingController _wageController = TextEditingController();

  DateTime? _pfJoiningDate;

  /// 'basic_salary' or 'custom'.
  String _wageType = kWageTypeBasicSalary;

  /// Monthly Basic Salary resolved from per_emp_salary.salary_breakup.
  double? _basicSalary;

  // Initial snapshots for change detection.
  late final String _initialUan;
  late final String _initialPfMemberId;
  late final DateTime? _initialPfJoiningDate;
  late final String _initialWageType;
  late final String _initialWageText;
  late final double? _initialBasicSalary;

  bool _isSaving = false;

  bool get _hasDesktopLayout => !AppBreakpoints.isCompact(context);

  bool get _isCustomWage => _wageType == kWageTypeCustom;

  /// The monthly wage every PF percentage is calculated on.
  double get _pfWage {
    if (_isCustomWage) return double.tryParse(_wageController.text.trim()) ?? 0;
    return _basicSalary ?? 0;
  }

  double get _employeePfAmount => _round2(_pfWage * kEmployeePfPct / 100);
  double get _employerEpsAmount => _round2(_pfWage * kEmployerEpsPct / 100);
  double get _employerEpfAmount => _round2(_pfWage * kEmployerEpfPct / 100);
  double get _totalMonthlyDeposit =>
      _round2(_employeePfAmount + _employerEpsAmount + _employerEpfAmount);

  @override
  void initState() {
    super.initState();

    _basicSalary = widget.initialBasicSalary;
    if (_basicSalary == null) _loadBasicSalary();

    final config = widget.initialConfig;
    _uanController.text = config?.uanNumber ?? '';
    _pfMemberIdController.text = config?.pfMemberId ?? '';
    _pfJoiningDate = config?.pfJoiningDate;
    if (_pfJoiningDate != null) {
      _pfJoiningDateController.text = DateFormat(
        'dd MMM yyyy',
      ).format(_pfJoiningDate!);
    }
    final snapshot = PfSnapshot.decode(config?.activePf);
    _wageType = snapshot?.pfWageType == kWageTypeCustom
        ? kWageTypeCustom
        : kWageTypeBasicSalary;
    if (_isCustomWage) {
      final wage = snapshot?.pfWageForCalculation ?? 0;
      if (wage > 0) _wageController.text = _formatAmountText(wage);
    }

    _initialUan = _uanController.text;
    _initialPfMemberId = _pfMemberIdController.text;
    _initialPfJoiningDate = _pfJoiningDate;
    _initialWageType = _wageType;
    _initialWageText = _wageController.text;
    _initialBasicSalary = _basicSalary;

    _wageController.addListener(_onWageChanged);
  }

  void _onWageChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _wageController.removeListener(_onWageChanged);
    _uanController.dispose();
    _pfMemberIdController.dispose();
    _pfJoiningDateController.dispose();
    _wageController.dispose();
    super.dispose();
  }

  /// Resolves the employee's monthly Basic Salary from their stored
  /// per_emp_salary breakup JSON, e.g.
  /// `[{"name":"Basic Salary","amount":5000,"percentage":50}, ...]`.
  Future<void> _loadBasicSalary() async {
    final firmId = Globals.firmDetails?.id ?? Globals.userDetails?.firmId;
    if (firmId == null || widget.employeeId.isEmpty) return;

    final db = AppDatabase.instance;
    final rows =
        await (db.select(db.perEmpSalary)..where(
              (t) =>
                  t.firmId.equals(firmId) &
                  t.employeeId.equals(widget.employeeId) &
                  t.rowDeleted.equals(false),
            ))
            .get();
    if (rows.isEmpty) return;

    final breakupJson = rows.first.activeSalaryBreakup;
    if (breakupJson == null || breakupJson.isEmpty) return;

    try {
      final list = jsonDecode(breakupJson) as List<dynamic>;
      for (final item in list) {
        if (item is! Map<String, dynamic>) continue;
        final name = (item['name'] as String? ?? '').toLowerCase().trim();
        if (name == 'basic salary' || name.contains('basic salary')) {
          final amount = (item['amount'] as num?)?.toDouble() ?? 0;
          if (amount > 0 && mounted) {
            setState(() => _basicSalary = amount);
          }
          return;
        }
      }
    } catch (_) {
      // Malformed breakup — leave _basicSalary null.
    }
  }

  // ── Derived ───────────────────────────────────────────────────────────

  String _fmt(double amount) => '₹${_currency.format(amount)}';

  /// Plain numeric text for the wage input — no symbol, no grouping.
  String _formatAmountText(double value) {
    if (value <= 0) return '';
    if (value == value.roundToDouble()) return value.toStringAsFixed(0);
    return value
        .toStringAsFixed(2)
        .replaceAll(RegExp(r'0+$'), '')
        .replaceAll(RegExp(r'\.$'), '');
  }

  bool _checkHasChanges() {
    if (_uanController.text.trim() != _initialUan.trim()) return true;
    if (_pfMemberIdController.text.trim() != _initialPfMemberId.trim()) {
      return true;
    }
    if (_pfJoiningDate != _initialPfJoiningDate) return true;
    if (_wageType != _initialWageType) return true;
    if (_isCustomWage && _wageController.text.trim() != _initialWageText) {
      return true;
    }
    if (!_isCustomWage && _basicSalary != _initialBasicSalary) return true;
    return false;
  }

  // ── PF joining date picker ────────────────────────────────────────────

  Future<void> _pickJoiningDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _pfJoiningDate ?? DateTime.now(),
      firstDate: DateTime(1950),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked != null && mounted) {
      setState(() {
        _pfJoiningDate = picked;
        _pfJoiningDateController.text = DateFormat(
          'dd MMM yyyy',
        ).format(picked);
      });
    }
  }

  // ── Save ──────────────────────────────────────────────────────────────

  Future<void> _handleSave() async {
    if (!Globals.checkInternetWithToast()) return;

    final isValid = _formKey.currentState?.validate() ?? false;

    final uan = _uanController.text.trim();
    if (uan.length != 12 || int.tryParse(uan) == null) {
      ToastService.show(
        'UAN number must be exactly 12 digits',
        type: ToastType.error,
      );
      return;
    }
    if (_pfMemberIdController.text.trim().isEmpty) {
      ToastService.show('Please enter the PF member ID', type: ToastType.error);
      return;
    }
    if (_pfJoiningDate == null) {
      ToastService.show(
        'Please select the PF joining date',
        type: ToastType.error,
      );
      return;
    }
    if (!_isCustomWage && (_basicSalary == null || _basicSalary! <= 0)) {
      ToastService.show(
        'Basic Salary not found. Set the employee\'s salary structure first '
        'or choose a custom PF wage.',
        type: ToastType.error,
      );
      return;
    }
    if (_isCustomWage && _pfWage <= 0) {
      ToastService.show(
        'Please enter the PF wage amount',
        type: ToastType.error,
      );
      return;
    }
    if (!isValid) return;

    final firmId = Globals.firmDetails?.id;
    if (firmId == null) {
      ToastService.show('Firm details not found', type: ToastType.error);
      return;
    }
    if (widget.employeeId.isEmpty) {
      ToastService.show('Employee details not found', type: ToastType.error);
      return;
    }

    setState(() => _isSaving = true);

    try {
      final db = AppDatabase.instance;
      final existingRows =
          await (db.select(db.perEmployeePfConfigs)..where(
                (t) =>
                    t.firmId.equals(firmId) &
                    t.employeeId.equals(widget.employeeId) &
                    t.rowDeleted.equals(false),
              ))
              .get();
      final existing = existingRows.isEmpty ? null : existingRows.first;

      final pfData = <String, dynamic>{
        'firm_id': firmId,
        'employee_id': widget.employeeId,
        'uan_number': uan,
        'pf_member_id': _pfMemberIdController.text.trim(),
        'pf_joining_date': _pfJoiningDate!.toIso8601String(),
      };

      // Active PF snapshot: the wage configuration as JSON. A new UUID is
      // minted (and the previous snapshot archived into pf_history) only
      // when the wage amount or wage type actually changed — identity edits
      // (UAN / member ID / joining date) keep the existing snapshot.
      final activeSnapshot = existing == null
          ? null
          : PfSnapshot.decode(existing.activePf);
      final archivedHistory = existing == null
          ? const <PfSnapshot>[]
          : PfSnapshot.decodeHistory(existing.pfHistory);
      final newWage = _round2(_pfWage);
      final wageChanged =
          activeSnapshot == null ||
          activeSnapshot.pfWageType != _wageType ||
          (activeSnapshot.pfWageForCalculation - newWage).abs() > 0.005;

      final op = existing != null
          ? SyncOp(
              tableName: 'per_employee_pf_config',
              data: {
                'id': existing.id,
                ...pfData,
                if (wageChanged) ...{
                  'active_pf': PfSnapshot(
                    pfWageType: _wageType,
                    pfWageForCalculation: newWage,
                  ).toJson(),
                  'pf_history': [
                    ...archivedHistory.map((h) => h.toJson()),
                    if (activeSnapshot != null) activeSnapshot.toJson(),
                  ],
                },
              },
              type: SyncType.update,
              description: 'Updated PF configuration for employee',
            )
          : SyncOp(
              tableName: 'per_employee_pf_config',
              data: {
                'id': const Uuid().v4(),
                ...pfData,
                'active_pf': PfSnapshot(
                  pfWageType: _wageType,
                  pfWageForCalculation: newWage,
                ).toJson(),
                'pf_history': <dynamic>[],
                'row_deleted': false,
              },
              type: SyncType.insert,
              description: 'Added PF configuration for employee',
            );

      if (!mounted) return;
      await LocalToCloud.syncData(
        context: context,
        ops: [op],
        onPop: () {
          ToastService.show(
            widget.edit
                ? 'PF configuration updated successfully'
                : 'PF configured successfully',
            type: ToastType.success,
          );
          widget.onSaved?.call();
          if (mounted) Navigator.pop(context);
        },
      );
    } catch (e) {
      if (!mounted) return;
      ToastService.show(
        'Failed to save PF configuration: $e',
        type: ToastType.error,
      );
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Future<void> _handleClose() async {
    if (!_checkHasChanges()) {
      Navigator.pop(context);
      return;
    }

    final shouldDiscard = await ConfirmationDialog.show(
      context: context,
      title: 'Discard Changes?',
      message:
          'Are you sure you want to discard this PF configuration? '
          'All entered data will be lost.',
      confirmText: 'Discard',
      isDestructive: true,
      icon: Icons.delete_outline_rounded,
      onConfirm: () {}, // The dialog pops itself and resolves to true.
    );

    if (shouldDiscard == true && mounted) {
      Navigator.pop(context);
    }
  }

  // ── Build ─────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _handleClose();
      },
      child: SafeArea(
        child: Container(
          width: _hasDesktopLayout ? 500 : double.infinity,
          constraints: BoxConstraints(
            maxWidth: _hasDesktopLayout ? 500 : double.infinity,
          ),
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: _hasDesktopLayout
                ? const BorderRadius.only(
                    topLeft: Radius.circular(12),
                    bottomLeft: Radius.circular(12),
                  )
                : const BorderRadius.only(
                    topLeft: Radius.circular(12),
                    topRight: Radius.circular(12),
                  ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Header ──────────────────────────────────────────────
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 16,
                ),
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
                            Icons.savings_outlined,
                            color: colorScheme.primary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              widget.edit ? 'Edit PF' : 'Set PF',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              'Provident Fund details and contributions',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    IconButton(
                      onPressed: _handleClose,
                      icon: const Icon(Icons.close_rounded),
                      style: IconButton.styleFrom(
                        hoverColor: colorScheme.error.withValues(alpha: 0.1),
                      ),
                    ),
                  ],
                ),
              ),

              // ── Body ────────────────────────────────────────────────
              Expanded(
                child: Form(
                  key: _formKey,
                  child: ListView(
                    padding: const EdgeInsets.all(24),
                    children: [
                      _buildPfDetailsCard(context),
                      const SizedBox(height: 16),
                      _buildContributionCard(context),
                    ],
                  ),
                ),
              ),

              // ── Footer ──────────────────────────────────────────────
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 16,
                ),
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(
                      color: colorScheme.outline.withValues(alpha: 0.6),
                    ),
                  ),
                ),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _isSaving ? null : _handleSave,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: colorScheme.primary,
                      foregroundColor: colorScheme.onPrimary,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      elevation: 0,
                    ),
                    child: _isSaving
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Text(
                            widget.edit ? 'Save Changes' : 'Set PF',
                            style: const TextStyle(fontWeight: FontWeight.bold),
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

  // ── PF details section card ─────────────────────────────────────────────

  Widget _buildPfDetailsCard(BuildContext context) {
    return SectionCard(
      title: 'PF Details',
      icon: Icons.badge_outlined,
      children: [
        CustomTextField(
          title: 'UAN Number',
          controller: _uanController,
          hintText: 'Enter 12-digit UAN',
          isRequired: true,
          isOnlyNumber: true,
          maxLength: 12,
        ),
        const SizedBox(height: 16),
        CustomTextField(
          title: 'PF Member ID',
          controller: _pfMemberIdController,
          hintText: 'e.g. WB/CAL/0012345/000/0001234',
          isRequired: true,
          isUpperCase: true,
        ),
        const SizedBox(height: 16),
        CustomTextField(
          title: 'PF Joining Date',
          controller: _pfJoiningDateController,
          hintText: 'Select date',
          isRequired: true,
          readOnly: true,
          showTrailingIcon: true,
          trailingIcon: Icons.calendar_today_outlined,
          onTap: _pickJoiningDate,
        ),
        const SizedBox(height: 16),
        CustomDropdown<String>(
          title: 'PF Wages Type',
          value: _wageType,
          hintText: 'Select PF wage type',
          isRequired: true,
          items: const [
            DropdownMenuItem(
              value: kWageTypeBasicSalary,
              child: Text('Basic Salary'),
            ),
            DropdownMenuItem(value: kWageTypeCustom, child: Text('Custom')),
          ],
          onChanged: (value) {
            if (value == null || value == _wageType) return;
            setState(() => _wageType = value);
          },
        ),
        const SizedBox(height: 16),
        if (_isCustomWage)
          CustomTextField(
            title: 'PF Wages (Monthly)',
            controller: _wageController,
            hintText: 'Enter PF wage amount',
            isRequired: true,
            isOnlyNumber: true,
            onChanged: (_) => setState(() {}),
          )
        else
          _basicSalaryField(context),
      ],
    );
  }

  /// Read-only view of the Basic Salary resolved from the salary structure,
  /// used as the PF wage when the wage type is 'basic_salary'.
  Widget _basicSalaryField(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(
                'PF Wages (Basic Salary)',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 4),
            Text(
              '*',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.error,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: colorScheme.outline.withValues(alpha: 0.5),
            ),
          ),
          child: Row(
            children: [
              Icon(
                Icons.payments_outlined,
                size: 18,
                color: colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _basicSalary != null && _basicSalary! > 0
                      ? _fmt(_basicSalary!)
                      : 'Basic Salary not set — configure salary first',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: _basicSalary != null && _basicSalary! > 0
                        ? colorScheme.onSurface
                        : colorScheme.error,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ── Contribution calculation card (12% EPF rules) ──────────────────────

  Widget _buildContributionCard(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return SectionCard(
      title: 'Contribution Calculation',
      icon: Icons.calculate_outlined,
      children: [
        _amountRow(context, 'PF Wage (Monthly)', value: _fmt(_pfWage)),
        const SizedBox(height: 10),
        _amountRow(
          context,
          'Employee Contribution (12%',
          suffix: ' of PF wage)',
          value: _fmt(_employeePfAmount),
        ),
        const SizedBox(height: 10),
        _amountRow(
          context,
          'Employer EPS (8.33%',
          suffix: ' — Pension)',
          value: _fmt(_employerEpsAmount),
        ),
        const SizedBox(height: 10),
        _amountRow(
          context,
          'Employer EPF (3.67%',
          suffix: ' — Provident)',
          value: _fmt(_employerEpfAmount),
        ),
        const SizedBox(height: 12),
        Divider(color: colorScheme.outline.withValues(alpha: 0.8)),
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                'Total Monthly PF Deposit',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            Text(
              _fmt(_totalMonthlyDeposit),
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: colorScheme.primary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: colorScheme.primary.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.info_outline_rounded,
                size: 16,
                color: colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Employee contributes 12% of the PF wage. The employer '
                  'matches it with another 12%, split into EPS (8.33%) and '
                  'EPF (3.67%). Amounts recalculate automatically when the '
                  'wage changes.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _amountRow(
    BuildContext context,
    String label, {
    String? suffix,
    required String value,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Row(
      children: [
        Expanded(
          child: Text.rich(
            TextSpan(
              text: label,
              children: [
                if (suffix != null)
                  TextSpan(
                    text: suffix,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            style: theme.textTheme.bodyMedium,
          ),
        ),
        const SizedBox(width: 12),
        Text(
          value,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

/// Rounds to two decimal places to keep saved amounts tidy.
double _round2(double value) => (value * 100).roundToDouble() / 100;

/// Opens the Add / Edit PF panel: a full-height modal bottom sheet with
/// safe area on phone, the right-side slide-in drawer on web/desktop
/// (same adaptive presentation as the loan panels).
void showAddOrEditPf(
  BuildContext context, {
  bool edit = false,
  required String employeeId,
  PerEmployeePfConfig? initialConfig,
  double? initialBasicSalary,
  VoidCallback? onSaved,
}) {
  final isDesktop = !AppBreakpoints.isCompact(context);
  if (!isDesktop) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => FractionallySizedBox(
        heightFactor: 1,
        child: AddOrEditPf(
          edit: edit,
          employeeId: employeeId,
          initialConfig: initialConfig,
          initialBasicSalary: initialBasicSalary,
          onSaved: onSaved,
        ),
      ),
    );
    return;
  }

  showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Provident Fund',
    barrierColor: Colors.black.withValues(alpha: 0.5),
    transitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (context, animation, secondaryAnimation) {
      return Align(
        alignment: Alignment.centerRight,
        child: Material(
          color: Colors.transparent,
          child: AddOrEditPf(
            edit: edit,
            employeeId: employeeId,
            initialConfig: initialConfig,
            initialBasicSalary: initialBasicSalary,
            onSaved: onSaved,
          ),
        ),
      );
    },
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      return SlideTransition(
        position: Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero)
            .animate(
              CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
            ),
        child: child,
      );
    },
  );
}
