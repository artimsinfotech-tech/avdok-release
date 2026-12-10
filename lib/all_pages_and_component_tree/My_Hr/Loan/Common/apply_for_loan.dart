import 'dart:async';
import 'package:avdok/Global/layout/responsive_layout.dart';

import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../../../Global/Components/adaptive_profile_avatar.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/Components/section_card.dart';
import '../../../../Global/functions/notification_recipients.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../services/globals.dart';
import '../../../People/Payroll/Common/recurring_payroll_item.dart'
    show formatMonthYear;
import '../../../People/Loan/Common/loan_details_panel.dart'
    show isEmployeeSalaryConfigured;

/// Self-service "Apply for Loan" end-drawer form (My HR → Loan).
///
/// Layout mirrors the Calendar's [AddOrEditAppointment] drawer: a header with
/// a close button, a scrollable [Form] built from [SectionCard]s and a footer
/// submit button with a discard-changes confirmation on pop.
///
/// The body fields map to the `loan` table:
///
/// | Form field       | Table column                             |
/// |------------------|------------------------------------------|
/// | Loan Type        | `loan_title` (preset list + Other)       |
/// | Reason           | `reason`                                 |
/// | Loan Amount      | `loan_amount` (and `balance_amount`)     |
/// | Tenure (Months)  | `tenure_months` (dropdown from config)   |
/// | Repayment Summary| `emi_amount` (loan_amount ÷ tenure)      |
///
/// There is no loan-date field: the repayment schedule is tracked by month
/// only, as 'yyyy-MM' text. `emi_start_month_year` is the application month
/// itself and `emi_end_month_year` is
/// `emi_start_month_year` + tenure − 1, so the loan has exactly
/// `tenure_months` instalment months.
/// Loan amount and tenure limits are enforced from the firm's own row in
/// the `loan_configuration` table (filtered by `firm_id`), and both fields
/// come pre-filled with the configured minimums. The row is
/// inserted with `status: 'Pending'` for the logged-in employee, and an
/// approval notification is queued for the firm's approvers.
///
/// A live "Repayment Summary" card below the form previews the monthly
/// EMI, the salary deduction and the EMI end date as the employee types.
///
/// When [ApplyForLoan.employee] is provided (admin mode, opened from the
/// People → Loan panel), a read-only employee selector appears at the top,
/// the loan is created pre-approved for that employee, and they receive a
/// notification instead of the approvers.
///
/// When [ApplyForLoan.existingLoan] is provided (edit mode, opened from the
/// Request tab's Edit button on a still-pending request), the fields are
/// pre-filled from that row and saving updates it in place — the status,
/// approval fields and notifications are left untouched.
/// Phone entry point: opens [ApplyForLoan] as a full-height modal bottom
/// sheet instead of the desktop right-hand drawer. Discarding unsaved
/// changes is handled by the form's own PopScope.
void showApplyForLoanSheet(
  BuildContext context, {
  AppUser? employee,
  Loan? existingLoan,
  VoidCallback? onCreated,
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => FractionallySizedBox(
      heightFactor: 1,
      child: ApplyForLoan(
        asBottomSheet: true,
        employee: employee,
        existingLoan: existingLoan,
        onCreated: onCreated,
      ),
    ),
  );
}

class ApplyForLoan extends StatefulWidget {
  final VoidCallback? onCreated;

  /// When provided, the form runs in admin mode (People → Loan's "New Loan"
  /// button): the loan is created for this employee, arrives pre-approved,
  /// and the employee is notified. When null — the My HR self-service flow —
  /// the loan is a regular 'Pending' application by the logged-in user.
  final AppUser? employee;

  /// When true the form renders with a drag handle above its header,
  /// suitable for [showModalBottomSheet] on phone layouts.
  final bool asBottomSheet;

  /// When provided, the form edits this still-pending loan request in place
  /// (self-service Request tab's Edit button): the fields are pre-filled
  /// from the row and saving updates it instead of inserting a new one. The
  /// status and approval fields are left untouched.
  final Loan? existingLoan;

  const ApplyForLoan({
    super.key,
    this.onCreated,
    this.employee,
    this.existingLoan,
    this.asBottomSheet = false,
  });

  @override
  State<ApplyForLoan> createState() => ApplyForLoanState();
}

/// Public state class to expose the canPop() method for drawer handling.
class ApplyForLoanState extends State<ApplyForLoan> {
  final _formKey = GlobalKey<FormState>();

  /// Preset loan types offered in the dropdown; picking 'Other' reveals a
  /// text field whose value is stored in `loan_title`.
  static const List<String> _loanTypes = [
    'Personal Loan',
    'Home Loan',
    'Vehicle Loan',
    'Education Loan',
    'Medical Loan',
    'Marriage Loan',
    'Salary Advance',
    'Festival Loan',
    'Travel Loan',
    'Emergency Loan',
    'Other',
  ];

  String? _selectedLoanType;
  int? _selectedTenure;
  final _otherLoanTypeController = TextEditingController();
  final _loanAmountController = TextEditingController();
  final _loanAmountFocusNode = FocusNode();
  final _reasonController = TextEditingController();
  bool _isSaving = false;

  /// Debounce timer for the realtime below-minimum clamp: when the employee
  /// pauses typing on an amount below the configured minimum, it is snapped
  /// up to the minimum. (Amounts above the maximum are clamped instantly,
  /// and tenure is a dropdown limited to configured values.)
  Timer? _amountToastTimer;

  /// The firm's loan configuration row (limits), loaded in initState from
  /// the local `loan_configuration` table filtered by the current firm's id.
  LoanConfiguration? _loanConfig;

  /// Live-watched loans of the target employee (admin mode: the selected
  /// employee, self-service: the logged-in user) — drives the realtime
  /// multiple-loan banner and submit restriction.
  List<Loan> _existingLoans = [];

  /// Live-watched row of the selected employee (admin mode) so the
  /// read-only selector's name and photo stay current while open.
  AppUser? _watchedEmployee;

  StreamSubscription<List<Loan>>? _existingLoansSub;
  StreamSubscription<AppUser?>? _employeeSub;
  StreamSubscription<List<LoanConfiguration>>? _loanConfigSub;

  /// Whether [_applyInitialValues] has already run (on the first config
  /// emission); later config changes must not reset the user's input or the
  /// discard baselines.
  bool _initialValuesApplied = false;

  /// The configuration used for all limit enforcement: the locally loaded
  /// row when available, otherwise [DashboardCache.loanConfig] — the mirror
  /// the configuration panel keeps in sync (it writes straight to Supabase
  /// and does not populate the local Drift table).
  LoanConfiguration? get _activeLoanConfig =>
      _loanConfig ?? DashboardCache.loanConfig;

  /// Amount field text right after the configuration loads (the pre-filled
  /// minimum) — the baseline [_checkHasChanges] compares against so the
  /// pre-filled defaults are not treated as user changes.
  String _initialAmountText = '';

  /// Tenure selected right after the configuration loads (the minimum
  /// option) — the baseline for [_checkHasChanges].
  int? _initialTenure;

  /// Loan type, custom-type text and reason as of the moment the form
  /// opens (empty in apply mode, pre-filled in edit mode) — the remaining
  /// baselines [_checkHasChanges] compares against so pre-filled values
  /// are never treated as user changes.
  String? _initialLoanType;
  String _initialOtherTypeText = '';
  String _initialReason = '';

  bool get _isDesktopOrWeb => !AppBreakpoints.isCompact(context);

  bool get _isOtherLoanType => _selectedLoanType == 'Other';

  /// Admin mode: the loan is being added for another employee (pre-approved).
  bool get _isAdminMode => widget.employee != null;

  /// Edit mode: a still-pending loan request is being modified in place
  /// instead of a new application being created.
  bool get _isEditMode => widget.existingLoan != null;

  /// The employee this loan is for — the live-watched row when available,
  /// falling back to the widget value until the stream emits.
  AppUser? get _targetEmployee => _watchedEmployee ?? widget.employee;

  /// Header title — reflects the form's mode (edit / admin / self-service).
  String get _formTitle => _isEditMode
      ? 'Edit Loan'
      : (_isAdminMode ? 'New Loan' : 'Apply for Loan');

  /// PopScope / close-button discard confirmation text, worded per mode.
  String get _discardMessage => _isEditMode
      ? 'Are you sure you want to discard the changes to this loan request? '
            'All modifications will be lost.'
      : 'Are you sure you want to discard this loan application? All entered data will be lost.';

  /// Whether the target employee already has a loan that is not 'Rejected'
  /// or 'Settled' (realtime, from the watched loans stream).
  bool get _hasBlockingLoan {
    final editedId = widget.existingLoan?.id;
    return _existingLoans.any((loan) {
      // The request being edited is not a blocker for itself — otherwise,
      // under a no-multiple-loans policy, editing the employee's only
      // pending loan would disable its own submit button and show the
      // "already has a loan" banner.
      if (editedId != null && loan.id == editedId) return false;
      final status = loan.status;
      return status == 'Pending' || status == 'Approved' || status == 'Active';
    });
  }

  /// Self-service multiple-loan restriction: the firm forbids multiple
  /// loans and the logged-in employee already has a live one.
  bool get _saveBlockedByRestriction =>
      !_isAdminMode &&
      _activeLoanConfig?.multipleLoansAllowed == false &&
      _hasBlockingLoan;

  /// Tenure options allowed for the current loan amount.
  ///
  /// The firm's configured minimum and maximum remain the hard bounds. Inside
  /// that range, smaller loans expose shorter tenures and progressively larger
  /// loans expose more months. At the minimum amount, at least the first two
  /// configured tenure values are available (for example, 1 and 2 months).
  List<int> get _tenureOptions {
    final config = _activeLoanConfig;
    final minTenure = config?.minTenureMonths ?? 1;
    var maxTenure = config?.maxTenureMonths ?? 12;
    if (maxTenure < minTenure) maxTenure = minTenure;

    final amount = double.tryParse(_loanAmountController.text.trim());
    final amountBasedMax = _amountBasedMaximumTenure(
      amount: amount,
      minTenure: minTenure,
      maxTenure: maxTenure,
      minAmount: config?.minLoanAmount?.toDouble(),
      maxAmount: config?.maxLoanAmount?.toDouble(),
    );

    final options = List<int>.generate(
      amountBasedMax - minTenure + 1,
      (index) => minTenure + index,
    );
    // Edit mode: keep the stored tenure selectable even when a changed
    // configuration no longer exposes it, so the dropdown can render it.
    final selected = _selectedTenure;
    if (selected != null && !options.contains(selected)) {
      options.add(selected);
      options.sort();
    }
    return options;
  }

  int _amountBasedMaximumTenure({
    required double? amount,
    required int minTenure,
    required int maxTenure,
    required double? minAmount,
    required double? maxAmount,
  }) {
    if (maxTenure <= minTenure) return minTenure;
    if (amount == null || amount <= 0) return minTenure;

    final double progress;
    if (minAmount != null && maxAmount != null && maxAmount > minAmount) {
      progress = ((amount - minAmount) / (maxAmount - minAmount)).clamp(
        0.0,
        1.0,
      );
    } else if (maxAmount != null && maxAmount > 0) {
      progress = (amount / maxAmount).clamp(0.0, 1.0);
    } else {
      // Without an amount ceiling there is no reliable scale, so retain the
      // firm's complete configured tenure range.
      return maxTenure;
    }

    final span = maxTenure - minTenure;
    final calculated = minTenure + (progress * span).ceil();
    return calculated.clamp(minTenure + 1, maxTenure);
  }

  /// Selects the amount-based recommended tenure whenever the amount changes.
  /// The employee may still choose any shorter value exposed by the dropdown.
  void _selectRecommendedTenureForAmount() {
    final options = _tenureOptions;
    if (options.isEmpty) return;
    _selectedTenure = options.last;
  }

  String get _tenureGuidance {
    final options = _tenureOptions;
    if (options.length == 1) {
      return 'Based on this loan amount, ${options.first} month is available.';
    }
    return 'Based on this loan amount, ${options.first}–${options.last} months '
        'are available. ${options.last} months is recommended.';
  }

  /// Monthly EMI implied by the entered loan amount and tenure (principal
  /// evenly split across the tenure).
  double? get _calculatedEmi {
    final amount = double.tryParse(_loanAmountController.text.trim());
    final tenure = _selectedTenure;
    if (amount == null || amount <= 0 || tenure == null || tenure <= 0) {
      return null;
    }
    return amount / tenure;
  }

  /// First EMI month — the current application month, so the first
  /// instalment is deducted from the ongoing payroll month (matches
  /// `emi_start_month_year` on the loan row).
  DateTime get _emiStartMonth {
    final today = DateTime.now();
    return DateTime(today.year, today.month);
  }

  /// Last EMI month: start month + tenure − 1, so the number of instalment
  /// months equals the tenure (matches `emi_end_month_year` on the row).
  DateTime? get _emiEndMonth {
    final tenure = _selectedTenure;
    if (tenure == null || tenure <= 0) return null;
    return _addMonths(_emiStartMonth, tenure - 1);
  }

  /// Public method to check if the form can be popped without losing data.
  Future<bool> canPop() async {
    if (!_checkHasChanges()) return true;

    if (!mounted) return true;

    final shouldDiscard = await ConfirmationDialog.show(
      context: context,
      title: 'Discard Changes?',
      message: _discardMessage,
      confirmText: 'Discard',
      isDestructive: true,
      icon: Icons.delete_outline_rounded,
      onConfirm: () {}, // Required but dialog pops itself
    );

    return shouldDiscard == true;
  }

  @override
  void initState() {
    super.initState();
    _loanAmountFocusNode.addListener(_onLoanAmountFocusChanged);
    // Edit mode pre-fills synchronously and locks the initial values, so the
    // configuration stream's first emission cannot overwrite the stored
    // values with the configured defaults.
    if (_isEditMode) _applyExistingLoanValues();
    _watchLoanConfig();
    _watchExistingLoans();
    if (_isAdminMode) _watchEmployee();
  }

  /// Watches the firm's loan configuration row (limits) so the tenure
  /// options and limit enforcement live-update while the form is open
  /// (e.g. an admin edits the configuration in another tab).
  void _watchLoanConfig() {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;
    try {
      final db = AppDatabase.instance;
      _loanConfigSub =
          (db.select(db.loanConfigurations)..where(
                (t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false),
              ))
              .watch()
              .listen((configs) {
                if (!mounted) return;
                setState(() {
                  // The configuration panel writes straight to Supabase and mirrors
                  // into DashboardCache (restored from SharedPreferences) — it does
                  // not populate the local table, so fall back to the cache when the
                  // local query comes back empty.
                  _loanConfig = configs.isEmpty
                      ? DashboardCache.loanConfig
                      : configs.first;
                });
                if (!_initialValuesApplied) {
                  // First emission: pre-fill the defaults once, exactly like the
                  // old one-shot loader did. Later emissions must not reset the
                  // user's input or the discard baselines.
                  _initialValuesApplied = true;
                  _applyInitialValues();
                } else {
                  // Limits changed mid-edit: re-clamp the amount and keep the
                  // selected tenure inside the new option set.
                  _clampLoanAmountToConfiguredRange();
                  if (!_tenureOptions.contains(_selectedTenure)) {
                    _selectRecommendedTenureForAmount();
                  }
                  setState(() {});
                }
              });
    } catch (e) {
      debugPrint('Error watching loan configuration: $e');
    }
  }

  /// Watches the target employee's loans so the multiple-loan state shown
  /// in the form (banner + submit restriction) reflects realtime changes —
  /// e.g. an existing loan being settled or a new one approved while the
  /// drawer is open.
  void _watchExistingLoans() {
    final firmId = Globals.firmDetails?.id;
    final employeeId = _isAdminMode
        ? widget.employee?.id
        : Globals.userDetails?.id;
    if (firmId == null || employeeId == null) return;

    final db = AppDatabase.instance;
    _existingLoansSub =
        (db.select(db.loans)..where(
              (t) =>
                  t.firmId.equals(firmId) &
                  t.employeeId.equals(employeeId) &
                  t.rowDeleted.equals(false),
            ))
            .watch()
            .listen((loans) {
              if (!mounted) return;
              setState(() => _existingLoans = loans);
            });
  }

  /// Admin mode: watches the selected employee's row so the read-only
  /// selector's name and photo stay current while the drawer is open.
  void _watchEmployee() {
    final employeeId = widget.employee?.id;
    if (employeeId == null) return;

    final db = AppDatabase.instance;
    _employeeSub =
        (db.select(db.appUsers)..where((t) => t.id.equals(employeeId)))
            .watchSingleOrNull()
            .listen((employee) {
              if (!mounted) return;
              setState(() => _watchedEmployee = employee);
            });
  }

  /// Pre-fills the amount with the configured minimum and selects the
  /// minimum tenure, then records these as the form's starting values so
  /// the pre-filled defaults are not treated as user changes.
  void _applyInitialValues() {
    if (!mounted) return;
    final config = _activeLoanConfig;

    if (_loanAmountController.text.trim().isEmpty &&
        config?.minLoanAmount != null) {
      _loanAmountController.text = '${config!.minLoanAmount}';
    }
    _selectedTenure ??= _tenureOptions.last;

    _initialAmountText = _loanAmountController.text.trim();
    _initialTenure = _selectedTenure;
    _initialLoanType = _selectedLoanType;
    _initialOtherTypeText = _otherLoanTypeController.text.trim();
    _initialReason = _reasonController.text.trim();
    setState(() {});
  }

  /// Edit mode: pre-fills the form from the pending loan being edited and
  /// records those values as the discard-check baselines, so opening the
  /// form and closing it without edits is not treated as a change. Flags
  /// the initial values as applied so the configuration stream cannot
  /// overwrite them with the configured defaults.
  void _applyExistingLoanValues() {
    final loan = widget.existingLoan!;
    final title = loan.loanTitle?.trim() ?? '';
    if (_loanTypes.contains(title)) {
      _selectedLoanType = title;
    } else if (title.isNotEmpty) {
      // A custom type entered through 'Other' (or a retired preset).
      _selectedLoanType = 'Other';
      _otherLoanTypeController.text = title;
    }

    final amount = loan.loanAmount;
    if (amount != null) _loanAmountController.text = _formatAmount(amount);
    _selectedTenure = loan.tenureMonths;
    _reasonController.text = loan.reason ?? '';

    _initialValuesApplied = true;
    _initialLoanType = _selectedLoanType;
    _initialOtherTypeText = _otherLoanTypeController.text.trim();
    _initialAmountText = _loanAmountController.text.trim();
    _initialTenure = _selectedTenure;
    _initialReason = _reasonController.text.trim();
  }

  /// Realtime loan amount enforcement against the firm's configured limits.
  ///
  /// Above the maximum: clamped immediately on the keystroke that crosses
  /// it (typing more digits can only increase the value). Below the
  /// minimum: clamped after a short pause (typing more digits may fix it)
  /// or immediately when the field loses focus. Each correction replaces
  /// the value with the limit and shows an explanatory toast.
  void _onLoanAmountChanged(String _) {
    _amountToastTimer?.cancel();

    final config = _activeLoanConfig;
    if (config == null) return;

    final amount = double.tryParse(_loanAmountController.text.trim());
    if (amount == null || amount <= 0) return;

    final maxAmount = config.maxLoanAmount;
    final minAmount = config.minLoanAmount;

    if (maxAmount != null && amount > maxAmount) {
      _applyAmountClamp(
        maxAmount.toDouble(),
        'Loan amount changed to the maximum allowed amount: '
        '${_formatAmount(maxAmount.toDouble())}',
      );
      return;
    }

    _selectRecommendedTenureForAmount();
    setState(() {});

    if (minAmount != null && amount < minAmount) {
      _amountToastTimer = Timer(const Duration(milliseconds: 700), () {
        _applyAmountClamp(
          minAmount.toDouble(),
          'Loan amount changed to the minimum allowed amount: '
          '${_formatAmount(minAmount.toDouble())}',
        );
      });
    }
  }

  void _onLoanAmountFocusChanged() {
    if (_loanAmountFocusNode.hasFocus) return;
    _amountToastTimer?.cancel();
    _clampLoanAmountToConfiguredRange();
  }

  /// Clamps the current amount to the configured range (used on focus loss
  /// and before saving, where the value must be final).
  void _clampLoanAmountToConfiguredRange() {
    if (!mounted) return;

    final text = _loanAmountController.text.trim();
    if (text.isEmpty) return;

    final amount = double.tryParse(text);
    final config = _activeLoanConfig;
    if (amount == null || config == null) return;

    final minAmount = config.minLoanAmount;
    final maxAmount = config.maxLoanAmount;

    if (minAmount != null && amount < minAmount) {
      _applyAmountClamp(
        minAmount.toDouble(),
        'Loan amount changed to the minimum allowed amount: '
        '${_formatAmount(minAmount.toDouble())}',
      );
    } else if (maxAmount != null && amount > maxAmount) {
      _applyAmountClamp(
        maxAmount.toDouble(),
        'Loan amount changed to the maximum allowed amount: '
        '${_formatAmount(maxAmount.toDouble())}',
      );
    }
  }

  /// Replaces the field's value with [clampedAmount], moves the cursor to
  /// the end, refreshes the summary and explains the change via a toast.
  void _applyAmountClamp(double clampedAmount, String message) {
    if (!mounted) return;

    final correctedText = _formatAmount(clampedAmount);
    _loanAmountController.value = _loanAmountController.value.copyWith(
      text: correctedText,
      selection: TextSelection.collapsed(offset: correctedText.length),
      composing: TextRange.empty,
    );
    _selectRecommendedTenureForAmount();
    setState(() {});
    ToastService.show(message, type: ToastType.error);
  }

  @override
  void dispose() {
    _existingLoansSub?.cancel();
    _employeeSub?.cancel();
    _loanConfigSub?.cancel();
    _amountToastTimer?.cancel();
    _loanAmountFocusNode.removeListener(_onLoanAmountFocusChanged);
    _otherLoanTypeController.dispose();
    _loanAmountController.dispose();
    _loanAmountFocusNode.dispose();
    _reasonController.dispose();
    super.dispose();
  }

  bool _checkHasChanges() {
    return _selectedLoanType != _initialLoanType ||
        _otherLoanTypeController.text.trim() != _initialOtherTypeText ||
        _loanAmountController.text.trim() != _initialAmountText ||
        _selectedTenure != _initialTenure ||
        _reasonController.text.trim() != _initialReason;
  }

  /// Adds [months] to [date], clamping the day to the target month's length
  /// (e.g. 31 Jan + 1 month → 28/29 Feb).
  DateTime _addMonths(DateTime date, int months) {
    final total = date.month - 1 + months;
    final year = date.year + total ~/ 12;
    final month = total % 12 + 1;
    final lastDayOfTargetMonth = DateTime(year, month + 1, 0).day;
    return DateTime(
      year,
      month,
      date.day > lastDayOfTargetMonth ? lastDayOfTargetMonth : date.day,
    );
  }

  String _formatAmount(double amount) =>
      amount % 1 == 0 ? amount.toInt().toString() : amount.toString();

  Future<void> _handleSave() async {
    if (!Globals.checkInternetWithToast()) return;

    // Clamp any out-of-range amount to the configured limits first, so the
    // saved value is always within the firm's bounds.
    _amountToastTimer?.cancel();
    _clampLoanAmountToConfiguredRange();

    // Trigger form validation.
    final isValid = _formKey.currentState?.validate() ?? false;
    setState(() {});

    if (!isValid) {
      ToastService.show(
        'Please fill all required fields correctly',
        type: ToastType.error,
      );
      return;
    }

    final loanTitle = _isOtherLoanType
        ? _otherLoanTypeController.text.trim()
        : (_selectedLoanType ?? '');
    final loanAmount = double.tryParse(_loanAmountController.text.trim());
    final tenureMonths = _selectedTenure;
    final reason = _reasonController.text.trim();

    if (_selectedLoanType == null) {
      ToastService.show('Please select loan type', type: ToastType.error);
      return;
    }
    if (loanTitle.isEmpty) {
      ToastService.show('Please specify the loan type', type: ToastType.error);
      return;
    }
    if (loanAmount == null || loanAmount <= 0) {
      ToastService.show(
        'Please enter a valid loan amount',
        type: ToastType.error,
      );
      return;
    }
    if (tenureMonths == null || tenureMonths <= 0) {
      ToastService.show(
        'Please enter a valid tenure in months',
        type: ToastType.error,
      );
      return;
    }
    // The employee states their purpose; for admin-added loans the reason
    // is optional.
    if (!_isAdminMode && reason.isEmpty) {
      ToastService.show(
        'Please enter the reason for the loan',
        type: ToastType.error,
      );
      return;
    }
    setState(() => _isSaving = true);

    try {
      final firmId = Globals.firmDetails?.id;
      if (firmId == null) {
        throw Exception('Firm ID not found');
      }
      // Admin mode: the loan belongs to the employee selected in the panel.
      // Otherwise it is the logged-in user's own application.
      final employeeId = _isAdminMode
          ? widget.employee!.id
          : Globals.userDetails?.id;
      if (employeeId == null) {
        throw Exception('Employee ID not found');
      }

      // Verify salary is configured for the employee.
      final db = AppDatabase.instance;
      final salaryRows =
          await (db.select(db.perEmpSalary)..where(
                (t) =>
                    t.firmId.equals(firmId) &
                    t.employeeId.equals(employeeId) &
                    t.rowDeleted.equals(false),
              ))
              .get();
      final hasSalary =
          salaryRows.isNotEmpty && isEmployeeSalaryConfigured(salaryRows.first);
      if (!hasSalary) {
        ToastService.show(
          "Salary is not set, that's why loan cannot be added. First configure salary from the payroll.",
          type: ToastType.error,
        );
        return;
      }

      // Firm loan configuration (local row when loaded, else the dashboard
      // cache mirrored from Supabase / SharedPreferences) — final guard for
      // the amount / tenure limits.
      final config = _activeLoanConfig;

      if (config != null) {
        // Loan amount limits.
        final minAmount = config.minLoanAmount;
        final maxAmount = config.maxLoanAmount;
        if (minAmount != null && loanAmount < minAmount) {
          ToastService.show(
            'Loan amount must be at least ${_formatAmount(minAmount.toDouble())}',
            type: ToastType.error,
          );
          return;
        }
        if (maxAmount != null && loanAmount > maxAmount) {
          ToastService.show(
            'Loan amount cannot exceed ${_formatAmount(maxAmount.toDouble())}',
            type: ToastType.error,
          );
          return;
        }

        // Tenure limits.
        final minTenure = config.minTenureMonths;
        final maxTenure = config.maxTenureMonths;
        if (minTenure != null && tenureMonths < minTenure) {
          ToastService.show(
            'Tenure must be at least $minTenure months',
            type: ToastType.error,
          );
          return;
        }
        if (maxTenure != null && tenureMonths > maxTenure) {
          ToastService.show(
            'Tenure cannot exceed $maxTenure months',
            type: ToastType.error,
          );
          return;
        }
      }

      // Multiple-loan restriction: when the firm does not allow multiple
      // loans, block the application if the employee already has a loan that
      // is not 'Rejected' or 'Settled'. Admin-added loans bypass this — the
      // administrator explicitly decides to lend again. Uses the realtime
      // watched rows so the guard reflects the latest local state.
      if (!_isAdminMode &&
          config != null &&
          config.multipleLoansAllowed == false &&
          _hasBlockingLoan) {
        ToastService.show(
          'You already have an active loan. Multiple loans are not allowed.',
          type: ToastType.error,
        );
        return;
      }

      // EMI schedule — month granularity only: the first instalment is
      // deducted in the current application month and the last one
      // [tenureMonths] months later (start + tenure − 1).
      final emiStartMonth = _emiStartMonth;
      final emiEndMonth = _addMonths(emiStartMonth, tenureMonths - 1);

      // Monthly instalment stored on the row: the principal spread evenly
      // across the tenure. Every reader (loan card, loan details panel,
      // payroll deduction) falls back to this same division, so writing it
      // here keeps the stored value and the displayed value identical.
      final emiAmount = loanAmount / tenureMonths;

      final ops = <SyncOp>[
        if (_isEditMode)
          // Editing a still-pending request: update the row in place. The
          // status, approval fields and statement are left untouched and no
          // notifications are queued — the request's workflow state does
          // not change.
          SyncOp(
            tableName: 'loan',
            type: SyncType.update,
            description: 'Updated loan request: $loanTitle',
            data: {
              'id': widget.existingLoan!.id,
              'loan_title': loanTitle,
              'loan_amount': loanAmount,
              // A pending request has no repayment history, so the
              // outstanding amount tracks the edited principal.
              'balance_amount': loanAmount,
              'emi_amount': emiAmount,
              'tenure_months': tenureMonths,
              'reason': reason.isEmpty ? null : reason,
              'emi_start_month_year': formatMonthYear(emiStartMonth),
              'emi_end_month_year': formatMonthYear(emiEndMonth),
            },
          )
        else
          SyncOp(
            tableName: 'loan',
            type: SyncType.insert,
            action: _isAdminMode ? 'create' : 'apply',
            description: _isAdminMode
                ? 'Created loan for ${_targetEmployee?.name ?? 'Employee'}: $loanTitle'
                : 'Applied for loan: $loanTitle',
            data: {
              'id': const Uuid().v4(),
              'firm_id': firmId,
              'employee_id': employeeId,
              'loan_title': loanTitle,
              'loan_amount': loanAmount,
              // Outstanding amount equals the sanctioned principal until
              // repayment starts.
              'balance_amount': loanAmount,
              'emi_amount': emiAmount,
              'tenure_months': tenureMonths,
              // Admin-added loans arrive pre-approved by the administrator.
              'status': _isAdminMode ? 'Approved' : 'Pending',
              if (_isAdminMode)
                'approved_or_denied_by_id': Globals.userDetails?.id,
              if (_isAdminMode)
                'approved_or_denied_date': DateTime.now()
                    .toUtc()
                    .toIso8601String(),
              'reason': reason.isEmpty ? null : reason,
              'emi_start_month_year': formatMonthYear(emiStartMonth),
              'emi_end_month_year': formatMonthYear(emiEndMonth),
              'statement': '[]',
            },
          ),
      ];

      if (!_isEditMode && _isAdminMode) {
        // Notify the selected employee that the admin sanctioned/added a loan for them.
        final employeeAuthId = widget.employee!.userId;
        if (employeeAuthId != null && employeeAuthId.isNotEmpty) {
          final adminName = Globals.userDetails?.name ?? 'Admin';
          ops.add(
            SyncOp(
              tableName: 'notifications',
              type: SyncType.insert,
              description: 'Loan sanctioned notification',
              data: {
                'id': const Uuid().v4(),
                'title': 'Loan Sanctioned',
                'text':
                    'A $loanTitle loan of ${_formatAmount(loanAmount)} has been sanctioned to you by $adminName.',
                'route_page': 'my_hr_loan',
                'send_to': [employeeAuthId],
              },
            ),
          );
        }
      } else if (!_isEditMode) {
        // Notify all approvers who have "manages approval" toggled on for People > Loan,
        // excluding the applicant themselves if they are an approver.
        final applicantName = Globals.userDetails?.name ?? 'An employee';
        final recipientIds = await getApprovalRecipients('loan');
        if (!mounted) return;
        if (recipientIds.isNotEmpty) {
          ops.add(
            SyncOp(
              tableName: 'notifications',
              type: SyncType.insert,
              description: 'Loan application notification',
              data: {
                'id': const Uuid().v4(),
                'title': 'New Loan Application',
                'text':
                    '$applicantName has applied for a $loanTitle loan of '
                    '${_formatAmount(loanAmount)} for $tenureMonths month(s).',
                'send_to': recipientIds,
                'route_page': 'people_loan',
              },
            ),
          );
        }
      }

      if (!mounted) return;
      await LocalToCloud.syncData(
        context: context,
        ops: ops,
        onPop: () {
          ToastService.show(
            _isEditMode
                ? 'Loan request updated successfully'
                : _isAdminMode
                ? 'Loan added successfully'
                : 'Loan application submitted successfully',
            type: ToastType.success,
          );
          widget.onCreated?.call();
          // Close the drawer if still open.
          if (mounted && Navigator.canPop(context)) {
            Navigator.pop(context);
          }
        },
      );
    } catch (e) {
      if (!mounted) return;
      ToastService.show(
        _isEditMode
            ? 'Failed to update loan request: $e'
            : 'Failed to submit loan application: $e',
        type: ToastType.error,
      );
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  /// Amber/blue info banner shown when the target employee already has a
  /// live loan: warning (blocking) in self-service mode when the firm
  /// forbids multiple loans, informational in admin mode.
  Widget _buildExistingLoanBanner(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final blocked =
        !_isAdminMode && _activeLoanConfig?.multipleLoansAllowed == false;
    final bannerColor = blocked ? Colors.orange : Colors.blue;
    final message = blocked
        ? 'You already have an active loan. Multiple loans are not allowed.'
        : 'This employee already has an active loan. You can still add another one.';

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bannerColor.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: bannerColor.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            blocked ? Icons.warning_amber_rounded : Icons.info_outline_rounded,
            size: 16,
            color: bannerColor,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: textTheme.bodySmall?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.75),
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final asSheet = widget.asBottomSheet;
    // Wide-window drawer chrome; compact layouts and sheets are
    // full-width with rounded top corners.
    final asDrawer = _isDesktopOrWeb && !asSheet;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;

        if (!_checkHasChanges()) {
          Navigator.pop(context);
          return;
        }

        ConfirmationDialog.show(
          context: context,
          title: 'Discard Changes?',
          message: _discardMessage,
          confirmText: 'Discard',
          isDestructive: true,
          icon: Icons.delete_outline_rounded,
          onConfirm: () => Navigator.pop(context),
        );
      },
      child: SafeArea(
        child: Container(
          width: asDrawer ? 500 : double.infinity,
          constraints: BoxConstraints(
            maxWidth: asDrawer ? 500 : double.infinity,
          ),
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: asDrawer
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
              // Drag handle when presented as a phone bottom sheet.
              if (widget.asBottomSheet)
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(top: 10, bottom: 2),
                    decoration: BoxDecoration(
                      color: colorScheme.onSurfaceVariant.withValues(
                        alpha: 0.4,
                      ),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              // Header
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
                            Icons.credit_card_rounded,
                            color: colorScheme.primary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          _formTitle,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    IconButton(
                      onPressed: () {
                        if (!_checkHasChanges()) {
                          Navigator.pop(context);
                          return;
                        }

                        ConfirmationDialog.show(
                          context: context,
                          title: 'Discard Changes?',
                          message: _discardMessage,
                          confirmText: 'Discard',
                          isDestructive: true,
                          icon: Icons.delete_outline_rounded,
                          onConfirm: () => Navigator.pop(context),
                        );
                      },
                      icon: const Icon(Icons.close_rounded),
                      style: IconButton.styleFrom(
                        hoverColor: colorScheme.error.withValues(alpha: 0.1),
                      ),
                    ),
                  ],
                ),
              ),

              // Scrollable body
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Loan Details Card
                        SectionCard(
                          title: 'Loan Details',
                          icon: Icons.payments_rounded,
                          children: [
                            // Live warning: the firm forbids multiple loans
                            // and this employee already has one — submit is
                            // disabled until their loan settles.
                            if (!_isAdminMode &&
                                _hasBlockingLoan &&
                                _activeLoanConfig?.multipleLoansAllowed ==
                                    false) ...[
                              _buildExistingLoanBanner(context),
                              const SizedBox(height: 16),
                            ],
                            if (_isAdminMode) ...[
                              // Read-only employee selector — the loan is
                              // being added for the employee selected in the
                              // People → Loan panel.
                              CustomDropdown<String>(
                                value: _targetEmployee!.id,
                                title: 'Employee',
                                hintText: 'Select employee',
                                isRequired: true,
                                readOnly: true,
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                                items: [
                                  DropdownMenuItem<String>(
                                    value: _targetEmployee!.id,
                                    child: Row(
                                      children: [
                                        AdaptiveProfileAvatar(
                                          imageUrl: _targetEmployee!.userImage,
                                          name: _targetEmployee!.name ?? '?',
                                          radius: 12,
                                          borderWidth: 1,
                                        ),
                                        const SizedBox(width: 8),
                                        Flexible(
                                          child: Text(
                                            _targetEmployee!.name ?? 'Unknown',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                                onChanged: (_) {},
                              ),
                              // Live info: the employee already has a loan
                              // (informational — the admin may still lend).
                              if (_isAdminMode && _hasBlockingLoan) ...[
                                const SizedBox(height: 12),
                                _buildExistingLoanBanner(context),
                              ],
                              const SizedBox(height: 16),
                            ],
                            CustomDropdown<String>(
                              value: _selectedLoanType,
                              title: 'Loan Type',
                              hintText: 'Select loan type',
                              isRequired: true,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                              items: _loanTypes
                                  .map(
                                    (type) => DropdownMenuItem<String>(
                                      value: type,
                                      child: Text(type),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (val) {
                                setState(() => _selectedLoanType = val);
                              },
                            ),
                            if (_isOtherLoanType) ...[
                              const SizedBox(height: 16),
                              CustomTextField(
                                controller: _otherLoanTypeController,
                                title: 'Specify Loan Type',
                                hintText: 'Enter loan type',
                                isRequired: true,
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                              ),
                            ],
                            const SizedBox(height: 16),
                            CustomTextField(
                              controller: _reasonController,
                              title: 'Reason for Loan',
                              hintText:
                                  'Briefly describe why you need this loan',
                              isRequired: true,
                              minLines: 3,
                              maxLines: 5,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                            ),
                            const SizedBox(height: 16),
                            CustomTextField(
                              controller: _loanAmountController,
                              focusNode: _loanAmountFocusNode,
                              title: 'Loan Amount',
                              hintText: 'Enter loan amount',
                              isRequired: true,
                              isOnlyNumber: true,
                              onChanged: _onLoanAmountChanged,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                            ),
                            const SizedBox(height: 16),
                            CustomDropdown<int>(
                              value: _selectedTenure,
                              title: 'Tenure (Months)',
                              hintText: 'Select tenure',
                              isRequired: true,
                              menuMaxHeight: 400,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                              items: _tenureOptions
                                  .map(
                                    (months) => DropdownMenuItem<int>(
                                      value: months,
                                      child: Text(
                                        '$months month${months > 1 ? 's' : ''}',
                                      ),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (val) {
                                setState(() => _selectedTenure = val);
                              },
                            ),
                            const SizedBox(height: 8),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(
                                  Icons.auto_awesome_rounded,
                                  size: 15,
                                  color: colorScheme.tertiary,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    _tenureGuidance,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colorScheme.onSurfaceVariant,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                        // Repayment Summary — a live preview of the EMI
                        // plan, computed from the amount and tenure above.
                        // Rendered only once both values are available —
                        // no empty placeholder card is shown.
                        if (_calculatedEmi != null && _emiEndMonth != null) ...[
                          const SizedBox(height: 24),
                          _RepaymentSummary(
                            emi: _calculatedEmi!,
                            startMonth: _emiStartMonth,
                            endMonth: _emiEndMonth!,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),

              // Footer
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
                    onPressed: (_isSaving || _saveBlockedByRestriction)
                        ? null
                        : _handleSave,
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
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              color: Colors.white,
                              strokeWidth: 2,
                            ),
                          )
                        : Text(
                            _isEditMode ? 'Save Changes' : 'Submit Application',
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
}

/// Live EMI preview shown inside the Repayment Summary card: the monthly
/// instalment (hero), the EMI window (first and last deduction month) and the
/// amount that will be deducted from the employee's monthly salary. Rendered
/// only when both values are available — nothing is shown while they are
/// incomplete.
class _RepaymentSummary extends StatelessWidget {
  final double emi;

  /// Month the first EMI is deducted (the current application month).
  final DateTime startMonth;

  /// Month the last EMI is deducted (start + tenure − 1).
  final DateTime endMonth;

  const _RepaymentSummary({
    required this.emi,
    required this.startMonth,
    required this.endMonth,
  });

  static final NumberFormat _currency = NumberFormat.currency(
    locale: 'en_IN',
    symbol: '₹',
    decimalDigits: 0,
  );

  static final DateFormat _monthFormat = DateFormat('MMM yyyy');

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final startLabel = _monthFormat.format(startMonth);
    final endLabel = _monthFormat.format(endMonth);
    final sameMonth = startLabel == endLabel;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.primary.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Hero — monthly EMI amount.
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: cs.primary,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.currency_rupee_rounded,
                  color: cs.onPrimary,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Monthly EMI',
                      style: textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface.withValues(alpha: 0.6),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _currency.format(emi),
                      style: textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: cs.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Will be deducted automatically from your monthly salary',
            style: textTheme.bodySmall?.copyWith(
              color: cs.onSurface.withValues(alpha: 0.55),
            ),
          ),
          const SizedBox(height: 12),
          Divider(height: 1, color: cs.outline.withValues(alpha: 0.5)),
          const SizedBox(height: 12),
          // EMI window — the first and last deduction month (month + year
          // only; an instalment has no fixed day).
          Row(
            children: [
              Expanded(
                child: _RepaymentTile(
                  icon: Icons.event_repeat_rounded,
                  label: 'EMI Start',
                  value: startLabel,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _RepaymentTile(
                  icon: Icons.event_available_rounded,
                  label: 'EMI End',
                  value: endLabel,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // Salary deduction — full width so a long amount never truncates.
          _RepaymentTile(
            icon: Icons.account_balance_rounded,
            label: sameMonth
                ? 'Salary Deduction (single instalment)'
                : 'Salary Deduction',
            value: '${_currency.format(emi)} / month',
            wide: true,
          ),
        ],
      ),
    );
  }
}

/// A single labelled stat tile inside [_RepaymentSummary].
class _RepaymentTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  /// When true the label may wrap onto two lines — used for the full-width
  /// salary-deduction tile.
  final bool wide;

  const _RepaymentTile({
    required this.icon,
    required this.label,
    required this.value,
    this.wide = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: cs.surface.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: cs.outline.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: cs.tertiary),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: wide ? 2 : 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelSmall?.copyWith(
                    color: cs.onSurface.withValues(alpha: 0.55),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
