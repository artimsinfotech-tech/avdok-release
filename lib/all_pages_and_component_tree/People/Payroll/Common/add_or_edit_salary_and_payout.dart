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
import 'add_or_edit_pf.dart';

/// Whether the entered salary figure is an annual CTC or a monthly amount.
enum _SalaryMode { ctc, monthly }

/// Which section of the salary & payout editor to display.
enum SalaryPayoutSection { all, salary, payout }

/// One line item of an employee's monthly salary structure
/// (e.g. Basic Salary — ₹45,000 at 40% of the total).
class SalaryStructureComponent {
  final String name;

  /// Monthly amount for this component.
  final double amount;

  /// Percentage of the total salary this component represents. Persisted
  /// alongside [amount] so the breakup split survives round-trips through
  /// the Add/Edit Salary & Payout panel.
  final double? percentage;

  const SalaryStructureComponent({
    required this.name,
    required this.amount,
    this.percentage,
  });

  SalaryStructureComponent copyWith({
    String? name,
    double? amount,
    double? percentage,
  }) => SalaryStructureComponent(
    name: name ?? this.name,
    amount: amount ?? this.amount,
    percentage: percentage ?? this.percentage,
  );

  Map<String, dynamic> toJson() => {
    'name': name,
    'amount': amount,
    if (percentage != null) 'percentage': percentage,
  };

  factory SalaryStructureComponent.fromJson(Map<String, dynamic> json) =>
      SalaryStructureComponent(
        name: json['name'] as String? ?? '',
        amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
        percentage: (json['percentage'] as num?)?.toDouble(),
      );

  @override
  bool operator ==(Object other) =>
      other is SalaryStructureComponent &&
      other.name == name &&
      other.amount == amount &&
      other.percentage == percentage;

  @override
  int get hashCode => Object.hash(name, amount, percentage);
}

/// Payout configuration captured by the salary & payout panel.
class PayoutDetails {
  /// 'Bank' or 'Cash'.
  final String type;
  final String? bankName;
  final String? accountNumber;
  final String? ifscCode;

  const PayoutDetails({
    required this.type,
    this.bankName,
    this.accountNumber,
    this.ifscCode,
  });

  bool get isBank => type == 'Bank';

  @override
  bool operator ==(Object other) =>
      other is PayoutDetails &&
      other.type == type &&
      other.bankName == bankName &&
      other.accountNumber == accountNumber &&
      other.ifscCode == ifscCode;

  @override
  int get hashCode => Object.hash(type, bankName, accountNumber, ifscCode);
}

/// The fixed salary breakup shown in the Add/Edit panel. Every salary is
/// divided across these components by percentage — the split is not editable.
const List<(String, double)> kSalaryBreakupStructure = [
  ('Basic Salary', 50),
  ('House Rent Allowance', 20),
  ('Leave Travel Allowance', 10),
  ('Medical Allowance', 10),
  ('Conveyance Allowance', 10),
];

class AddOrEditSalaryAndPayout extends StatefulWidget {
  final bool edit;
  final SalaryPayoutSection section;

  /// Employee (users.id) the salary & payout belongs to.
  final String employeeId;

  final List<SalaryStructureComponent>? initialComponents;
  final PayoutDetails? initialPayout;

  /// Called with the final salary structure and payout configuration
  /// after a successful save. Amounts are always monthly.
  final void Function(
    List<SalaryStructureComponent> components,
    PayoutDetails payout,
  )?
  onSaved;

  const AddOrEditSalaryAndPayout({
    super.key,
    this.edit = false,
    this.section = SalaryPayoutSection.all,
    required this.employeeId,
    this.initialComponents,
    this.initialPayout,
    this.onSaved,
  });

  @override
  State<AddOrEditSalaryAndPayout> createState() =>
      _AddOrEditSalaryAndPayoutState();
}

class _AddOrEditSalaryAndPayoutState extends State<AddOrEditSalaryAndPayout>
    with SingleTickerProviderStateMixin {
  final NumberFormat _currency = NumberFormat('#,##0.00');

  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  /// CTC (annual) vs monthly entry mode.
  _SalaryMode _mode = _SalaryMode.ctc;
  late final TabController _modeTab;

  /// The total salary figure in the currently selected mode's terms.
  final TextEditingController _totalController = TextEditingController();

  late String _payoutType;
  final TextEditingController _bankNameController = TextEditingController();
  final TextEditingController _accountNumberController =
      TextEditingController();
  final TextEditingController _ifscController = TextEditingController();

  // Initial state snapshots for change detection. The total is compared as
  // its monthly equivalent, so merely switching tabs never registers as a
  // change.
  late final double _initialMonthlyTotal;
  late final PayoutDetails _initialPayout;

  bool _isSaving = false;

  bool get _isCtcMode => _mode == _SalaryMode.ctc;
  bool get _isBankPayout => _payoutType == 'Bank';

  bool get _hasDesktopLayout => !AppBreakpoints.isCompact(context);

  @override
  void initState() {
    super.initState();
    _modeTab = TabController(length: 2, vsync: this);
    _modeTab.addListener(() {
      if (_modeTab.indexIsChanging) return;
      _handleModeChanged();
    });

    final payout = widget.initialPayout ?? const PayoutDetails(type: 'Bank');
    _initialPayout = payout;
    _payoutType = payout.type;
    _bankNameController.text = payout.bankName ?? '';
    _accountNumberController.text = payout.accountNumber ?? '';
    _ifscController.text = payout.ifscCode ?? '';

    // Pre-fill the total from an existing structure (stored amounts are
    // monthly) so the auto-calculated breakup is visible when editing.
    final initial =
        widget.initialComponents ?? const <SalaryStructureComponent>[];
    final monthlyTotal = initial.fold<double>(0, (sum, c) => sum + c.amount);
    _initialMonthlyTotal = _round2(monthlyTotal);
    if (monthlyTotal > 0) {
      _totalController.text = _formatAmountText(monthlyTotal * 12);
    }

    if (_bankNameController.text.isEmpty &&
        _accountNumberController.text.isEmpty) {
      _loadExistingBankDetails();
    }
  }

  @override
  void dispose() {
    _modeTab.dispose();
    _totalController.dispose();
    _bankNameController.dispose();
    _accountNumberController.dispose();
    _ifscController.dispose();
    super.dispose();
  }

  Future<void> _loadExistingBankDetails() async {
    final firmId = Globals.firmDetails?.id ?? Globals.userDetails?.firmId;
    if (firmId == null) return;
    final db = AppDatabase.instance;
    final bankRow =
        await (db.select(db.empBankDetails)..where(
              (t) =>
                  t.firmId.equals(firmId) &
                  t.employeeId.equals(widget.employeeId) &
                  t.rowDeleted.equals(false),
            ))
            .getSingleOrNull();

    if (bankRow != null && mounted) {
      setState(() {
        if (_bankNameController.text.isEmpty) {
          _bankNameController.text = bankRow.bankName ?? '';
        }
        if (_accountNumberController.text.isEmpty) {
          _accountNumberController.text = bankRow.accountNumber ?? '';
        }
        if (_ifscController.text.isEmpty) {
          _ifscController.text = bankRow.ifscCode ?? '';
        }
      });
    }
  }

  // ── Derived values ────────────────────────────────────────────────────

  /// The entered total in the currently selected mode's terms.
  double get _baseAmount => double.tryParse(_totalController.text) ?? 0;

  /// The entered total expressed as a monthly salary.
  double get _monthlyTotal => _isCtcMode ? _baseAmount / 12 : _baseAmount;

  /// The counterpart of the entered total — the monthly salary when the CTC
  /// tab is selected, the annual CTC when the monthly tab is selected.
  double get _convertedAmount =>
      _isCtcMode ? _baseAmount / 12 : _baseAmount * 12;

  /// Monthly amount of a component. The breakup is always shown and saved
  /// in monthly terms, regardless of whether the total was entered as
  /// annual CTC or monthly salary.
  double _amountForPct(double pct) => _round2(_monthlyTotal * pct / 100);

  List<SalaryStructureComponent> get _currentComponents => [
    for (final (name, pct) in kSalaryBreakupStructure)
      SalaryStructureComponent(
        name: name,
        percentage: pct,
        amount: _round2(_monthlyTotal * pct / 100),
      ),
  ];

  PayoutDetails get _currentPayout => PayoutDetails(
    type: _payoutType,
    bankName: _isBankPayout ? _bankNameController.text.trim() : null,
    accountNumber: _isBankPayout ? _accountNumberController.text.trim() : null,
    ifscCode: _isBankPayout ? _ifscController.text.trim() : null,
  );

  bool get _isSalaryAmountChanged =>
      (_monthlyTotal - _initialMonthlyTotal).abs() > 0.005;

  bool get _canSave {
    if (_isSaving) return false;
    if (widget.edit) {
      if (widget.section == SalaryPayoutSection.payout) {
        return _currentPayout != _initialPayout;
      }
      // In edit mode: disable save button if salary amount is not changed.
      if (!_isSalaryAmountChanged) return false;
    }
    return true;
  }

  bool _checkHasChanges() {
    if (widget.section == SalaryPayoutSection.salary) {
      return _isSalaryAmountChanged;
    }
    if (widget.section == SalaryPayoutSection.payout) {
      return _currentPayout != _initialPayout;
    }
    if (_isSalaryAmountChanged) return true;
    if (_currentPayout != _initialPayout) return true;
    return false;
  }

  // ── Mode switching ────────────────────────────────────────────────────

  void _handleModeChanged() {
    final newMode = _modeTab.index == 0 ? _SalaryMode.ctc : _SalaryMode.monthly;
    if (newMode == _mode) return;
    setState(() {
      // Convert the entered figure so the total stays the same salary.
      final monthly = _monthlyTotal;
      _mode = newMode;
      _totalController.text = _formatAmountText(
        newMode == _SalaryMode.ctc ? monthly * 12 : monthly,
      );
    });
  }

  String _fmt(double amount) => '₹${_currency.format(amount)}';

  /// Plain numeric text for the total input — no symbol, no grouping,
  /// trailing zeroes trimmed ("600000", "51250.5").
  String _formatAmountText(double value) {
    if (value <= 0) return '';
    if (value == value.roundToDouble()) return value.toStringAsFixed(0);
    return value
        .toStringAsFixed(2)
        .replaceAll(RegExp(r'0+$'), '')
        .replaceAll(RegExp(r'\.$'), '');
  }

  // ── Save ──────────────────────────────────────────────────────────────

  Future<void> _handleSave() async {
    if (!Globals.checkInternetWithToast()) return;

    // Validate the fields (this will trigger the red borders).
    final isValid = _formKey.currentState?.validate() ?? false;

    final shouldSaveSalary = widget.section != SalaryPayoutSection.payout;
    final shouldSavePayout = widget.section != SalaryPayoutSection.salary;

    if (shouldSaveSalary && _baseAmount <= 0) {
      ToastService.show(
        _isCtcMode
            ? 'Please enter the annual CTC'
            : 'Please enter the monthly salary',
        type: ToastType.error,
      );
      return;
    }

    if (shouldSavePayout && _isBankPayout) {
      final missingBankField = switch ('') {
        _ when _bankNameController.text.trim().isEmpty =>
          'Please enter bank name',
        _ when _accountNumberController.text.trim().isEmpty =>
          'Please enter account number',
        _ when _ifscController.text.trim().isEmpty => 'Please enter IFSC code',
        _ => null,
      };
      if (missingBankField != null) {
        ToastService.show(missingBankField, type: ToastType.error);
        return;
      }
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
      final payout = _currentPayout;
      final components = _currentComponents;
      final db = AppDatabase.instance;
      final ops = <SyncOp>[];

      // ── 1. per_emp_salary — one row per (firm, employee). ──
      final existingSalaryRows =
          await (db.select(db.perEmpSalary)..where(
                (t) =>
                    t.firmId.equals(firmId) &
                    t.employeeId.equals(widget.employeeId) &
                    t.rowDeleted.equals(false),
              ))
              .get();
      final existingSalary = existingSalaryRows.isEmpty
          ? null
          : existingSalaryRows.first;

      if (shouldSaveSalary) {
        final salaryBreakup = <Map<String, dynamic>>[
          for (final c in components) c.toJson(),
        ];

        if (existingSalary != null) {
          // Editing an existing salary: the old active breakup is archived
          // into salary_breakup_history and the new breakup becomes the
          // active structure immediately.
          List<dynamic> history = [];
          if (existingSalary.salaryBreakupHistory != null &&
              existingSalary.salaryBreakupHistory!.isNotEmpty) {
            try {
              final decoded = jsonDecode(existingSalary.salaryBreakupHistory!);
              if (decoded is List) history = List.from(decoded);
            } catch (e) {
              debugPrint('Error parsing salary_breakup_history: $e');
            }
          }

          dynamic oldBreakup;
          if (existingSalary.activeSalaryBreakup != null &&
              existingSalary.activeSalaryBreakup!.isNotEmpty) {
            try {
              oldBreakup = jsonDecode(existingSalary.activeSalaryBreakup!);
            } catch (e) {
              debugPrint('Error decoding activeSalaryBreakup: $e');
            }
          }
          if (oldBreakup == null &&
              widget.initialComponents != null &&
              widget.initialComponents!.isNotEmpty) {
            oldBreakup = [
              for (final c in widget.initialComponents!) c.toJson(),
            ];
          }

          if (oldBreakup != null) {
            history.add({
              'salary_breakup': oldBreakup,
              'total_salary': _initialMonthlyTotal > 0
                  ? _initialMonthlyTotal
                  : existingSalary.totalSalary,
              'updated_at': DateTime.now().toIso8601String(),
            });
          }

          ops.add(
            SyncOp(
              tableName: 'per_emp_salary',
              data: {
                'id': existingSalary.id,
                'firm_id': firmId,
                'employee_id': widget.employeeId,
                'active_salary_breakup': salaryBreakup,
                'total_salary': _round2(_monthlyTotal),
                'payout_type': existingSalary.payoutType ?? payout.type,
                'salary_breakup_history': history,
              },
              type: SyncType.update,
              description: 'Updated salary structure for employee',
            ),
          );
        } else {
          ops.add(
            SyncOp(
              tableName: 'per_emp_salary',
              data: {
                'id': const Uuid().v4(),
                'firm_id': firmId,
                'employee_id': widget.employeeId,
                'active_salary_breakup': salaryBreakup,
                'total_salary': _round2(_monthlyTotal),
                'payout_type': payout.type,
                'salary_breakup_history': [],
                'row_deleted': false,
              },
              type: SyncType.insert,
              description: 'Added salary structure for employee',
            ),
          );
        }
      } else if (shouldSavePayout && existingSalary != null) {
        ops.add(
          SyncOp(
            tableName: 'per_emp_salary',
            data: {
              'id': existingSalary.id,
              'firm_id': firmId,
              'employee_id': widget.employeeId,
              'payout_type': payout.type,
            },
            type: SyncType.update,
            description: 'Updated payout type for employee',
          ),
        );
      }

      // ── 1b. per_employee_pf_config — keep the PF wage in sync. ──
      // When the salary changes and the employee's active PF follows Basic
      // Salary, recompute the PF snapshot from the new breakup and archive
      // the previous snapshot into pf_history. Custom wage types are left
      // untouched.
      if (shouldSaveSalary) {
        final pfRows =
            await (db.select(db.perEmployeePfConfigs)..where(
                  (t) =>
                      t.firmId.equals(firmId) &
                      t.employeeId.equals(widget.employeeId) &
                      t.rowDeleted.equals(false),
                ))
                .get();
        final existingPf = pfRows.isEmpty ? null : pfRows.first;

        if (existingPf != null) {
          final activeSnapshot = PfSnapshot.decode(existingPf.activePf);
          if (activeSnapshot != null &&
              activeSnapshot.pfWageType == kWageTypeBasicSalary) {
            final newBasicSalary = _round2(
              components
                  .where(
                    (c) => c.name.toLowerCase().trim().contains('basic salary'),
                  )
                  .fold<double>(0, (sum, c) => sum + c.amount),
            );

            if (newBasicSalary > 0 &&
                (newBasicSalary - activeSnapshot.pfWageForCalculation).abs() >
                    0.005) {
              final history = PfSnapshot.decodeHistory(
                existingPf.pfHistory,
              ).map((h) => h.toJson()).toList();
              history.add(activeSnapshot.toJson());

              ops.add(
                SyncOp(
                  tableName: 'per_employee_pf_config',
                  data: {
                    'id': existingPf.id,
                    'firm_id': firmId,
                    'employee_id': widget.employeeId,
                    'uan_number': existingPf.uanNumber ?? '',
                    'pf_member_id': existingPf.pfMemberId ?? '',
                    'pf_joining_date': existingPf.pfJoiningDate
                        ?.toIso8601String(),
                    'active_pf': PfSnapshot(
                      pfWageType: kWageTypeBasicSalary,
                      pfWageForCalculation: newBasicSalary,
                    ).toJson(),
                    'pf_history': history,
                  },
                  type: SyncType.update,
                  description:
                      'Updated PF wage from revised salary for employee',
                ),
              );
            }
          }
        }
      }

      // ── 2. emp_bank_details — only maintained for Bank payouts. ──
      if (shouldSavePayout) {
        final existingBankRows =
            await (db.select(db.empBankDetails)..where(
                  (t) =>
                      t.firmId.equals(firmId) &
                      t.employeeId.equals(widget.employeeId),
                ))
                .get();
        final existingBank = existingBankRows.isEmpty
            ? null
            : existingBankRows.first;

        if (payout.isBank) {
          final bankData = <String, dynamic>{
            'firm_id': firmId,
            'employee_id': widget.employeeId,
            'bank_name': _bankNameController.text.trim(),
            'ifsc_code': _ifscController.text.trim(),
            'account_number': _accountNumberController.text.trim(),
          };

          if (existingBank != null) {
            ops.add(
              SyncOp(
                tableName: 'emp_bank_details',
                data: {'id': existingBank.id, ...bankData},
                type: SyncType.update,
                description: 'Updated bank details for employee',
              ),
            );
          } else {
            ops.add(
              SyncOp(
                tableName: 'emp_bank_details',
                data: {
                  'id': const Uuid().v4(),
                  ...bankData,
                  'row_deleted': false,
                },
                type: SyncType.insert,
                description: 'Added bank details for employee',
              ),
            );
          }
        } else if (existingBank != null) {
          // Switched to Cash — soft-delete any stored bank details.
          ops.add(
            SyncOp(
              tableName: 'emp_bank_details',
              data: {'id': existingBank.id, 'row_deleted': true},
              type: SyncType.update,
              description: 'Removed bank details (cash payout) for employee',
            ),
          );
        }
      }

      if (!mounted) return;
      await LocalToCloud.syncData(
        context: context,
        ops: ops,
        onPop: () {
          final successMsg = switch (widget.section) {
            SalaryPayoutSection.salary =>
              widget.edit
                  ? 'Salary structure updated successfully'
                  : 'Salary structure added successfully',
            SalaryPayoutSection.payout =>
              widget.edit
                  ? 'Payout details updated successfully'
                  : 'Payout details saved successfully',
            SalaryPayoutSection.all =>
              widget.edit
                  ? 'Salary & payout updated successfully'
                  : 'Salary & payout added successfully',
          };
          ToastService.show(successMsg, type: ToastType.success);

          final finalComponents = widget.section == SalaryPayoutSection.payout
              ? (widget.initialComponents ?? components)
              : components;
          final finalPayout = widget.section == SalaryPayoutSection.salary
              ? (widget.initialPayout ?? payout)
              : payout;
          widget.onSaved?.call(finalComponents, finalPayout);
          if (mounted) Navigator.pop(context);
        },
      );
    } catch (e) {
      if (!mounted) return;
      ToastService.show(
        'Failed to save salary & payout: $e',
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

    final subject = switch (widget.section) {
      SalaryPayoutSection.salary => 'salary structure',
      SalaryPayoutSection.payout => 'payout details',
      SalaryPayoutSection.all => 'salary & payout',
    };

    final shouldDiscard = await ConfirmationDialog.show(
      context: context,
      title: 'Discard Changes?',
      message:
          'Are you sure you want to discard this $subject? '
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

    final (headerIcon, headerTitle, headerSubtitle) = switch (widget.section) {
      SalaryPayoutSection.salary => (
        Icons.format_list_bulleted_rounded,
        widget.edit ? 'Edit Salary Structure' : 'Add Salary Structure',
        'Salary structure and earnings breakup',
      ),
      SalaryPayoutSection.payout => (
        Icons.payments_outlined,
        widget.edit ? 'Edit Payout Details' : 'Configure Payout Details',
        'Disbursement method and bank account details',
      ),
      SalaryPayoutSection.all => (
        widget.edit
            ? Icons.manage_accounts_outlined
            : Icons.request_quote_outlined,
        widget.edit ? 'Edit Salary & Payout' : 'Add Salary & Payout',
        'Salary structure and payout configuration',
      ),
    };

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
                            headerIcon,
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
                              headerTitle,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              headerSubtitle,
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
                      if (widget.section != SalaryPayoutSection.payout) ...[
                        _buildSalaryTypeCard(context),
                        const SizedBox(height: 16),
                        _buildSalaryStructureCard(context),
                      ],
                      if (widget.section == SalaryPayoutSection.all)
                        const SizedBox(height: 16),
                      if (widget.section != SalaryPayoutSection.salary)
                        _buildPayoutCard(context),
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
                    onPressed: _canSave ? _handleSave : null,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: colorScheme.primary,
                      foregroundColor: colorScheme.onPrimary,
                      disabledBackgroundColor: colorScheme.onSurface.withValues(
                        alpha: 0.12,
                      ),
                      disabledForegroundColor: colorScheme.onSurface.withValues(
                        alpha: 0.38,
                      ),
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
                            widget.edit ? 'Save Changes' : 'Save Details',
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

  // ── Salary type section card (CTC / monthly tabs) ──────────────────────

  Widget _buildSalaryTypeCard(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return SectionCard(
      title: 'Salary Type',
      icon: Icons.account_balance_wallet_outlined,
      children: [
        Container(
          decoration: BoxDecoration(
            color: colorScheme.outline.withValues(alpha: 0.25),
            borderRadius: BorderRadius.circular(10),
          ),
          child: TabBar(
            controller: _modeTab,
            dividerColor: Colors.transparent,
            indicatorSize: TabBarIndicatorSize.tab,
            indicatorPadding: const EdgeInsets.all(3),
            indicator: BoxDecoration(
              color: colorScheme.primary,
              borderRadius: BorderRadius.circular(8),
            ),
            labelColor: colorScheme.onPrimary,
            unselectedLabelColor: colorScheme.onSurfaceVariant,
            labelStyle: const TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 13,
            ),
            unselectedLabelStyle: const TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 13,
            ),
            tabs: const [
              Tab(text: 'CTC Salary', height: 38),
              Tab(text: 'Monthly Salary', height: 38),
            ],
          ),
        ),
        const SizedBox(height: 16),
        CustomTextField(
          controller: _totalController,
          title: _isCtcMode ? 'Annual CTC' : 'Monthly Salary',
          isRequired: true,
          hintText: _isCtcMode ? 'e.g. 600000' : 'e.g. 50000',
          fillColor: colorScheme.outline.withValues(alpha: 0.4),
          isOnlyNumber: true,
          maxLength: 10,
          onChanged: (_) => setState(() {}),
          suffix: Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Text(
              '₹',
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.bold,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          _isCtcMode
              ? 'Enter the total annual cost to company. The breakup below is '
                    'calculated from percentages, and the monthly salary is '
                    'shown beneath it.'
              : 'Enter the gross monthly salary. The breakup below is '
                    'calculated from percentages, and the annual CTC is shown '
                    'beneath it.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
            height: 1.4,
          ),
        ),
      ],
    );
  }

  // ── Salary structure section card ──────────────────────────────────────

  Widget _buildSalaryStructureCard(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return SectionCard(
      title: 'Salary Structure',
      icon: Icons.format_list_bulleted_rounded,
      children: [
        Text(
          'The breakup is auto-calculated from the total above using the '
          'standard percentage split. Component amounts are always shown '
          'and saved as monthly figures.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        if (_isCtcMode) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: colorScheme.primary.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: colorScheme.primary.withValues(alpha: 0.18),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 16,
                  color: colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'CTC salary selected — the breakup below is shown in '
                    'monthly amounts.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        ...List.generate(kSalaryBreakupStructure.length, (index) {
          final (name, pct) = kSalaryBreakupStructure[index];
          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _buildComponentRow(context, name, pct),
          );
        }),
        const SizedBox(height: 4),
        Divider(color: colorScheme.outline.withValues(alpha: 0.8)),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _isCtcMode ? 'Total Annual CTC' : 'Total Gross Salary',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _isCtcMode ? 'Per year' : 'Per month',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Text(
              _fmt(_baseAmount),
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
                color: colorScheme.primary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: colorScheme.primary.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: colorScheme.primary.withValues(alpha: 0.18),
            ),
          ),
          child: Row(
            children: [
              Icon(
                _isCtcMode
                    ? Icons.calendar_month_rounded
                    : Icons.event_available_rounded,
                size: 20,
                color: colorScheme.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _isCtcMode ? 'Monthly Salary' : 'Annual CTC',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _isCtcMode
                          ? 'Total CTC ÷ 12 months'
                          : 'Monthly salary × 12 months',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                _fmt(_convertedAmount),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: colorScheme.primary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildComponentRow(BuildContext context, String name, double pct) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                name,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${_formatPctText(pct)}% of monthly total',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Text(
          _fmt(_amountForPct(pct)),
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.bold,
            color: colorScheme.onSurface,
          ),
        ),
      ],
    );
  }

  // ── Payout section card ────────────────────────────────────────────────

  Widget _buildPayoutCard(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return SectionCard(
      title: 'Payout',
      icon: Icons.payments_outlined,
      children: [
        CustomDropdown<String>(
          title: 'Payout Type',
          value: _payoutType,
          hintText: 'Select payout type',
          isRequired: true,
          fillColor: colorScheme.outline.withValues(alpha: 0.4),
          items: const [
            DropdownMenuItem<String>(
              value: 'Bank',
              child: Text('Bank Transfer'),
            ),
            DropdownMenuItem<String>(value: 'Cash', child: Text('Cash')),
          ],
          onChanged: (value) {
            if (value != null) {
              setState(() => _payoutType = value);
            }
          },
        ),
        const SizedBox(height: 16),
        if (_isBankPayout) ...[
          CustomTextField(
            controller: _bankNameController,
            title: 'Bank Name',
            isRequired: true,
            hintText: 'e.g. HDFC Bank Ltd.',
            fillColor: colorScheme.outline.withValues(alpha: 0.4),
            capitalization: TextCapitalization.words,
          ),
          const SizedBox(height: 16),
          CustomTextField(
            controller: _accountNumberController,
            title: 'Account Number',
            isRequired: true,
            hintText: 'Enter account number',
            fillColor: colorScheme.outline.withValues(alpha: 0.4),
            isOnlyNumber: true,
            maxLength: 18,
          ),
          const SizedBox(height: 16),
          CustomTextField(
            controller: _ifscController,
            title: 'IFSC Code',
            isRequired: true,
            hintText: 'e.g. HDFC0001234',
            fillColor: colorScheme.outline.withValues(alpha: 0.4),
            isUpperCaseAlphanumeric: true,
            maxLength: 11,
          ),
        ] else ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: colorScheme.primary.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: colorScheme.primary.withValues(alpha: 0.18),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.payments_outlined,
                      size: 20,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Cash Payout Selected',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.onSurface,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Salary will be disbursed in cash. No bank details are required for cash payouts.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// Formats a percentage without trailing zeroes (40 → "40", 33.5 → "33.5").
String _formatPctText(double pct) => pct == pct.roundToDouble()
    ? pct.toStringAsFixed(0)
    : pct.toStringAsFixed(2);

/// Rounds to two decimal places to keep saved amounts tidy.
double _round2(double value) => (value * 100).roundToDouble() / 100;

/// Opens the Add / Edit Salary & Payout panel: a full-height modal bottom
/// sheet with safe area on phone, the right-side slide-in drawer on
/// web/desktop (same adaptive presentation as the loan panels).
void showAddOrEditSalaryAndPayout(
  BuildContext context, {
  bool edit = false,
  SalaryPayoutSection section = SalaryPayoutSection.all,
  required String employeeId,
  List<SalaryStructureComponent>? initialComponents,
  PayoutDetails? initialPayout,
  void Function(
    List<SalaryStructureComponent> components,
    PayoutDetails payout,
  )?
  onSaved,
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
        child: AddOrEditSalaryAndPayout(
          edit: edit,
          section: section,
          employeeId: employeeId,
          initialComponents: initialComponents,
          initialPayout: initialPayout,
          onSaved: onSaved,
        ),
      ),
    );
    return;
  }

  showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Salary & Payout',
    barrierColor: Colors.black.withValues(alpha: 0.5),
    transitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (context, animation, secondaryAnimation) {
      return Align(
        alignment: Alignment.centerRight,
        child: Material(
          color: Colors.transparent,
          child: AddOrEditSalaryAndPayout(
            edit: edit,
            section: section,
            employeeId: employeeId,
            initialComponents: initialComponents,
            initialPayout: initialPayout,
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
