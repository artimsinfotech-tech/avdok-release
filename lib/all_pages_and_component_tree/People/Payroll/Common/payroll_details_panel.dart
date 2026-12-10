import 'package:avdok/Global/functions/financial_year.dart';
import 'dart:async';
import 'dart:convert';
import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../Global/Components/adaptive_profile_avatar.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/Components/stat_card.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/widgets/pdf_viewer.dart';
import '../../../../services/globals.dart';
import 'add_or_edit_addition.dart';
import 'add_or_edit_deduction.dart';
import 'add_or_edit_pf.dart';
import 'add_or_edit_salary_and_payout.dart';
import 'pf_history_view.dart';
import 'payslip_generation_dialog.dart';
import 'payslip_pdf_generator.dart';
import 'recurring_payroll_item.dart';
import 'salary_history_view.dart';
import 'send_payslip_via_email_comp.dart';
import 'termination_payroll.dart';

class PayrollDetailsPanel extends StatefulWidget {
  final AppUser selectedEmp;
  final bool asBottomSheet;

  /// The employee's last working day. Falls back to the employee's stored
  /// `last_working_date`, then to `terminated_at`, once they are marked
  /// terminated. The month containing this date is the "terminated midway"
  /// payroll month and the last month a payslip can exist for; days after it
  /// in that month are not paid.
  final DateTime? lastWorkingDate;

  /// Generates and settles every pending payslip up to the last working
  /// day's month as soon as the panel's data has loaded, then reports back through
  /// [onAutoSettleDone]. Used by the terminate flow, which mounts the panel
  /// offstage.
  final bool autoSettle;
  final ValueChanged<bool>? onAutoSettleDone;

  const PayrollDetailsPanel({
    super.key,
    required this.selectedEmp,
    this.asBottomSheet = false,
    this.lastWorkingDate,
    this.autoSettle = false,
    this.onAutoSettleDone,
  });

  @override
  State<PayrollDetailsPanel> createState() => _PayrollDetailsPanelState();
}

class _PayrollDetailsPanelState extends State<PayrollDetailsPanel> {
  final NumberFormat _currency = NumberFormat('#,##0.00');

  /// Employee salary structure (earnings breakdown). Blank until the user
  /// adds it via the Add Salary & Payout panel.
  List<SalaryStructureComponent> _salaryComponents = [];

  /// Whether previous salary revisions exist in salary_breakup_history
  bool _hasSalaryHistory = false;

  /// When the employee's `per_emp_salary` row was created — the month the
  /// salary structure first existed. Ungenerated payslip tiles are shown
  /// from this month through the running month (a salary created in July
  /// shows July, August and September while September runs).
  DateTime? _salaryCreatedAt;

  /// Employee payout configuration captured alongside the salary structure.
  PayoutDetails _payoutDetails = const PayoutDetails(type: 'Bank');

  StreamSubscription? _salarySub;
  StreamSubscription? _bankSub;
  StreamSubscription? _pfSub;
  StreamSubscription? _payrollConfigSub;
  StreamSubscription? _loansSub;
  StreamSubscription? _payslipsSub;
  RealtimeChannel? _payslipsRealtimeChannel;
  StreamSubscription? _additionsSub;
  StreamSubscription? _deductionsSub;
  StreamSubscription? _attendanceSub;
  StreamSubscription? _leavesSub;
  StreamSubscription? _leavePackagesSub;
  StreamSubscription? _holidaysSub;
  StreamSubscription? _attendanceConfigSub;
  StreamSubscription<Permission>? _payrollPermissionSub;

  /// Effective `payroll` tab permission for the signed-in user. Admins always
  /// resolve to all-true via [watchUserPermission]; non-admins resolve from
  /// their designation / employee permission row.
  Permission? _payrollPermission;

  AttendanceConfiguration? _attendanceConfig;

  /// Live absence review for each visible payroll month. This is calculated
  /// from attendance, working days, holidays, and leave applications.
  final Map<String, PayslipAbsenceSummary> _absenceByMonth = {};

  /// Employee loans from Drift `loans` table. Used to compute actual loan
  /// recoveries for the payslip and other deduction tabs.
  List<Loan> _employeeLoans = [];

  /// This employee's leave applications (Drift `leaves` table). Approved
  /// leaves whose leave package has deduct_money enabled feed the Paid
  /// Leave deduction on the payslip.
  List<Leave> _employeeLeaves = [];

  /// Firm leave packages (Drift `leave_package` table) by id — resolves a
  /// leave's deduct_money / amount_deduction_type / custom per-day amount.
  Map<String, LeavePackage> _leavePackagesById = {};

  /// Employee PF configuration from per_employee_pf_config.
  /// Null until the user configures PF via the Set PF panel.
  PerEmployeePfConfig? _pfConfig;

  /// Firm-wide PF switch from payroll_configuration.pf_enabled. When false
  /// the Provident Fund tab is hidden entirely.
  bool _pfEnabled = false;

  /// Firm-wide payroll configuration row. Its payslip generation day
  /// drives the "Generation Expected" date on the Payslips tab.
  PayrollConfiguration? _payrollConfig;

  // ── Payslips tab state ──

  /// Persisted payslips for this employee from the `payslip_list` table,
  /// newest month first. The Payslips tab renders its month list from
  /// these rows plus the ungenerated months between the salary structure's
  /// creation and the running month.
  List<PayslipList> _payslipRows = [];

  /// Whether a payslip write (generate / email / pdf) is in flight.
  bool _isSavingPayslip = false;

  /// Which action is running: 'generate', 'email' or 'pdf'.
  String? _savingAction;

  /// Start year of the selected financial year (Indian FY runs April →
  /// March, so FY 2026-27 is stored as 2026). Preselected to the current
  /// FY; set in initState.
  late int _selectedFyStartYear;

  /// Key ('yyyy-MM') of the month tile that is expanded. Only one tile is
  /// expanded at a time; null collapses all of them.
  String? _expandedMonthKey;

  /// Key of the recurring addition tile that is currently expanded.
  String? _expandedAdditionId;

  /// Key of the recurring deduction tile that is currently expanded.
  String? _expandedDeductionId;

  /// Recurring additions loaded from Drift/Supabase for the Other Addition tab.
  List<RecurringPayrollItem> _recurringAdditions = [];

  /// Recurring deductions loaded from Drift/Supabase for the Other Deductions tab.
  List<RecurringPayrollItem> _recurringDeductions = [];

  bool get _isBankPayout => _payoutDetails.isBank;

  bool get _hasSalaryStructure => _salaryComponents.isNotEmpty;

  bool get _hasBankDetails =>
      _payoutDetails.bankName?.trim().isNotEmpty == true ||
      _payoutDetails.accountNumber?.trim().isNotEmpty == true;

  /// Admins see every payroll Add/Edit action unconditionally.
  bool get _isPayrollAdmin {
    final user = Globals.userDetails;
    if (user == null) return false;
    return user.admin == true ||
        user.adminAdvocate == true ||
        user.designationId == null;
  }

  /// Non-admins may add AND edit payroll data only with `canUpdate` on the
  /// `payroll` tab (tab_bar_values.dart `payroll`); admins always can.
  bool get _canUpdatePayroll =>
      _isPayrollAdmin || (_payrollPermission?.hasCanUpdate ?? false);

  String _formatAccountNumber(String acc) {
    final trimmed = acc.trim();
    if (trimmed.length <= 4) return trimmed;
    final last4 = trimmed.substring(trimmed.length - 4);
    return '•••• •••• $last4';
  }

  static const List<(String, IconData)> _baseTabs = [
    ('Payslips', Icons.receipt_long_outlined),
    ('Salary and Payout', Icons.account_balance_outlined),
    ('Provident fund', Icons.savings_outlined),
    ('Other Addition', Icons.add_circle_outline_rounded),
    ('Other deductions', Icons.remove_circle_outline_rounded),
  ];

  /// Tabs actually rendered. The Provident Fund tab only appears while the
  /// firm's payroll_configuration.pf_enabled is true.
  List<(String, IconData)> get _visibleTabs => [
    _baseTabs[0],
    _baseTabs[1],
    if (_pfEnabled) _baseTabs[2],
    _baseTabs[3],
    _baseTabs[4],
  ];

  /// Index of the Payslips tab — always first in [_visibleTabs]. The
  /// financial year picker in the tab bar row is shown only while this tab
  /// is selected.
  static const int _payslipsTabIndex = 0;

  @override
  void initState() {
    super.initState();
    _selectedFyStartYear = _defaultFyStartYear;
    _expandedMonthKey = _defaultExpandedMonthKey();
    // Seed from the dashboard cache so the PF tab visibility is correct
    // immediately, then keep it realtime (see _onDashboardConfigChanged).
    final cachedConfig = DashboardCache.payrollConfig;
    if (cachedConfig != null) {
      _payrollConfig = cachedConfig;
      _pfEnabled = cachedConfig.pfEnabled;
    }
    _attendanceConfig = DashboardCache.attendanceConfig;
    DashboardCache.payrollConfigNotifier.addListener(_onDashboardConfigChanged);
    DashboardCache.attendanceConfigNotifier.addListener(
      _onAttendanceConfigChanged,
    );
    _payrollPermissionSub?.cancel();
    _payrollPermissionSub = watchUserPermission('payroll').listen((perm) {
      if (!mounted) return;
      setState(() => _payrollPermission = perm);
    });
    _initSubscriptions();
    if (widget.autoSettle) unawaited(_autoSettleOnTermination());
  }

  @override
  void didUpdateWidget(covariant PayrollDetailsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedEmp.id != widget.selectedEmp.id) {
      // New employee: reset to the current FY and collapse the accordion.
      _selectedFyStartYear = _defaultFyStartYear;
      _expandedMonthKey = _defaultExpandedMonthKey();
      _expandedAdditionId = null;
      _expandedDeductionId = null;
      _initSubscriptions();
    }
  }

  @override
  void dispose() {
    _salarySub?.cancel();
    _bankSub?.cancel();
    _pfSub?.cancel();
    _payrollConfigSub?.cancel();
    _loansSub?.cancel();
    _payslipsSub?.cancel();
    _payslipsRealtimeChannel?.unsubscribe();
    _additionsSub?.cancel();
    _deductionsSub?.cancel();
    _attendanceSub?.cancel();
    _leavesSub?.cancel();
    _leavePackagesSub?.cancel();
    _holidaysSub?.cancel();
    _attendanceConfigSub?.cancel();
    _payrollPermissionSub?.cancel();
    DashboardCache.payrollConfigNotifier.removeListener(
      _onDashboardConfigChanged,
    );
    DashboardCache.attendanceConfigNotifier.removeListener(
      _onAttendanceConfigChanged,
    );
    super.dispose();
  }

  /// Realtime sync with DashboardCache: the Payroll Configuration panel
  /// saves optimistically into the cache before the cloud roundtrip, and
  /// cross-device realtime sync publishes here too — so the Provident Fund
  /// tab appears or disappears the moment payroll_configuration.pf_enabled
  /// changes. The Drift watch stays the source of truth.
  void _onDashboardConfigChanged() {
    if (!mounted) return;
    final config = DashboardCache.payrollConfig;
    if (config == null || identical(config, _payrollConfig)) return;
    setState(() => _payrollConfig = config);
    _setPfEnabled(config.pfEnabled);
  }

  void _onAttendanceConfigChanged() {
    if (!mounted) return;
    setState(() => _attendanceConfig = DashboardCache.attendanceConfig);
    _refreshAbsenceSummaries();
  }

  void _initSubscriptions() {
    _salarySub?.cancel();
    _bankSub?.cancel();
    _pfSub?.cancel();
    _payrollConfigSub?.cancel();
    _loansSub?.cancel();
    _payslipsSub?.cancel();
    _payslipsRealtimeChannel?.unsubscribe();
    _payslipsRealtimeChannel = null;
    _additionsSub?.cancel();
    _deductionsSub?.cancel();
    _attendanceSub?.cancel();
    _leavesSub?.cancel();
    _leavePackagesSub?.cancel();
    _holidaysSub?.cancel();
    _attendanceConfigSub?.cancel();
    // Drop rows from a previously selected employee until the new watch
    // delivers.
    _salaryComponents = [];
    _hasSalaryHistory = false;
    _salaryCreatedAt = null;
    _payoutDetails = const PayoutDetails(type: 'Bank');
    _pfConfig = null;
    _employeeLoans = [];
    _employeeLeaves = [];
    _leavePackagesById = {};
    _payslipRows = [];
    _recurringAdditions = [];
    _recurringDeductions = [];
    _absenceByMonth.clear();
    _readyStreams.clear();

    final firmId = Globals.firmDetails?.id ?? Globals.userDetails?.firmId;
    if (firmId == null) return;
    final empId = widget.selectedEmp.id;
    final db = AppDatabase.instance;

    if (Globals.internet.value) {
      _fetchPayslipsFromCloud(firmId, empId);
      _subscribePayslipsRealtime(firmId, empId);
      _fetchAdditionsFromCloud(firmId, empId);
      _fetchDeductionsFromCloud(firmId, empId);
    }

    // 1. Watch per_emp_salary for components and payout_type
    _salarySub =
        (db.select(db.perEmpSalary)..where(
              (t) =>
                  t.firmId.equals(firmId) &
                  t.employeeId.equals(empId) &
                  t.rowDeleted.equals(false),
            ))
            .watchSingleOrNull()
            .listen((salaryRow) {
              if (!mounted) return;
              List<SalaryStructureComponent> components = [];
              bool hasHistory = false;
              String payoutType = _payoutDetails.type;
              if (salaryRow != null) {
                if (salaryRow.payoutType != null &&
                    salaryRow.payoutType!.isNotEmpty) {
                  payoutType = salaryRow.payoutType!;
                }
                final breakupJson = salaryRow.activeSalaryBreakup;
                if (breakupJson != null && breakupJson.isNotEmpty) {
                  try {
                    final decoded = jsonDecode(breakupJson);
                    if (decoded is List) {
                      components = [
                        for (final item in decoded)
                          if (item is Map<String, dynamic>)
                            SalaryStructureComponent.fromJson(item)
                          else if (item is Map)
                            SalaryStructureComponent.fromJson(
                              Map<String, dynamic>.from(item),
                            ),
                      ];
                    }
                  } catch (e) {
                    debugPrint('Error decoding active salary breakup: $e');
                  }
                }

                final historyJson = salaryRow.salaryBreakupHistory;
                if (historyJson != null &&
                    historyJson.trim().isNotEmpty &&
                    historyJson.trim() != '[]') {
                  try {
                    final decoded = jsonDecode(historyJson);
                    if (decoded is List && decoded.isNotEmpty) {
                      hasHistory = true;
                    }
                  } catch (e) {
                    debugPrint('Error decoding salary history: $e');
                  }
                }
              }
              setState(() {
                _salaryComponents = components;
                _hasSalaryHistory = hasHistory;
                _salaryCreatedAt = salaryRow?.createdAt;
                _payoutDetails = PayoutDetails(
                  type: payoutType,
                  bankName: _payoutDetails.bankName,
                  accountNumber: _payoutDetails.accountNumber,
                  ifscCode: _payoutDetails.ifscCode,
                );
              });
              _markReady('salary');
              _refreshAbsenceSummaries();
            });

    // 2. Watch emp_bank_details for bank name, account number, ifsc
    _bankSub =
        (db.select(db.empBankDetails)..where(
              (t) =>
                  t.firmId.equals(firmId) &
                  t.employeeId.equals(empId) &
                  t.rowDeleted.equals(false),
            ))
            .watchSingleOrNull()
            .listen((bankRow) {
              if (!mounted) return;
              setState(() {
                _payoutDetails = PayoutDetails(
                  type: _payoutDetails.type,
                  bankName: bankRow?.bankName,
                  accountNumber: bankRow?.accountNumber,
                  ifscCode: bankRow?.ifscCode,
                );
              });
            });

    // 3. Watch per_employee_pf_config for PF details
    _pfSub =
        (db.select(db.perEmployeePfConfigs)..where(
              (t) =>
                  t.firmId.equals(firmId) &
                  t.employeeId.equals(empId) &
                  t.rowDeleted.equals(false),
            ))
            .watchSingleOrNull()
            .listen((pfRow) {
              if (!mounted) return;
              setState(() => _pfConfig = pfRow);
              _markReady('pf');
            });

    // 4. Watch payroll_configuration — its pf_enabled flag gates the
    // Provident Fund tab entirely.
    _payrollConfigSub =
        (db.select(db.payrollConfigurations)..where(
              (t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false),
            ))
            .watchSingleOrNull()
            .listen((configRow) {
              if (!mounted) return;
              setState(() => _payrollConfig = configRow);
              _setPfEnabled(configRow?.pfEnabled ?? false);
              _markReady('payrollConfig');
            });

    // 5. Watch loans for this employee to compute actual loan EMI deductions
    _loansSub =
        (db.select(db.loans)..where(
              (t) =>
                  t.firmId.equals(firmId) &
                  t.employeeId.equals(empId) &
                  t.rowDeleted.equals(false),
            ))
            .watch()
            .listen((loans) {
              if (!mounted) return;
              setState(() => _employeeLoans = loans);
              _markReady('loans');
            });

    // 6. Watch payslip_list — the Payslips tab renders its month list from
    // these persisted payslip records only.
    _payslipsSub =
        (db.select(db.payslipLists)..where(
              (t) =>
                  t.firmId.equals(firmId) &
                  t.employeeId.equals(empId) &
                  t.rowDeleted.equals(false),
            ))
            .watch()
            .listen((rows) {
              if (!mounted) return;
              rows.sort((a, b) {
                final am = _monthFromKey(a.monthYear);
                final bm = _monthFromKey(b.monthYear);
                if (am == null || bm == null) return 0;
                return bm.compareTo(am);
              });
              setState(() => _payslipRows = rows);
              _markReady('payslips');
              _refreshAbsenceSummaries();
            });

    // 7. Watch emp_payroll_addition for this employee
    _additionsSub =
        (db.select(db.empPayrollAdditions)
              ..where(
                (t) =>
                    t.firmId.equals(firmId) &
                    t.employeeId.equals(empId) &
                    t.rowDeleted.equals(false),
              )
              ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
            .watch()
            .listen((rows) {
              if (!mounted) return;
              setState(() {
                _recurringAdditions = [
                  for (final r in rows)
                    RecurringPayrollItem(
                      id: r.id,
                      name: r.name,
                      amount: r.amount,
                      startMonth:
                          parseMonthYear(r.startMonth) ?? DateTime.now(),
                      endMonth: parseMonthYear(r.endMonth),
                      frequency: r.frequency,
                      status: r.status,
                      category: r.category ?? 'Allowance',
                      description: r.description ?? '',
                    ),
                ];
              });
              _markReady('additions');
            });

    // Attendance, leave, holiday, and attendance-configuration changes alter
    // unexplained absences and therefore the live payslip deduction preview.
    _attendanceSub =
        (db.select(db.attendance)..where(
              (t) => t.firmId.equals(firmId) & t.employeeId.equals(empId),
            ))
            .watch()
            .listen((_) => _refreshAbsenceSummaries());
    _leavesSub =
        (db.select(db.leaves)..where(
              (t) =>
                  t.firmId.equals(firmId) &
                  t.appliedById.equals(empId) &
                  t.rowDeleted.equals(false),
            ))
            .watch()
            .listen((rows) {
              if (!mounted) return;
              setState(() => _employeeLeaves = rows);
              _markReady('leaves');
              _refreshAbsenceSummaries();
            });
    // Leave packages resolve a leave's deduct-money settings for the Paid
    // Leave deduction on the payslip.
    _leavePackagesSub =
        (db.select(db.leavePackages)..where(
              (t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false),
            ))
            .watch()
            .listen((packages) {
              if (!mounted) return;
              setState(() {
                _leavePackagesById = {for (final p in packages) p.id: p};
              });
              _markReady('leavePackages');
            });
    _holidaysSub =
        (db.select(db.holidayLists)..where((t) => t.firmId.equals(firmId)))
            .watch()
            .listen((_) => _refreshAbsenceSummaries());
    _attendanceConfigSub =
        (db.select(db.attendanceConfigurations)..where(
              (t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false),
            ))
            .watchSingleOrNull()
            .listen((config) {
              if (!mounted) return;
              setState(() => _attendanceConfig = config);
              _markReady('attendanceConfig');
              _refreshAbsenceSummaries();
            });

    // 8. Watch emp_payroll_deduction for this employee
    _deductionsSub =
        (db.select(db.empPayrollDeductions)
              ..where(
                (t) =>
                    t.firmId.equals(firmId) &
                    t.employeeId.equals(empId) &
                    t.rowDeleted.equals(false),
              )
              ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
            .watch()
            .listen((rows) {
              if (!mounted) return;
              setState(() {
                _recurringDeductions = [
                  for (final r in rows)
                    RecurringPayrollItem(
                      id: r.id,
                      name: r.name,
                      amount: r.amount,
                      startMonth:
                          parseMonthYear(r.startMonth) ?? DateTime.now(),
                      endMonth: parseMonthYear(r.endMonth),
                      frequency: r.frequency,
                      status: r.status,
                      category: r.category ?? 'Advance Recovery',
                      description: r.description ?? '',
                    ),
                ];
              });
              _markReady('deductions');
            });
  }

  /// Streams that must have delivered once before the data this panel
  /// computes payslips from is complete.
  final Set<String> _readyStreams = {};
  final Completer<void> _dataReady = Completer<void>();
  static const int _requiredStreams = 10;

  void _markReady(String key) {
    _readyStreams.add(key);
    if (_readyStreams.length >= _requiredStreams && !_dataReady.isCompleted) {
      _dataReady.complete();
    }
  }

  /// Parses a Supabase `paused_date` value — a date-only `date` column — into
  /// the local-midnight [DateTime] the Drift column stores. Only the calendar
  /// day is kept, so a legacy full timestamp still resolves to its own day;
  /// this mirrors [LocalToCloud]'s date-only convention. Null stays null.
  static DateTime? _parsePausedDate(dynamic value) {
    if (value == null) return null;
    final parsed = DateTime.tryParse(value.toString());
    if (parsed == null) return null;
    return DateTime(parsed.year, parsed.month, parsed.day);
  }

  Future<void> _fetchAdditionsFromCloud(String firmId, String empId) async {
    try {
      final rows = await Supabase.instance.client
          .from('emp_payroll_addition')
          .select()
          .eq('firm_id', firmId)
          .eq('employee_id', empId);
      final db = AppDatabase.instance;
      for (final row in rows) {
        if (row['row_deleted'] == true) {
          final id = row['id'] as String?;
          if (id != null) {
            await (db.delete(
              db.empPayrollAdditions,
            )..where((t) => t.id.equals(id))).go();
          }
        } else {
          await db
              .into(db.empPayrollAdditions)
              .insertOnConflictUpdate(
                EmpPayrollAdditionsCompanion(
                  id: Value(row['id'] as String),
                  createdAt: Value(
                    DateTime.tryParse(row['created_at']?.toString() ?? '') ??
                        DateTime.now(),
                  ),
                  updatedAt: Value(
                    DateTime.tryParse(row['updated_at']?.toString() ?? ''),
                  ),
                  rowDeleted: Value(row['row_deleted'] as bool? ?? false),
                  firmId: Value(row['firm_id'] as String?),
                  employeeId: Value(row['employee_id'] as String?),
                  name: Value(row['name'] as String? ?? ''),
                  amount: Value((row['amount'] as num?)?.toDouble() ?? 0.0),
                  category: Value(row['category'] as String?),
                  frequency: Value(row['frequency'] as String? ?? 'Monthly'),
                  startMonth: Value(
                    row['start_month']?.toString() ??
                        formatMonthYear(DateTime.now()),
                  ),
                  endMonth: Value(row['end_month']?.toString()),
                  isOngoing: Value(row['is_ongoing'] as bool? ?? false),
                  status: Value(row['status'] as String? ?? 'Active'),
                  pausedDate: Value(_parsePausedDate(row['paused_date'])),
                  description: Value(row['description'] as String?),
                ),
              );
        }
      }
    } catch (e) {
      debugPrint('Error fetching emp_payroll_addition from cloud: $e');
    }
  }

  Future<void> _fetchDeductionsFromCloud(String firmId, String empId) async {
    try {
      final rows = await Supabase.instance.client
          .from('emp_payroll_deduction')
          .select()
          .eq('firm_id', firmId)
          .eq('employee_id', empId);
      final db = AppDatabase.instance;
      for (final row in rows) {
        if (row['row_deleted'] == true) {
          final id = row['id'] as String?;
          if (id != null) {
            await (db.delete(
              db.empPayrollDeductions,
            )..where((t) => t.id.equals(id))).go();
          }
        } else {
          await db
              .into(db.empPayrollDeductions)
              .insertOnConflictUpdate(
                EmpPayrollDeductionsCompanion(
                  id: Value(row['id'] as String),
                  createdAt: Value(
                    DateTime.tryParse(row['created_at']?.toString() ?? '') ??
                        DateTime.now(),
                  ),
                  updatedAt: Value(
                    DateTime.tryParse(row['updated_at']?.toString() ?? ''),
                  ),
                  rowDeleted: Value(row['row_deleted'] as bool? ?? false),
                  firmId: Value(row['firm_id'] as String?),
                  employeeId: Value(row['employee_id'] as String?),
                  name: Value(row['name'] as String? ?? ''),
                  amount: Value((row['amount'] as num?)?.toDouble() ?? 0.0),
                  category: Value(row['category'] as String?),
                  frequency: Value(row['frequency'] as String? ?? 'Monthly'),
                  startMonth: Value(
                    row['start_month']?.toString() ??
                        formatMonthYear(DateTime.now()),
                  ),
                  endMonth: Value(row['end_month']?.toString()),
                  isOngoing: Value(row['is_ongoing'] as bool? ?? false),
                  status: Value(row['status'] as String? ?? 'Active'),
                  pausedDate: Value(_parsePausedDate(row['paused_date'])),
                  description: Value(row['description'] as String?),
                ),
              );
        }
      }
    } catch (e) {
      debugPrint('Error fetching emp_payroll_deduction from cloud: $e');
    }
  }

  Future<void> _fetchPayslipsFromCloud(String firmId, String empId) async {
    try {
      final rows = await Supabase.instance.client
          .from('payslip_list')
          .select()
          .eq('firm_id', firmId)
          .eq('employee_id', empId);
      for (final row in rows) {
        if (row['row_deleted'] == true) {
          final id = row['id'] as String?;
          if (id != null) await _deletePayslipFromDrift(id);
        } else {
          await _upsertPayslipIntoDrift(row);
        }
      }
    } catch (e) {
      debugPrint('Error fetching payslips from cloud: $e');
    }
  }

  void _subscribePayslipsRealtime(String firmId, String empId) {
    _payslipsRealtimeChannel?.unsubscribe();
    final supa = Supabase.instance.client;
    _payslipsRealtimeChannel = supa
        .channel(
          'realtime-payslip_list-$empId-${DateTime.now().millisecondsSinceEpoch}',
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'payslip_list',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'employee_id',
            value: empId,
          ),
          callback: (payload) {
            if (!mounted) return;
            final eventType = payload.eventType;
            if (eventType == PostgresChangeEvent.delete) {
              final oldRow = payload.oldRecord;
              final id = oldRow['id'] as String?;
              if (id != null) _deletePayslipFromDrift(id);
            } else {
              final newRow = payload.newRecord;
              if (newRow.isNotEmpty) {
                if (newRow['row_deleted'] == true) {
                  final id = newRow['id'] as String?;
                  if (id != null) _deletePayslipFromDrift(id);
                } else {
                  _upsertPayslipIntoDrift(newRow);
                }
              }
            }
          },
        );
    _payslipsRealtimeChannel?.subscribe();
  }

  Future<void> _upsertPayslipIntoDrift(Map<String, dynamic> row) async {
    final db = AppDatabase.instance;
    await db
        .into(db.payslipLists)
        .insertOnConflictUpdate(
          PayslipListsCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              DateTime.tryParse(row['created_at']?.toString() ?? '') ??
                  DateTime.now(),
            ),
            updatedAt: Value(
              DateTime.tryParse(row['updated_at']?.toString() ?? ''),
            ),
            rowDeleted: Value(row['row_deleted'] as bool? ?? false),
            firmId: Value(row['firm_id'] as String?),
            employeeId: Value(row['employee_id'] as String?),
            monthYear: Value(row['month_year'] as String?),
            salaryAddition: Value(
              row['salary_addition'] is String
                  ? row['salary_addition'] as String
                  : jsonEncode(row['salary_addition']),
            ),
            salaryDeduction: Value(
              row['salary_deduction'] is String
                  ? row['salary_deduction'] as String
                  : jsonEncode(row['salary_deduction']),
            ),
            pfJsonId: Value(row['pf_json_id'] as String?),
            payslipGeneratedDate: Value(
              DateTime.tryParse(
                row['payslip_generated_date']?.toString() ?? '',
              ),
            ),
            salaryPaidDate: Value(
              DateTime.tryParse(row['salary_paid_date']?.toString() ?? ''),
            ),
          ),
        );
  }

  Future<void> _deletePayslipFromDrift(String id) async {
    final db = AppDatabase.instance;
    await (db.delete(db.payslipLists)..where((t) => t.id.equals(id))).go();
  }

  /// Toggles the Provident Fund tab. The TabBar/TabBarView live under the
  /// [DefaultTabController] built in build(), whose length follows
  /// [_visibleTabs] — the framework recreates the controller whenever the
  /// count changes, so no manual controller juggling is needed here.
  void _setPfEnabled(bool enabled) {
    if (enabled == _pfEnabled) return;
    setState(() => _pfEnabled = enabled);
  }

  double get _totalEarnings =>
      _salaryComponents.fold(0, (sum, item) => sum + item.amount);

  /// Monthly PF deduction (employee's 12% share) for a given payroll month.
  double _pfDeductionForMonth(DateTime month) {
    if (!_pfEnabled || !_hasPfConfig) return 0.0;
    return _pfEmployeeAmount;
  }

  /// Whether [loan] is recoverable in [month]. Both the displayed active-loan
  /// count and the EMI amount use this single eligibility rule so they cannot
  /// disagree.
  bool _isLoanRecoverableForMonth(Loan loan, DateTime month) {
    if (loan.status != 'Active' && loan.status != 'Approved') return false;

    final payrollMonth = DateTime(month.year, month.month);
    final start = parseMonthYear(loan.emiStartMonthYear);
    final emiEnd = parseMonthYear(loan.emiEndMonthYear);
    final end = parseMonthYear(loan.settledOn) ?? emiEnd;

    if (start != null && payrollMonth.isBefore(start)) return false;
    if (end != null && payrollMonth.isAfter(end)) return false;
    return true;
  }

  /// Monthly loan deduction (EMI recovery) for a given payroll month across
  /// all active/approved loans whose EMI window includes that month.
  double _loanDeductionForMonth(DateTime month) {
    double total = 0.0;
    for (final loan in _employeeLoans) {
      // Validate status and EMI dates before reading statement history. The
      // old order let a statement entry outside the loan's current EMI window
      // produce a deduction while the UI reported zero active loans.
      if (!_isLoanRecoverableForMonth(loan, month)) continue;

      // 1. Check statement entries first if present
      if (loan.statement != null && loan.statement!.isNotEmpty) {
        try {
          final decoded = jsonDecode(loan.statement!);
          if (decoded is List) {
            bool matchedStatement = false;
            for (final item in decoded) {
              if (item is Map) {
                final m = item['month'] ?? item['date'] ?? item['emi_date'];
                DateTime? entryMonth;
                if (m is String) entryMonth = DateTime.tryParse(m);
                if (m is int) {
                  entryMonth = DateTime.fromMillisecondsSinceEpoch(m);
                }
                if (entryMonth != null &&
                    entryMonth.year == month.year &&
                    entryMonth.month == month.month) {
                  final amt =
                      item['amount'] ?? item['emi'] ?? item['emi_amount'];
                  if (amt is num) {
                    total += amt.toDouble();
                    matchedStatement = true;
                    break;
                  } else if (amt is String) {
                    total += double.tryParse(amt) ?? 0.0;
                    matchedStatement = true;
                    break;
                  }
                }
              }
            }
            if (matchedStatement) continue;
          }
        } catch (e) {
          debugPrint('Error parsing loan statement: $e');
        }
      }

      // 2. No statement entry exists for this eligible month, so use the
      // configured EMI (or derive it from principal / tenure).
      final emi =
          loan.emiAmount ??
          ((loan.tenureMonths != null && loan.tenureMonths! > 0)
              ? (loan.loanAmount ?? 0) / loan.tenureMonths!
              : 0.0);
      total += emi;
    }
    return _round2(total);
  }

  int _activeLoanCountForMonth(DateTime month) => _employeeLoans
      .where((loan) => _isLoanRecoverableForMonth(loan, month))
      .length;

  bool _isItemActiveForMonth(RecurringPayrollItem item, DateTime month) {
    if (item.status != 'Active') return false;
    final m = DateTime(month.year, month.month);
    final start = DateTime(item.startMonth.year, item.startMonth.month);
    if (m.isBefore(start)) return false;
    if (item.endMonth != null) {
      final end = DateTime(item.endMonth!.year, item.endMonth!.month);
      if (m.isAfter(end)) return false;
    }
    return true;
  }

  List<RecurringPayrollItem> _activeAdditionsForMonth(DateTime month) {
    return _recurringAdditions
        .where((item) => _isItemActiveForMonth(item, month))
        .toList();
  }

  List<RecurringPayrollItem> _activeDeductionsForMonth(DateTime month) {
    return _recurringDeductions
        .where((item) => _isItemActiveForMonth(item, month))
        .toList();
  }

  /// Per-day salary for [month]: the monthly gross (salary structure only,
  /// recurring additions excluded) divided by the month's working
  /// weekdays — the same rate the attendance section's 'per_day_salary'
  /// deduction uses.
  double _perDaySalaryForMonth(DateTime month) {
    final config = _attendanceConfig ?? DashboardCache.attendanceConfig;
    if (config == null) return 0.0;
    return PayslipAbsenceCalculator.perDaySalary(
      workingDays: config.workingDays,
      monthlyGross: _totalEarnings,
      month: month,
    );
  }

  /// Paid Leave deduction for [month]: every Approved leave of this
  /// employee that starts in [month] and whose leave package (matched via
  /// leave_package_id) has deduct_money enabled deducts its number_of_days
  /// — at the package's custom_deduction_amount per day when
  /// amount_deduction_type is 'custom', otherwise at the employee's
  /// per-day salary. A leave spanning two months is attributed to the
  /// month it starts in, so its days are deducted exactly once.
  _PaidLeaveSummary? _paidLeaveForMonth(DateTime month) {
    double days = 0;
    double amount = 0;
    double? perDay;
    bool mixedRates = false;
    for (final leave in _employeeLeaves) {
      if (leave.status != 'Approved') continue;
      final from = leave.fromDate;
      if (from == null) continue;
      if (from.year != month.year || from.month != month.month) continue;
      final leaveDays = leave.numberOfDays ?? 0.0;
      if (leaveDays <= 0) continue;
      final package = _leavePackagesById[leave.leavePackageId];
      if (package == null || !package.deductMoney) continue;
      final rate = package.amountDeductionType == 'custom'
          ? (package.customDeductionAmount ?? 0.0)
          : _perDaySalaryForMonth(month);
      days += leaveDays;
      amount += rate * leaveDays;
      if (perDay == null) {
        perDay = rate;
      } else if (perDay != rate) {
        mixedRates = true;
      }
    }
    if (days <= 0) return null;
    return (
      days: days,
      amount: _round2(amount),
      perDay: mixedRates ? null : perDay,
    );
  }

  /// Whole days render without a trailing '.0' (e.g. '3'), halves as '0.5'.
  String _formatLeaveDays(double days) =>
      days % 1 == 0 ? days.toInt().toString() : days.toStringAsFixed(1);

  String _paidLeaveSubtitle(DateTime month) {
    final paidLeave = _paidLeaveForMonth(month);
    if (paidLeave == null) return '';
    return '${_formatLeaveDays(paidLeave.days)} paid leave day'
        '${paidLeave.days == 1 ? '' : 's'}'
        '${paidLeave.perDay != null ? ' · ${_fmt(paidLeave.perDay!)} per day' : ''}';
  }

  /// Resolves or reconstructs the descriptive subtext for a deduction line
  /// item (e.g. absent day count and rate, PF wage, active loan count).
  String _resolveDeductionSubtitle(DateTime month, _PayslipItem item) {
    if (item.subtitle != null && item.subtitle!.trim().isNotEmpty) {
      return item.subtitle!.trim();
    }

    final name = item.name.trim();

    if (name == 'Provident Fund (EPF)' ||
        name.toLowerCase().contains('provident fund')) {
      final wage = _pfWageForCalc > 0
          ? _pfWageForCalc
          : (item.amount > 0 ? (item.amount / 0.12) : 0.0);
      return '12% employee share of ${_fmt(wage)} PF wage';
    }

    if (name == 'Loan Recovery (EMI)' ||
        name.toLowerCase().contains('loan recovery')) {
      final count = _activeLoanCountForMonth(month);
      final activeCount = count > 0 ? count : 1;
      return '$activeCount active loan${activeCount == 1 ? '' : 's'}';
    }

    if (name == 'Absent Deduction' ||
        name.toLowerCase().contains('absent deduction')) {
      final absenceSummary = _absenceByMonth[_monthKey(month)];
      if (absenceSummary != null &&
          absenceSummary.deductionEnabled &&
          absenceSummary.absentDates.isNotEmpty) {
        return '${absenceSummary.absentDates.length} absent day${absenceSummary.absentDates.length == 1 ? '' : 's'} · ${_fmt(absenceSummary.deductionPerDay)} per day';
      }
      final perDay = _perDaySalaryForMonth(month);
      if (perDay > 0 && item.amount > 0) {
        final days = (item.amount / perDay).round();
        return '$days absent day${days == 1 ? '' : 's'} · ${_fmt(perDay)} per day';
      }
      return '';
    }

    if (name == 'Paid Leave' || name.toLowerCase().contains('paid leave')) {
      final subtitle = _paidLeaveSubtitle(month);
      if (subtitle.isNotEmpty) return subtitle;
      final perDay = _perDaySalaryForMonth(month);
      if (perDay > 0 && item.amount > 0) {
        final days = item.amount / perDay;
        return '${_formatLeaveDays(days)} paid leave day${days == 1 ? '' : 's'} · ${_fmt(perDay)} per day';
      }
      return '';
    }

    final match = _recurringDeductions
        .where((r) => r.name.toLowerCase().trim() == name.toLowerCase())
        .firstOrNull;
    if (match != null && match.category.isNotEmpty) {
      return 'Recurring (${match.category})';
    }

    return 'Recurring Deduction';
  }

  Future<PayslipAbsenceSummary> _calculateAbsenceSummary(DateTime month) async {
    final firmId = Globals.firmDetails?.id ?? Globals.userDetails?.firmId;
    if (firmId == null) return PayslipAbsenceSummary.empty;
    return PayslipAbsenceCalculator.calculate(
      database: AppDatabase.instance,
      firmId: firmId,
      employee: widget.selectedEmp,
      month: month,
      // Per-day salary is derived from the salary structure alone — the
      // total sum of per_emp_salary.active_salary_breakup. Recurring
      // "Other Additions" are deliberately excluded.
      monthlyGross: _totalEarnings,
      attendanceConfiguration:
          _attendanceConfig ?? DashboardCache.attendanceConfig,
      // Nobody is absent after they were terminated.
      lastPayableDate: _isTerminationMonth(month) ? _lastWorkingDay : null,
    );
  }

  Future<void> _refreshAbsenceSummaries() async {
    final employeeId = widget.selectedEmp.id;
    // Every month the Payslips tab can currently render a live tile for
    // (the running month, persisted rows, and the ungenerated months since
    // the salary was created), deduplicated by month key.
    final monthKeys = <String>{
      _monthKey(_currentMonthStart),
      for (final month in _payslipMonths()) _monthKey(month),
    };
    final entries = await Future.wait(
      monthKeys.map((key) async {
        final month = _monthFromKey(key)!;
        return MapEntry(key, await _calculateAbsenceSummary(month));
      }),
    );
    if (!mounted || widget.selectedEmp.id != employeeId) return;
    setState(() {
      for (final entry in entries) {
        _absenceByMonth[entry.key] = entry.value;
      }
    });
  }

  double get _currentLoanDeduction =>
      _loanDeductionForMonth(_currentMonthStart);

  String _fmt(double amount) => '₹${_currency.format(amount)}';

  void _openSalaryEditor(
    BuildContext context, {
    SalaryPayoutSection section = SalaryPayoutSection.all,
  }) {
    showAddOrEditSalaryAndPayout(
      context,
      edit: _hasSalaryStructure,
      section: section,
      employeeId: widget.selectedEmp.id,
      initialComponents: _hasSalaryStructure ? _salaryComponents : null,
      initialPayout: _payoutDetails,
      onSaved: (components, payout) async {
        final hadPreviousSalary = _hasSalaryStructure;
        setState(() {
          _salaryComponents = components;
          _payoutDetails = payout;
          if (hadPreviousSalary) {
            _hasSalaryHistory = true;
          }
          _expandedMonthKey ??= _defaultExpandedMonthKey();
        });
        _refreshAbsenceSummaries();

        final firmId = Globals.firmDetails?.id ?? Globals.userDetails?.firmId;
        if (firmId != null && mounted) {
          final db = AppDatabase.instance;
          final updated =
              await (db.select(db.perEmpSalary)..where(
                    (t) =>
                        t.firmId.equals(firmId) &
                        t.employeeId.equals(widget.selectedEmp.id) &
                        t.rowDeleted.equals(false),
                  ))
                  .getSingleOrNull();
          if (updated != null && mounted) {
            final historyJson = updated.salaryBreakupHistory;
            if (historyJson != null &&
                historyJson.trim().isNotEmpty &&
                historyJson.trim() != '[]') {
              try {
                final decoded = jsonDecode(historyJson);
                if (decoded is List && decoded.isNotEmpty) {
                  setState(() => _hasSalaryHistory = true);
                }
              } catch (_) {}
            }
          }
        }
      },
    );
  }

  void _openPfEditor(BuildContext context) {
    showAddOrEditPf(
      context,
      edit: _hasPfConfig,
      employeeId: widget.selectedEmp.id,
      initialConfig: _pfConfig,
      initialBasicSalary: _basicSalaryAmount > 0 ? _basicSalaryAmount : null,
    );
  }

  bool get _hasPfConfig => _pfConfig != null;

  /// Monthly Basic Salary resolved from the live salary structure
  /// (per_emp_salary.salary_breakup). 0 when no salary structure exists.
  double get _basicSalaryAmount {
    for (final c in _salaryComponents) {
      final name = c.name.toLowerCase().trim();
      if (name == 'basic salary' || name.contains('basic salary')) {
        return c.amount;
      }
    }
    return 0;
  }

  /// The active PF calculation snapshot decoded from `active_pf` JSON.
  PfSnapshot? get _pfSnapshot => PfSnapshot.decode(_pfConfig?.activePf);

  /// The monthly wage all PF percentages are calculated on.
  ///
  /// 'custom' uses the snapshotted amount; 'basic_salary' prefers the live
  /// Basic Salary from the current salary structure and falls back to the
  /// wage in the active snapshot.
  double get _pfWageForCalc {
    final snapshot = _pfSnapshot;
    if (snapshot != null && snapshot.pfWageType == kWageTypeCustom) {
      return snapshot.pfWageForCalculation;
    }
    final live = _basicSalaryAmount;
    if (live > 0) return live;
    return snapshot?.pfWageForCalculation ?? 0;
  }

  double get _pfEmployeeAmount =>
      _round2(_pfWageForCalc * kEmployeePfPct / 100);

  double get _pfEmployerEps => _round2(_pfWageForCalc * kEmployerEpsPct / 100);

  double get _pfEmployerEpf => _round2(_pfWageForCalc * kEmployerEpfPct / 100);

  double get _pfTotalDeposit =>
      _round2(_pfEmployeeAmount + _pfEmployerEps + _pfEmployerEpf);

  double _round2(double value) => (value * 100).roundToDouble() / 100;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    // If salary structure is not set yet, hide the full tabbar and show
    // only the empty salary setup view. Once salary is set, the tabbar
    // appears immediately.
    if (!_hasSalaryStructure) {
      return _buildSalaryNotSetConfiguredView(colorScheme, textTheme);
    }

    // The controller is framework-owned: DefaultTabController recreates it
    // whenever [length] changes (i.e. when payroll_configuration.pf_enabled
    // toggles the Provident Fund tab) while preserving the selected index.
    // TabBar and TabBarView below pick it up from the scope implicitly.
    return DefaultTabController(
      length: _visibleTabs.length,
      child: _buildPanel(colorScheme, textTheme),
    );
  }

  Widget _buildSalaryNotSetConfiguredView(
    ColorScheme colorScheme,
    TextTheme textTheme,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.asBottomSheet) _buildDragHandle(colorScheme),
        _buildEmployeeTopBar(colorScheme, textTheme),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: _addSalaryAndPayoutEmptyState(context),
          ),
        ),
      ],
    );
  }

  Widget _buildDragHandle(ColorScheme colorScheme) {
    return Center(
      child: Container(
        width: 40,
        height: 4,
        margin: const EdgeInsets.only(top: 10, bottom: 4),
        decoration: BoxDecoration(
          color: colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }

  Widget _buildEmployeeTopBar(ColorScheme colorScheme, TextTheme textTheme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: colorScheme.outline.withValues(alpha: 0.5)),
        ),
      ),
      child: Row(
        children: [
          AdaptiveProfileAvatar(
            imageUrl: widget.selectedEmp.userImage,
            name: widget.selectedEmp.name ?? 'Unknown',
            radius: 20,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  widget.selectedEmp.name ?? 'Unknown',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  widget.selectedEmp.employeeId != null &&
                          widget.selectedEmp.employeeId!.isNotEmpty
                      ? 'Employee ID: ${widget.selectedEmp.employeeId}'
                      : (widget.selectedEmp.email ?? 'Payroll details'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
              ],
            ),
          ),
          if (widget.asBottomSheet) ...[
            const SizedBox(width: 8),
            IconButton(
              icon: const Icon(Icons.close_rounded),
              tooltip: 'Close',
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPanel(ColorScheme colorScheme, TextTheme textTheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.asBottomSheet) _buildDragHandle(colorScheme),
        // ── Top bar: employee identity ──
        _buildEmployeeTopBar(colorScheme, textTheme),

        // ── Tab Bar (+ financial year picker while Payslips is selected) ──
        Container(
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: colorScheme.outline.withValues(alpha: 0.5),
              ),
            ),
          ),
          child: _buildTabBarRow(
            TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              indicatorSize: TabBarIndicatorSize.tab,
              dividerColor: Colors.transparent,
              overlayColor: WidgetStateProperty.all(Colors.transparent),
              labelColor: colorScheme.primary,
              unselectedLabelColor: colorScheme.onSurface.withValues(
                alpha: 0.6,
              ),
              indicatorColor: colorScheme.primary,
              indicatorWeight: 2.5,
              labelStyle: textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
              unselectedLabelStyle: textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w500,
              ),
              tabs: _visibleTabs.map((tab) {
                return Tab(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(tab.$2, size: 16),
                      const SizedBox(width: 8),
                      Text(tab.$1),
                    ],
                  ),
                );
              }).toList(),
            ),
          ),
        ),

        // ── Tab Views ──
        Expanded(
          child: TabBarView(
            children: [
              _buildPayslipsTab(context),
              _buildSalaryAndAccountTab(context),
              if (_pfEnabled) _buildProvidentFundTab(context),
              _buildOtherAdditionsTab(context),
              _buildOtherDeductionsTab(context),
            ],
          ),
        ),
      ],
    );
  }

  /// The tab bar row: the scrollable tabs on the left, with the financial
  /// year picker pinned to the right edge — rendered only while the
  /// Payslips tab is selected, so the other tabs keep the full width.
  ///
  /// The picker reads the framework-owned [DefaultTabController] through a
  /// [Builder] (this State's own context sits above it) and follows it via
  /// [AnimatedBuilder], so it appears and disappears with the selection.
  Widget _buildTabBarRow(Widget tabBar) {
    return Builder(
      builder: (tabBarContext) {
        final controller = DefaultTabController.of(tabBarContext);
        return LayoutBuilder(
          builder: (context, constraints) {
            // Keep the picker narrow on squeezed panels so the tabs still
            // have room to scroll.
            final pickerWidth = constraints.maxWidth < 520 ? 132.0 : 170.0;
            return Row(
              children: [
                Expanded(child: tabBar),
                AnimatedBuilder(
                  animation: controller,
                  builder: (context, _) {
                    if (controller.index != _payslipsTabIndex) {
                      return const SizedBox.shrink();
                    }
                    return Padding(
                      padding: const EdgeInsets.only(left: 12, right: 16),
                      child: _buildFyDropdown(width: pickerWidth),
                    );
                  },
                ),
              ],
            );
          },
        );
      },
    );
  }

  // ─────────────────────────────────────────────────────────
  // 1. Payslips Tab
  // ─────────────────────────────────────────────────────────

  /// Start year of the organization's financial year that [date] falls in.
  static int _fyStartYearOf(DateTime date) =>
      FinancialYear.current.startYearOf(date);

  /// Start year of the ongoing financial year.
  static int get _currentFyStartYear => _fyStartYearOf(DateTime.now());

  /// FY preselected in the dropdown: the ongoing financial year — it always
  /// contains the live running-month tile. Older FYs (the joining FY and
  /// every FY with persisted payslips) remain selectable.
  int get _defaultFyStartYear => _currentFyStartYear;

  /// Selectable financial years, newest first — the current FY, the FY the
  /// salary structure was created in, and every FY that has persisted
  /// payslip_list rows. Nothing is derived from the joining date: the list
  /// is purely table-driven.
  List<int> get _fyOptions {
    final createdMonth = _salaryCreatedMonth;
    final fys = <int>{
      _currentFyStartYear,
      if (createdMonth != null) _fyStartYearOf(createdMonth),
      ..._payslipRows.map((row) {
        final m = _monthFromKey(row.monthYear);
        return m == null ? _currentFyStartYear : _fyStartYearOf(m);
      }),
    };
    final list = fys.toList()..sort((a, b) => b.compareTo(a));
    return list;
  }

  String _fyLabel(int startYear) =>
      'FY ${FinancialYear.current.label(startYear)}';

  String _monthKey(DateTime month) =>
      '${month.year}-${month.month.toString().padLeft(2, '0')}';

  /// First day of the running month.
  DateTime get _currentMonthStart {
    final now = DateTime.now();
    return DateTime(now.year, now.month);
  }

  /// The employee's last working day, or null while still employed.
  /// `last_working_date` is a date-only value, so it is used as stored;
  /// `terminated_at` is a timestamp and is converted to local time.
  DateTime? get _lastWorkingDay {
    final explicit = widget.lastWorkingDate;
    if (explicit != null) return DateUtils.dateOnly(explicit);
    final emp = widget.selectedEmp;
    if (emp.lastWorkingDate != null) {
      return DateUtils.dateOnly(emp.lastWorkingDate!);
    }
    if (emp.terminated && emp.terminatedAt != null) {
      return DateUtils.dateOnly(emp.terminatedAt!.toLocal());
    }
    return null;
  }

  /// Working days of the final month that fall after the last working day
  /// and the per-day rate they are left unpaid at. Null outside the final
  /// month, or when the employee worked up to the end of it.
  ({int days, double perDay})? _unpaidDaysAfterLastWorking(DateTime month) {
    final last = _lastWorkingDay;
    final config = _attendanceConfig ?? DashboardCache.attendanceConfig;
    if (last == null || config == null || !_isTerminationMonth(month)) {
      return null;
    }
    final days = PayslipAbsenceCalculator.workingDaysAfter(
      workingDays: config.workingDays,
      lastWorkedDay: last,
      month: month,
    );
    final perDay = _perDaySalaryForMonth(month);
    if (days == 0 || perDay <= 0) return null;
    return (days: days, perDay: perDay);
  }

  /// Deduction line for [_unpaidDaysAfterLastWorking], or null.
  Map<String, dynamic>? _unpaidDaysDeduction(DateTime month) {
    final unpaid = _unpaidDaysAfterLastWorking(month);
    final last = _lastWorkingDay;
    if (unpaid == null || last == null) return null;
    return {
      'name': 'Not Employed (After Last Working Day)',
      'amount': _round2(unpaid.perDay * unpaid.days),
      'unemployed_days': unpaid.days,
      'subtitle':
          '${unpaid.days} working day${unpaid.days == 1 ? '' : 's'} after '
          '${DateFormat('dd MMM yyyy').format(last)} · ${_fmt(unpaid.perDay)} per day',
    };
  }

  /// Whether [month] is the month the employee was terminated in — their
  /// last, partly worked payroll month.
  bool _isTerminationMonth(DateTime month) {
    final t = _lastWorkingDay;
    return t != null && t.year == month.year && t.month == month.month;
  }

  /// Whether [month] lies after the termination month (nothing is owed).
  bool _isAfterTermination(DateTime month) {
    final t = _lastWorkingDay;
    return t != null && month.isAfter(DateTime(t.year, t.month));
  }

  /// A month's payroll period has ended once the month itself is over. The
  /// running month is always still in progress — except the month the
  /// employee was terminated in, which ends on the termination date.
  bool _isPeriodEnded(DateTime month) =>
      month.isBefore(_currentMonthStart) || _isTerminationMonth(month);

  /// Parses a payslip_list `month_year` key ('yyyy-MM', 'MM/yyyy', or any
  /// parseable date string) into the first day of that month.
  DateTime? _monthFromKey(String? monthYear) => parseMonthYear(monthYear);

  /// The persisted payslip row for [month], if one exists.
  PayslipList? _payslipRowFor(DateTime month) {
    for (final row in _payslipRows) {
      final m = _monthFromKey(row.monthYear);
      if (m != null && m.year == month.year && m.month == month.month) {
        return row;
      }
    }
    return null;
  }

  /// First day of the month the employee's salary structure was created
  /// in — the earliest ungenerated payslip month shown on the Payslips
  /// tab. Null while no per_emp_salary row exists.
  DateTime? get _salaryCreatedMonth {
    final created = _salaryCreatedAt;
    if (created == null) return null;
    final local = created.toLocal();
    return DateTime(local.year, local.month);
  }

  /// Payslip months of the selected financial year, newest first: the
  /// persisted payslip_list rows plus every month from the salary
  /// structure's creation month (per_emp_salary.created_at) through the
  /// running month. A salary created in July therefore shows July, August
  /// and September as ungenerated tiles while the current month is
  /// September.
  List<DateTime> _payslipMonths() {
    // Keyed by 'yyyy-MM' so a persisted row and the same live month never
    // duplicate (DateTime == is timezone-sensitive; the key is not).
    final monthsByKey = <String, DateTime>{};
    for (final row in _payslipRows) {
      final m = _monthFromKey(row.monthYear);
      if (m == null) continue;
      if (_fyStartYearOf(m) != _selectedFyStartYear) continue;
      monthsByKey[_monthKey(m)] = m;
    }
    final current = _currentMonthStart;
    if (_fyStartYearOf(current) == _selectedFyStartYear &&
        !_isAfterTermination(current)) {
      monthsByKey[_monthKey(current)] = current;
    }
    final createdMonth = _salaryCreatedMonth;
    if (createdMonth != null) {
      // Ungenerated tiles run from the salary-creation month through the
      // running month, clamped to the selected financial year.
      final fy = FinancialYear.current;
      final fyStart = DateTime(_selectedFyStartYear, fy.startMonth);
      final fyEnd = fy.monthStart(_selectedFyStartYear, 11);
      var m = createdMonth.isBefore(fyStart) ? fyStart : createdMonth;
      var last = current.isBefore(fyEnd) ? current : fyEnd;
      // No payslip months after the employee was terminated.
      final terminated = _lastWorkingDay;
      if (terminated != null) {
        final terminationMonth = DateTime(terminated.year, terminated.month);
        if (terminationMonth.isBefore(last)) last = terminationMonth;
      }
      while (!m.isAfter(last)) {
        monthsByKey[_monthKey(m)] = m;
        m = DateTime(m.year, m.month + 1);
      }
    }
    final months = monthsByKey.values.toList()..sort((a, b) => b.compareTo(a));
    return months;
  }

  /// The tile expanded by default: the current month while the selected FY
  /// contains it, otherwise the newest month on the list.
  String? _defaultExpandedMonthKey() {
    final months = _payslipMonths();
    if (months.contains(_currentMonthStart)) {
      return _monthKey(_currentMonthStart);
    }
    return months.isEmpty ? null : _monthKey(months.first);
  }

  void _onFyChanged(int fyStartYear) {
    setState(() {
      _selectedFyStartYear = fyStartYear;
      _expandedMonthKey = _defaultExpandedMonthKey();
    });
    // The visible month set changes with the FY, so the live tiles of the
    // newly selected FY need their absence summaries computed too.
    _refreshAbsenceSummaries();
  }

  /// Whether the payslip for [month] has been generated — true exactly
  /// when a non-deleted row exists in `payslip_list` for this employee and
  /// month.
  bool _isPayslipGenerated(DateTime month) => _payslipRowFor(month) != null;

  /// `kind` tag stored on recurring "Other Addition" / "Other Deduction"
  /// entries inside the payslip_list JSON so the breakup cards can render
  /// them as their own labelled group under a divider.
  static const String _kOtherAddition = 'other_addition';
  static const String _kOtherDeduction = 'other_deduction';

  /// Decodes a payslip_list `salary_addition` / `salary_deduction` JSON
  /// column into named amounts. Accepts a JSON array of objects with a
  /// name-ish and an amount-ish key (plus an optional `kind` tag); malformed
  /// or empty values yield an empty list.
  List<_PayslipItem> _parseAmountList(String? json) {
    final trimmed = json?.trim();
    if (trimmed == null || trimmed.isEmpty || trimmed == '[]') {
      return const [];
    }
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is! List) return const [];
      return [
        for (final item in decoded)
          if (item is Map)
            (
              name: (item['name'] ?? item['label'] ?? item['title'] ?? '')
                  .toString(),
              amount: _amountOf(item),
              kind: item['kind'] is String ? item['kind'] as String : null,
              subtitle: item['subtitle'] is String
                  ? item['subtitle'] as String
                  : null,
            ),
      ];
    } catch (e) {
      debugPrint('Error parsing payslip amounts JSON: $e');
      return const [];
    }
  }

  double _amountOf(Map item) {
    final raw = item['amount'] ?? item['value'] ?? item['total'];
    if (raw is num) return raw.toDouble();
    return double.tryParse('$raw') ?? 0.0;
  }

  /// Splits a payslip's line items into the standard entries and the
  /// recurring "Other" group. Entries tagged at generation time
  /// ([_kOtherAddition] / [_kOtherDeduction]) are used directly; untagged
  /// entries (payslips generated before the tag existed) fall back to a
  /// name match against the employee's recurring items.
  (List<_PayslipItem>, List<_PayslipItem>) _splitOtherItems(
    List<_PayslipItem> items, {
    required bool isAddition,
  }) {
    final otherKind = isAddition ? _kOtherAddition : _kOtherDeduction;
    final recurringNames = {
      for (final r in isAddition ? _recurringAdditions : _recurringDeductions)
        r.name.toLowerCase().trim(),
    };
    final base = <_PayslipItem>[];
    final other = <_PayslipItem>[];
    for (final item in items) {
      final isOther = item.kind != null
          ? item.kind == otherKind
          : recurringNames.contains(item.name.toLowerCase().trim());
      (isOther ? other : base).add(item);
    }
    return (base, other);
  }

  /// One amount row of the payslip breakup cards (earnings and deductions).
  Widget _payslipAmountRow(
    BuildContext context, {
    required String name,
    String? subtitle,
    required double amount,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  name,
                  style: textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w500,
                    color: colorScheme.onSurface,
                  ),
                ),
                if (subtitle != null && subtitle.isNotEmpty)
                  Text(
                    subtitle,
                    style: textTheme.labelSmall?.copyWith(
                      fontSize: 10,
                      color: colorScheme.onSurface.withValues(alpha: 0.5),
                    ),
                  ),
              ],
            ),
          ),
          Text(
            _fmt(amount),
            style: textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: colorScheme.onSurface,
            ),
          ),
        ],
      ),
    );
  }

  /// A thin divider labelled [label] that separates the standard salary
  /// entries from the recurring group in the payslip breakup cards.
  Widget _otherItemsDivider(BuildContext context, String label) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final lineColor = theme.dividerColor.withValues(alpha: 0.8);

    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 2),
      child: Row(
        children: [
          Expanded(child: Divider(height: 1, thickness: 0.8, color: lineColor)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.4,
                color: colorScheme.onSurface.withValues(alpha: 0.55),
              ),
            ),
          ),
          Expanded(child: Divider(height: 1, thickness: 0.8, color: lineColor)),
        ],
      ),
    );
  }

  /// Unified payslip content for [month]: decoded from the persisted
  /// payslip_list row when one exists, otherwise computed live for the
  /// ungenerated month from the employee's current salary, PF and loans.
  _PayslipData _payslipDataFor(DateTime month) {
    final row = _payslipRowFor(month);
    if (row != null) {
      return _PayslipData(
        isPersisted: true,
        additions: _parseAmountList(row.salaryAddition),
        deductions: _parseAmountList(row.salaryDeduction),
        generatedOn: row.payslipGeneratedDate ?? row.createdAt,
        paidOn: row.salaryPaidDate,
      );
    }
    final activeAdditions = _activeAdditionsForMonth(month);
    final activeDeductions = _activeDeductionsForMonth(month);
    final pfAmount = _pfDeductionForMonth(month);
    final loanAmount = _loanDeductionForMonth(month);
    final absenceSummary = _absenceByMonth[_monthKey(month)];
    final paidLeave = _paidLeaveForMonth(month);
    final paidLeaveSubtitle = _paidLeaveSubtitle(month);
    return _PayslipData(
      isPersisted: false,
      additions: [
        for (final c in _salaryComponents)
          (name: c.name, amount: c.amount, kind: null, subtitle: null),
        for (final a in activeAdditions)
          (
            name: a.name,
            amount: a.amount,
            kind: _kOtherAddition,
            subtitle: null,
          ),
      ],
      deductions: [
        // PF is only listed while the firm has PF enabled and the employee
        // is enrolled and a PF deduction applies.
        if (_pfEnabled && _hasPfConfig && pfAmount > 0)
          (
            name: 'Provident Fund (EPF)',
            amount: pfAmount,
            kind: null,
            subtitle: '12% employee share of ${_fmt(_pfWageForCalc)} PF wage',
          ),
        if (loanAmount > 0)
          (
            name: 'Loan Recovery (EMI)',
            amount: loanAmount,
            kind: null,
            subtitle:
                '${_activeLoanCountForMonth(month)} active loan${_activeLoanCountForMonth(month) == 1 ? '' : 's'}',
          ),
        if (absenceSummary != null &&
            absenceSummary.deductionEnabled &&
            absenceSummary.absentDates.isNotEmpty)
          (
            name: 'Absent Deduction',
            amount: absenceSummary.totalDeduction,
            kind: null,
            subtitle:
                '${absenceSummary.absentDates.length} absent day${absenceSummary.absentDates.length == 1 ? '' : 's'} · ${_fmt(absenceSummary.deductionPerDay)} per day',
          ),
        // Approved paid-leave days whose package deducts money.
        if (paidLeave != null)
          (
            name: 'Paid Leave',
            amount: paidLeave.amount,
            kind: null,
            subtitle: paidLeaveSubtitle,
          ),
        // Final month: working days after the last working day are unpaid.
        if (_unpaidDaysDeduction(month) case final unpaid?)
          (
            name: unpaid['name'] as String,
            amount: unpaid['amount'] as double,
            kind: null,
            subtitle: unpaid['subtitle'] as String,
          ),
        for (final d in activeDeductions)
          (
            name: d.name,
            amount: d.amount,
            kind: _kOtherDeduction,
            subtitle: 'Recurring (${d.category})',
          ),
      ],
    );
  }

  /// Payslip generation is user-triggered: the Generate Payslip button is
  /// actionable only for a closed payroll period that has no generated
  /// payslip yet — the salary payment date picked in the generation dialog
  /// must fall after the period month and no later than today.
  bool _canGeneratePayslip(DateTime month) =>
      _isPeriodEnded(month) && !_isPayslipGenerated(month);

  /// Generate Payslip is rendered for every month without a generated
  /// payslip — muted (still tappable, with an explanatory toast) while the
  /// period is still running.
  bool _showGenerateButton(DateTime month) => !_isPayslipGenerated(month);

  /// Email / PDF Payslip buttons appear once the payslip has been
  /// generated (payslip_generated_date set) — the row's stored amounts are
  /// what gets exported.
  bool _canSharePayslip(_PayslipData data) =>
      data.isPersisted && data.generatedOn != null;

  /// Generates the payslip for [month]: opens the salary payment date
  /// dialog first — the payment date is mandatory and must fall after the
  /// payroll period month, no later than today — then snapshots the live
  /// salary additions and the PF + loan deductions for that month into a
  /// payslip_list row, stamping payslip_generated_date (now) and the
  /// selected salary_paid_date.
  Future<void> _generatePayslip(DateTime month) async {
    // Generation writes the payslip row, pauses, loan statements and the
    // employee notification to Supabase — the button stops execution here
    // while the device is offline.
    if (!Globals.checkInternetWithToast()) return;
    if (_isSavingPayslip) return;

    // The salary payment date must be greater than the payroll period
    // month (earliest: the 1st of the following month) and no later than
    // the current date. A running period leaves that range empty, so the
    // dialog never opens for it.
    // The termination month is the exception: it can be paid from the
    // termination date itself.
    final firstDate = _isTerminationMonth(month)
        ? _lastWorkingDay!
        : DateTime(month.year, month.month + 1);
    final now = DateTime.now();
    final lastDate = DateTime(now.year, now.month, now.day);
    if (firstDate.isAfter(lastDate)) {
      ToastService.show(
        'Payslip cannot be generated during an ongoing period',
        type: ToastType.error,
      );
      return;
    }

    final absenceSummary = await _calculateAbsenceSummary(month);
    if (!mounted) return;
    setState(() => _absenceByMonth[_monthKey(month)] = absenceSummary);
    if (!absenceSummary.attendanceComplete) {
      ToastService.show(
        'This month\'s attendance is not on this device yet. Connect to the internet and try again.',
        type: ToastType.error,
      );
      return;
    }

    final result = await showPayslipGenerationDialog(
      context: context,
      month: month,
      firstDate: firstDate,
      lastDate: lastDate,
      absenceSummary: absenceSummary,
    );
    if (result == null || !mounted) return;

    setState(() {
      _isSavingPayslip = true;
      _savingAction = 'generate';
    });
    try {
      final ok = await _writeGeneratedPayslip(
        month,
        salaryPaidDate: result.salaryPaidDate,
        absenceSummary: result.absenceSummary,
      );
      if (ok && mounted) {
        ToastService.show(
          'Payslip generated for ${DateFormat('MMMM yyyy').format(month)}',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSavingPayslip = false;
          _savingAction = null;
        });
      }
    }
  }

  /// Terminate flow: once this panel's data has loaded, generates every
  /// pending payslip up to the termination month and pays it today, oldest
  /// first. Reports success through [PayrollDetailsPanel.onAutoSettleDone].
  Future<void> _autoSettleOnTermination() async {
    var ok = false;
    try {
      await _dataReady.future.timeout(const Duration(seconds: 20));
      final firmId = Globals.firmDetails?.id ?? Globals.userDetails?.firmId;
      final terminatedOn = _lastWorkingDay;
      if (firmId != null && terminatedOn != null) {
        final pending = await pendingTerminationPayrollMonths(
          firmId: firmId,
          employeeId: widget.selectedEmp.id,
          lastWorkingDate: terminatedOn,
        );
        final today = DateUtils.dateOnly(DateTime.now());
        ok = true;
        for (final month in pending) {
          if (!mounted) return;
          final absence = await _calculateAbsenceSummary(month);
          if (!absence.attendanceComplete) {
            ToastService.show(
              'This month\'s attendance is not on this device yet. Connect to the internet and try again.',
              type: ToastType.error,
            );
            ok = false;
            break;
          }
          final written = await _writeGeneratedPayslip(
            month,
            salaryPaidDate: today,
            absenceSummary: absence,
          );
          if (!written) {
            ok = false;
            break;
          }
          // Let the payslip / loan streams catch up before the next month
          // reads them.
          await Future<void>.delayed(const Duration(milliseconds: 300));
        }
      }
    } catch (e) {
      debugPrint('Error settling payroll on termination: $e');
      ok = false;
    }
    widget.onAutoSettleDone?.call(ok);
  }

  /// Core write for generating [month]: snapshots the live salary additions
  /// and the PF, loan, absence and paid-leave deductions into a
  /// payslip_list row and stamps payslip_generated_date (now) plus the
  /// selected [salaryPaidDate].
  /// Recurring additions/deductions are tagged with a `kind` so the breakup
  /// cards can group them under their "Other" divider.
  Future<bool> _writeGeneratedPayslip(
    DateTime month, {
    required DateTime salaryPaidDate,
    required PayslipAbsenceSummary absenceSummary,
  }) async {
    final firmId = Globals.firmDetails?.id ?? Globals.userDetails?.firmId;
    if (firmId == null) return false;
    final pfAmount = _pfDeductionForMonth(month);
    final loanAmount = _loanDeductionForMonth(month);
    final activeAdditions = _activeAdditionsForMonth(month);
    final activeDeductions = _activeDeductionsForMonth(month);
    final paidLeave = _paidLeaveForMonth(month);
    final existingRow = _payslipRowFor(month);
    final payslipId = existingRow?.id ?? const Uuid().v4();

    final ok = await LocalToCloud.savePayslip(
      id: payslipId,
      firmId: firmId,
      employeeId: widget.selectedEmp.id,
      monthYear: _monthKey(month),
      salaryAddition: [
        for (final c in _salaryComponents) {'name': c.name, 'amount': c.amount},
        for (final a in activeAdditions)
          {'name': a.name, 'amount': a.amount, 'kind': _kOtherAddition},
      ],
      salaryDeduction: [
        if (pfAmount > 0)
          {
            'name': 'Provident Fund (EPF)',
            'amount': pfAmount,
            'subtitle': '12% employee share of ${_fmt(_pfWageForCalc)} PF wage',
          },
        if (loanAmount > 0)
          {
            'name': 'Loan Recovery (EMI)',
            'amount': loanAmount,
            'subtitle':
                '${_activeLoanCountForMonth(month)} active loan${_activeLoanCountForMonth(month) == 1 ? '' : 's'}',
          },
        if (absenceSummary.deductionEnabled &&
            absenceSummary.absentDates.isNotEmpty)
          {
            'name': 'Absent Deduction',
            'amount': absenceSummary.totalDeduction,
            'absent_days': absenceSummary.absentDates.length,
            'subtitle':
                '${absenceSummary.absentDates.length} absent day${absenceSummary.absentDates.length == 1 ? '' : 's'} · ${_fmt(absenceSummary.deductionPerDay)} per day',
          },
        if (paidLeave != null)
          {
            'name': 'Paid Leave',
            'amount': paidLeave.amount,
            'paid_leave_days': paidLeave.days,
            'subtitle': _paidLeaveSubtitle(month),
          },
        ?_unpaidDaysDeduction(month),
        for (final d in activeDeductions)
          {
            'name': d.name,
            'amount': d.amount,
            'kind': _kOtherDeduction,
            'category': d.category,
            'subtitle': 'Recurring (${d.category})',
          },
      ],
      pfJsonId: _pfSnapshot?.id,
      payslipGeneratedDate: DateTime.now(),
      salaryPaidDate: salaryPaidDate,
    );

    if (!ok) return false;

    final db = AppDatabase.instance;

    // 1. Pause emp_payroll_addition if is_ongoing == false and end_month == payslip generating month
    try {
      final additions =
          await (db.select(db.empPayrollAdditions)..where(
                (t) =>
                    t.firmId.equals(firmId) &
                    t.employeeId.equals(widget.selectedEmp.id) &
                    t.rowDeleted.equals(false) &
                    t.isOngoing.equals(false) &
                    t.status.equals('Active'),
              ))
              .get();

      for (final add in additions) {
        final endM = parseMonthYear(add.endMonth);
        if (endM != null &&
            endM.year == month.year &&
            endM.month == month.month) {
          await LocalToCloud.saveEmpPayrollAddition(
            id: add.id,
            firmId: firmId,
            employeeId: widget.selectedEmp.id,
            name: add.name,
            amount: add.amount,
            category: add.category,
            frequency: add.frequency,
            startMonth: add.startMonth,
            endMonth: add.endMonth,
            isOngoing: false,
            status: 'Paused',
            description: add.description,
          );
        }
      }
    } catch (e) {
      debugPrint(
        'Error pausing emp_payroll_addition on payslip generation: $e',
      );
    }

    // 2. Pause emp_payroll_deduction if is_ongoing == false and end_month == payslip generating month
    try {
      final deductions =
          await (db.select(db.empPayrollDeductions)..where(
                (t) =>
                    t.firmId.equals(firmId) &
                    t.employeeId.equals(widget.selectedEmp.id) &
                    t.rowDeleted.equals(false) &
                    t.isOngoing.equals(false) &
                    t.status.equals('Active'),
              ))
              .get();

      for (final ded in deductions) {
        final endM = parseMonthYear(ded.endMonth);
        if (endM != null &&
            endM.year == month.year &&
            endM.month == month.month) {
          await LocalToCloud.saveEmpPayrollDeduction(
            id: ded.id,
            firmId: firmId,
            employeeId: widget.selectedEmp.id,
            name: ded.name,
            amount: ded.amount,
            category: ded.category,
            frequency: ded.frequency,
            startMonth: ded.startMonth,
            endMonth: ded.endMonth,
            isOngoing: false,
            status: 'Paused',
            description: ded.description,
          );
        }
      }
    } catch (e) {
      debugPrint(
        'Error pausing emp_payroll_deduction on payslip generation: $e',
      );
    }

    // 3. For any active/approved loans of this employee, add monthly statement entry and update balance
    try {
      final activeLoans =
          await (db.select(db.loans)..where(
                (t) =>
                    t.firmId.equals(firmId) &
                    t.employeeId.equals(widget.selectedEmp.id) &
                    t.rowDeleted.equals(false) &
                    (t.status.equals('Active') | t.status.equals('Approved')),
              ))
              .get();

      for (final loan in activeLoans) {
        // Only record a statement instalment when the payslip month falls
        // inside this loan's EMI window (emi_start_month_year →
        // emi_end_month_year, or settled_on when earlier). A payslip for
        // month 8 must not touch a loan whose EMI starts in month 9 — the
        // entry belongs to the month 9 and 10 payslips. This is the same
        // eligibility rule the payslip's deduction amount uses
        // ([_isLoanRecoverableForMonth]), so the recorded statement always
        // matches the EMI actually deducted on the generated payslip.
        if (!_isLoanRecoverableForMonth(loan, month)) continue;

        List<dynamic> statementList = [];
        if (loan.statement != null && loan.statement!.trim().isNotEmpty) {
          try {
            final decoded = jsonDecode(loan.statement!);
            if (decoded is List) statementList = List.from(decoded);
          } catch (_) {}
        }

        final monthYearKey = '${month.year}-${month.month}';
        final alreadyHasEntry = statementList.any((entry) {
          if (entry is Map) {
            final my = entry['month_year']?.toString();
            if (my == monthYearKey) return true;
            final m = entry['month'] ?? entry['date'];
            final parsed = parseMonthYear('$m');
            return parsed != null &&
                parsed.year == month.year &&
                parsed.month == month.month;
          }
          return false;
        });

        final emi =
            loan.emiAmount ??
            ((loan.tenureMonths != null && loan.tenureMonths! > 0)
                ? ((loan.loanAmount ?? 0) / loan.tenureMonths!)
                : 0.0);
        final emiStr = emi % 1 == 0
            ? emi.toInt().toString()
            : emi.toStringAsFixed(2);

        if (!alreadyHasEntry) {
          statementList.add({
            'month_year': monthYearKey,
            'amount': emiStr,
            'month':
                '${month.year}-${month.month.toString().padLeft(2, '0')}-01',
            'is_paid': true,
          });
        }

        final currentBalance = loan.balanceAmount ?? loan.loanAmount ?? 0.0;
        final newBalance = (currentBalance - emi).clamp(0.0, double.infinity);
        final newStatus = newBalance <= 0 ? 'Settled' : loan.status;

        final updateData = {
          'id': loan.id,
          'statement': jsonEncode(statementList),
          'balance_amount': newBalance,
          'status': newStatus,
          if (newBalance <= 0) 'settled_on': _monthKey(month),
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        };

        await LocalToCloud.syncData(
          ops: [
            SyncOp(tableName: 'loan', type: SyncType.update, data: updateData),
          ],
        );
      }
    } catch (e) {
      debugPrint('Error updating loan statements on payslip generation: $e');
    }

    // 4. Add audit log in table `logs`
    try {
      final logId = const Uuid().v4();
      final logData = {
        'id': logId,
        'created_at': DateTime.now().toUtc().toIso8601String(),
        'firm_id': firmId,
        'user_id': Globals.userDetails?.id,
        'action': 'create',
        'table_name': 'payslip_list',
        'row_id': payslipId,
        'description':
            'Generated payslip for ${widget.selectedEmp.name ?? 'employee'} for ${DateFormat('MMMM yyyy').format(month)}',
        'source': 'local',
        'status': 'success',
      };
      await LocalToCloud.syncData(
        ops: [SyncOp(tableName: 'logs', type: SyncType.insert, data: logData)],
      );
    } catch (e) {
      debugPrint('Error recording log on payslip generation: $e');
    }

    // 5. Add notification to the employee addressed by their auth user id
    // (users.user_id), with route_page "my_hr_payslip" — only when the
    // employee is an app user (users.user == true). An employee without a
    // login cannot receive notifications, so no row is written for them.
    //
    // `notifications.send_to` is a Postgres uuid[]; NotificationService
    // matches it against the signed-in user's auth id.
    try {
      // A terminated employee has no login left to notify.
      if (_lastWorkingDay != null) return true;
      bool isUser = widget.selectedEmp.isUser == true;
      String? employeeUserId = widget.selectedEmp.userId;

      // The in-memory AppUser can be stale, so re-read the stored row
      // whenever the user flag is not already confirmed or the auth id is
      // missing.
      if (!isUser || employeeUserId == null || employeeUserId.trim().isEmpty) {
        final empRow = await (db.select(
          db.appUsers,
        )..where((t) => t.id.equals(widget.selectedEmp.id))).getSingleOrNull();
        isUser = isUser || (empRow?.isUser == true);
        employeeUserId ??= empRow?.userId;
      }

      // Recipient = the employee's users.user_id. A flagged user always has
      // one; if the row is inconsistent (user without an auth id) nothing
      // can be delivered, so skip it.
      final recipientId = employeeUserId?.trim();
      if (isUser && recipientId != null && recipientId.isNotEmpty) {
        final notifId = const Uuid().v4();
        final notifData = {
          'id': notifId,
          'created_at': DateTime.now().toUtc().toIso8601String(),
          'title': 'Payslip Generated',
          'text':
              'Your payslip for ${DateFormat('MMMM yyyy').format(month)} has been generated.',
          'route_page': 'my_hr_payslip',
          'with_sound': true,
          // Raw list (NOT jsonEncode) — LocalToCloud stores it as JSON
          // locally and inserts it as a Postgres uuid[] in the cloud, the
          // same proven pattern as the loan decision notification.
          'send_to': [recipientId],
        };
        await LocalToCloud.syncData(
          ops: [
            SyncOp(
              tableName: 'notifications',
              type: SyncType.insert,
              data: notifData,
            ),
          ],
        );
      }
    } catch (e) {
      debugPrint('Error sending notification on payslip generation: $e');
    }

    return true;
  }

  /// Ungenerates the payslip for [month]: asks for confirmation, then
  /// deletes the payslip_list row and reverses what generation did besides
  /// inserting it — recurring additions/deductions paused for ending in this
  /// month are reactivated and the loan statement instalments recorded for
  /// the month are removed (balance restored).
  Future<void> _ungeneratePayslip(DateTime month) async {
    if (!Globals.checkInternetWithToast()) return;
    if (_isSavingPayslip) return;
    final row = _payslipRowFor(month);
    if (row == null) return;

    final confirmed = await ConfirmationDialog.show(
      context: context,
      title: 'Ungenerate Payslip',
      message:
          'Are you sure you want to ungenerate the payslip for ${DateFormat('MMMM yyyy').format(month)}? '
          'The payslip will be deleted and the loan instalments and paused '
          'recurring items recorded with it will be restored.',
      confirmText: 'Ungenerate',
      isDestructive: true,
      icon: Icons.undo_rounded,
      onConfirm: () {},
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _isSavingPayslip = true;
      _savingAction = 'ungenerate';
    });
    try {
      final ok = await _deleteGeneratedPayslip(month, row);
      if (ok && mounted) {
        ToastService.show(
          'Payslip ungenerated for ${DateFormat('MMMM yyyy').format(month)}',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSavingPayslip = false;
          _savingAction = null;
        });
      }
    }
  }

  /// Core write for [_ungeneratePayslip]: deletes the payslip row first (so a
  /// failed cloud write leaves everything untouched), then undoes the side
  /// effects of [_writeGeneratedPayslip].
  Future<bool> _deleteGeneratedPayslip(DateTime month, PayslipList row) async {
    final firmId = Globals.firmDetails?.id ?? Globals.userDetails?.firmId;
    if (firmId == null) return false;
    final empId = widget.selectedEmp.id;

    final ok = await LocalToCloud.deletePayslip(
      id: row.id,
      firmId: firmId,
      monthYear: _monthKey(month),
    );
    if (!ok) return false;

    final db = AppDatabase.instance;

    // 1. Reactivate the emp_payroll_addition rows generation paused
    // (not ongoing, end_month == this month).
    try {
      final additions =
          await (db.select(db.empPayrollAdditions)..where(
                (t) =>
                    t.firmId.equals(firmId) &
                    t.employeeId.equals(empId) &
                    t.rowDeleted.equals(false) &
                    t.isOngoing.equals(false) &
                    t.status.equals('Paused'),
              ))
              .get();
      for (final add in additions) {
        final endM = parseMonthYear(add.endMonth);
        if (endM != null &&
            endM.year == month.year &&
            endM.month == month.month) {
          await LocalToCloud.saveEmpPayrollAddition(
            id: add.id,
            firmId: firmId,
            employeeId: empId,
            name: add.name,
            amount: add.amount,
            category: add.category,
            frequency: add.frequency,
            startMonth: add.startMonth,
            endMonth: add.endMonth,
            isOngoing: false,
            status: 'Active',
            description: add.description,
          );
        }
      }
    } catch (e) {
      debugPrint('Error reactivating emp_payroll_addition on ungenerate: $e');
    }

    // 2. Reactivate the emp_payroll_deduction rows generation paused.
    try {
      final deductions =
          await (db.select(db.empPayrollDeductions)..where(
                (t) =>
                    t.firmId.equals(firmId) &
                    t.employeeId.equals(empId) &
                    t.rowDeleted.equals(false) &
                    t.isOngoing.equals(false) &
                    t.status.equals('Paused'),
              ))
              .get();
      for (final ded in deductions) {
        final endM = parseMonthYear(ded.endMonth);
        if (endM != null &&
            endM.year == month.year &&
            endM.month == month.month) {
          await LocalToCloud.saveEmpPayrollDeduction(
            id: ded.id,
            firmId: firmId,
            employeeId: empId,
            name: ded.name,
            amount: ded.amount,
            category: ded.category,
            frequency: ded.frequency,
            startMonth: ded.startMonth,
            endMonth: ded.endMonth,
            isOngoing: false,
            status: 'Active',
            description: ded.description,
          );
        }
      }
    } catch (e) {
      debugPrint('Error reactivating emp_payroll_deduction on ungenerate: $e');
    }

    // 3. Remove this month's loan statement entry, give the EMI back to the
    // balance and reopen loans this payslip settled.
    try {
      final loans =
          await (db.select(db.loans)..where(
                (t) =>
                    t.firmId.equals(firmId) &
                    t.employeeId.equals(empId) &
                    t.rowDeleted.equals(false) &
                    (t.status.equals('Active') |
                        t.status.equals('Approved') |
                        t.status.equals('Settled')),
              ))
              .get();

      for (final loan in loans) {
        if (loan.statement == null || loan.statement!.trim().isEmpty) continue;
        List<dynamic> statementList = [];
        try {
          final decoded = jsonDecode(loan.statement!);
          if (decoded is List) statementList = List.from(decoded);
        } catch (_) {
          continue;
        }

        final monthYearKey = '${month.year}-${month.month}';
        final remaining = statementList.where((entry) {
          if (entry is! Map) return true;
          if (entry['month_year']?.toString() == monthYearKey) return false;
          final parsed = parseMonthYear('${entry['month'] ?? entry['date']}');
          return !(parsed != null &&
              parsed.year == month.year &&
              parsed.month == month.month);
        }).toList();
        if (remaining.length == statementList.length) continue;

        final emi =
            loan.emiAmount ??
            ((loan.tenureMonths != null && loan.tenureMonths! > 0)
                ? ((loan.loanAmount ?? 0) / loan.tenureMonths!)
                : 0.0);
        final currentBalance = loan.balanceAmount ?? 0.0;
        final restored = loan.loanAmount == null
            ? currentBalance + emi
            : (currentBalance + emi).clamp(0.0, loan.loanAmount!);
        final settledByThisMonth =
            loan.status == 'Settled' && loan.settledOn == _monthKey(month);

        await LocalToCloud.syncData(
          ops: [
            SyncOp(
              tableName: 'loan',
              type: SyncType.update,
              data: {
                'id': loan.id,
                'statement': jsonEncode(remaining),
                'balance_amount': restored,
                if (settledByThisMonth) 'status': 'Active',
                if (settledByThisMonth) 'settled_on': null,
                'updated_at': DateTime.now().toUtc().toIso8601String(),
              },
            ),
          ],
        );
      }
    } catch (e) {
      debugPrint('Error restoring loan statements on ungenerate: $e');
    }

    return true;
  }

  /// Builds the payslip PDF bytes for [month] through the shared
  /// [buildPayslipPdfBytes] generator in `payslip_pdf_generator.dart`, which
  /// owns the full payslip layout.
  Future<Uint8List> _buildPayslipPdfBytes(DateTime month, _PayslipData data) {
    return buildPayslipPdfBytes(
      month: month,
      employee: widget.selectedEmp,
      payoutDetails: _payoutDetails,
      additions: [
        for (final item in data.additions)
          (name: item.name, amount: item.amount),
      ],
      deductions: [
        for (final item in data.deductions)
          (name: item.name, amount: item.amount),
      ],
      generatedOn: data.generatedOn,
      paidOn: data.paidOn,
      pfConfig: _pfConfig,
      payrollConfig: _payrollConfig,
    );
  }

  /// Generates the payslip PDF and opens it in the in-app PDF viewer
  /// ([PdfViewerWidget]), from where it can be downloaded or printed.
  Future<void> _openPayslipPdf(DateTime month, _PayslipData data) async {
    // Delivery action — like generation it stops here, with an explanatory
    // toast, while the device is offline.
    if (!Globals.checkInternetWithToast()) return;
    if (_isSavingPayslip) return;
    setState(() {
      _isSavingPayslip = true;
      _savingAction = 'pdf';
    });
    try {
      final bytes = await _buildPayslipPdfBytes(month, data);
      if (!mounted) return;
      final employeePart = (widget.selectedEmp.name ?? 'employee').replaceAll(
        RegExp(r'\s+'),
        '_',
      );
      showDialog(
        context: context,
        builder: (context) => PdfViewerWidget(
          pdfBytes: bytes,
          title: 'Payslip - ${DateFormat('MMMM yyyy').format(month)}',
          downloadFileName: 'payslip_${_monthKey(month)}_$employeePart.pdf',
        ),
      );
    } catch (e) {
      debugPrint('Error generating payslip PDF: $e');
      if (mounted) {
        ToastService.show(
          'Unable to generate the payslip PDF',
          type: ToastType.error,
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSavingPayslip = false;
          _savingAction = null;
        });
      }
    }
  }

  /// Opens the [SendPayslipViaEmailComp] dialog with the generated payslip
  /// PDF attached so it can be emailed to the employee.
  Future<void> _emailPayslip(DateTime month, _PayslipData data) async {
    // Delivery action — like generation it stops here, with an explanatory
    // toast, while the device is offline.
    if (!Globals.checkInternetWithToast()) return;
    if (_isSavingPayslip) return;
    setState(() {
      _isSavingPayslip = true;
      _savingAction = 'email';
    });
    late final Uint8List bytes;
    try {
      bytes = await _buildPayslipPdfBytes(month, data);
    } catch (e) {
      debugPrint('Error preparing payslip email: $e');
      if (mounted) {
        ToastService.show(
          'Unable to prepare the payslip email',
          type: ToastType.error,
        );
      }
      return;
    } finally {
      if (mounted) {
        setState(() {
          _isSavingPayslip = false;
          _savingAction = null;
        });
      }
    }

    if (!mounted) return;
    await SendPayslipViaEmailComp.show(
      context: context,
      employee: widget.selectedEmp,
      month: month,
      netPay: _currency.format(data.netPay),
      pdfBytes: bytes,
    );
  }

  /// Action row of the expanded payslip tile. Generate Payslip appears for
  /// every month without a generated payslip — actionable for closed
  /// periods (it opens the salary payment date dialog), muted with an
  /// explanatory toast while the period runs. Email and PDF appear
  /// for every generated payslip.
  Widget _buildPayslipActions(
    BuildContext context,
    DateTime month,
    _PayslipData data,
  ) {
    final canGenerate = _canGeneratePayslip(month);
    final showGenerate = _showGenerateButton(month);
    final canShare = _canSharePayslip(data);
    if (!showGenerate && !canShare) {
      return const SizedBox.shrink();
    }
    final colorScheme = Theme.of(context).colorScheme;

    Widget actionButton({
      required String label,
      required IconData icon,
      required bool busy,
      required Color color,
      required VoidCallback onPressed,
      bool filled = true,
      bool muted = false,
    }) {
      final resolvedForeground = muted
          ? colorScheme.onSurface.withValues(alpha: 0.45)
          : (filled
                ? (color == colorScheme.primary
                      ? colorScheme.onPrimary
                      : (ThemeData.estimateBrightnessForColor(color) ==
                                Brightness.dark
                            ? Colors.white
                            : const Color(0xFF1A1A1A)))
                : color);

      final iconWidget = Padding(
        padding: const EdgeInsets.all(4),
        child: busy
            ? SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation<Color>(resolvedForeground),
                ),
              )
            : Icon(icon, size: 16, color: resolvedForeground),
      );
      // Plain Text — the `.icon` constructors already wrap the label in their
      // own internal Flexible, so passing a Flexible here would nest two
      // ParentDataWidgets on the same RenderObject ("Incorrect use of
      // ParentDataWidget" on mount).
      final labelWidget = Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: resolvedForeground,
        ),
      );
      final padding = const EdgeInsets.symmetric(vertical: 12, horizontal: 16);
      final shape = RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
      );

      if (muted) {
        // Disabled look — still tappable so the toast can explain why.
        return Expanded(
          child: FilledButton.icon(
            onPressed: _isSavingPayslip ? null : onPressed,
            style:
                FilledButton.styleFrom(
                  backgroundColor: colorScheme.surfaceContainerHighest
                      .withValues(alpha: 0.55),
                  foregroundColor: resolvedForeground,
                  padding: padding,
                  shape: shape,
                ).copyWith(
                  mouseCursor: const WidgetStatePropertyAll(
                    SystemMouseCursors.click,
                  ),
                ),
            icon: iconWidget,
            label: labelWidget,
          ),
        );
      }

      return Expanded(
        child: filled
            ? FilledButton.icon(
                onPressed: _isSavingPayslip ? null : onPressed,
                style:
                    FilledButton.styleFrom(
                      backgroundColor: color,
                      foregroundColor: resolvedForeground,
                      padding: padding,
                      shape: shape,
                    ).copyWith(
                      mouseCursor: const WidgetStatePropertyAll(
                        SystemMouseCursors.click,
                      ),
                    ),
                icon: iconWidget,
                label: labelWidget,
              )
            : OutlinedButton.icon(
                onPressed: _isSavingPayslip ? null : onPressed,
                style:
                    OutlinedButton.styleFrom(
                      foregroundColor: resolvedForeground,
                      backgroundColor: color.withValues(alpha: 0.08),
                      side: BorderSide(color: color.withValues(alpha: 0.45)),
                      padding: padding,
                      shape: shape,
                    ).copyWith(
                      mouseCursor: const WidgetStatePropertyAll(
                        SystemMouseCursors.click,
                      ),
                    ),
                icon: iconWidget,
                label: labelWidget,
              ),
      );
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final emailColor = isDark ? Colors.blue.shade300 : Colors.blue.shade700;
    final pdfColor = isDark ? Colors.red.shade300 : Colors.red.shade700;
    final ungenerateColor = isDark
        ? Colors.orange.shade300
        : Colors.orange.shade800;

    final buttons = <Widget>[
      if (showGenerate)
        actionButton(
          label: 'Generate Payslip',
          icon: Icons.fact_check_outlined,
          busy: _isSavingPayslip && _savingAction == 'generate',
          color: colorScheme.primary,
          muted: !canGenerate,
          onPressed: canGenerate
              ? () => _generatePayslip(month)
              : () {
                  if (mounted) {
                    ToastService.show(
                      'Payslip cannot be generated during an ongoing period',
                      type: ToastType.error,
                    );
                  }
                },
        ),
      if (canShare)
        actionButton(
          label: 'Email',
          icon: Icons.mail_outline_rounded,
          busy: _isSavingPayslip && _savingAction == 'email',
          color: emailColor,
          filled: false,
          onPressed: () => _emailPayslip(month, data),
        ),
      if (canShare)
        actionButton(
          label: 'PDF',
          icon: Icons.picture_as_pdf_outlined,
          busy: _isSavingPayslip && _savingAction == 'pdf',
          color: pdfColor,
          filled: false,
          onPressed: () => _openPayslipPdf(month, data),
        ),
      if (canShare && _canUpdatePayroll)
        actionButton(
          label: 'Ungenerate',
          icon: Icons.undo_rounded,
          busy: _isSavingPayslip && _savingAction == 'ungenerate',
          color: ungenerateColor,
          filled: false,
          onPressed: () => _ungeneratePayslip(month),
        ),
    ];

    return Row(
      children: [
        for (var i = 0; i < buttons.length; i++) ...[
          if (i > 0) const SizedBox(width: 10),
          buttons[i],
        ],
      ],
    );
  }

  Widget _buildPayslipsTab(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    // The month list comes from payslip_list plus the running month, but
    // only once the employee has a salary structure — otherwise an empty
    // state explains what is missing.
    if (!_hasSalaryStructure) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: _payslipsEmptyState(context),
      );
    }

    final months = _payslipMonths();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The financial year selector lives in the tab bar row above, so
          // the month list starts this tab's content directly.
          if (months.isEmpty)
            Container(
              padding: const EdgeInsets.all(32),
              decoration: BoxDecoration(
                color: colorScheme.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: colorScheme.outline.withValues(alpha: 0.15),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.receipt_long_outlined,
                    size: 36,
                    color: colorScheme.onSurface.withValues(alpha: 0.3),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'No payroll months yet for ${_fyLabel(_selectedFyStartYear)}',
                    style: textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                ],
              ),
            )
          else
            ...months.map((month) => _buildPayslipMonthTile(context, month)),
        ],
      ),
    );
  }

  /// Empty state for the Payslips tab while the employee has no salary
  /// structure configured.
  Widget _payslipsEmptyState(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 24),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.dividerColor.withValues(alpha: 0.6)),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: colorScheme.primary.withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.receipt_long_outlined,
                size: 38,
                color: colorScheme.primary,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              "This employee's salary has not been set yet",
              style: textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Add a salary structure to start generating monthly payslips.',
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.6),
              ),
            ),
            if (_canUpdatePayroll) ...[
              const SizedBox(height: 20),
              ElevatedButton.icon(
                onPressed: () => _openSalaryEditor(context),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Add Salary and Payout'),
                style:
                    ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ).copyWith(
                      mouseCursor: const WidgetStatePropertyAll(
                        SystemMouseCursors.click,
                      ),
                    ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Financial year picker built on the shared
  /// [CustomDropdown]. Preselected to the current FY; offers the current
  /// FY and every FY with persisted payslips. Rendered at the right end of
  /// the tab bar row (see [_buildTabBarRow]) while the Payslips tab is
  /// selected.
  Widget _buildFyDropdown({double width = 180}) {
    return SizedBox(
      width: width,
      child: CustomDropdown<int>(
        value: _selectedFyStartYear,
        hintText: 'Select FY',
        validate: false,
        menuMaxHeight: 240,
        items: [
          for (final fy in _fyOptions)
            DropdownMenuItem<int>(value: fy, child: Text(_fyLabel(fy))),
        ],
        onChanged: (fy) {
          if (fy != null) _onFyChanged(fy);
        },
      ),
    );
  }

  /// One month row of the Payslips accordion. Collapsed it shows the month
  /// plus status tags (period ended / in progress, payslip generated /
  /// not); expanded it reveals the full salary breakup for that month.
  Widget _buildPayslipMonthTile(BuildContext context, DateTime month) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final key = _monthKey(month);
    final expanded = _expandedMonthKey == key;
    final periodEnded = _isPeriodEnded(month);
    final payslipGenerated = _isPayslipGenerated(month);
    final terminatedMidway = _isTerminationMonth(month);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        // Theme Divider color at 60% — identical in expanded and collapsed.
        border: Border.all(color: theme.dividerColor.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            mouseCursor: SystemMouseCursors.click,
            onTap: () =>
                setState(() => _expandedMonthKey = expanded ? null : key),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: colorScheme.primary.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      Icons.calendar_month_outlined,
                      size: 18,
                      color: colorScheme.primary,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          DateFormat('MMMM yyyy').format(month),
                          style: textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: colorScheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            _statusTag(
                              context,
                              periodEnded
                                  ? 'Period Ended'
                                  : 'Period In Progress',
                              periodEnded ? Colors.blueGrey : Colors.orange,
                            ),
                            _statusTag(
                              context,
                              payslipGenerated
                                  ? 'Payslip Generated'
                                  : 'Payslip Not Generated',
                              payslipGenerated ? Colors.green : Colors.grey,
                            ),
                            // The month the employee was terminated in: shown
                            // whether or not the payslip was generated, and
                            // marked Settled once it has been.
                            if (terminatedMidway)
                              _statusTag(
                                context,
                                'Terminated Midway',
                                Colors.red,
                              ),
                            if (terminatedMidway && payslipGenerated)
                              _statusTag(context, 'Settled', Colors.teal),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  AnimatedRotation(
                    turns: expanded ? 0.5 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      color: colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 200),
            sizeCurve: Curves.easeInOut,
            crossFadeState: expanded
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            firstChild: const SizedBox(width: double.infinity),
            secondChild: _buildPayslipMonthDetails(context, month),
          ),
        ],
      ),
    );
  }

  /// Expanded body of a Payslips month tile: divided into clear sections:
  /// 0. Running period notice (if still active)
  /// 1. Payment status tags (Paid / Unpaid + paid date) — only after the
  ///    payslip has been generated
  /// 2. Period & Generation Metadata bar
  /// 3. KPI Summary bar (Gross, Deductions, Net)
  /// 4. Earnings vs Deductions dual cards (side-by-side on wide screens)
  /// 5. Net Take-Home Salary card
  /// 6. Action buttons (Generate Payslip with salary payment date dialog /
  ///    Email / PDF)
  Widget _buildPayslipMonthDetails(BuildContext context, DateTime month) {
    final theme = Theme.of(context);
    final periodEnd = DateTime(month.year, month.month + 1, 0);
    final periodEnded = _isPeriodEnded(month);
    final data = _payslipDataFor(month);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Divider(height: 1, color: theme.dividerColor),
        Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── 0. Running Period Alert (if still active) ──
              if (!periodEnded) ...[
                _buildPayslipPeriodNotice(context, month),
                const SizedBox(height: 12),
              ],

              // ── 1. Payment Status Tags (only after generation) ──
              if (data.isPersisted && data.generatedOn != null) ...[
                _buildPaymentStatusTags(context, data),
                const SizedBox(height: 12),
              ],

              // ── 2. Metadata Bar ──
              _buildPayslipMetaBar(context, month, periodEnd, data),
              const SizedBox(height: 12),

              // ── 3. KPI Summary Bar ──
              _buildPayslipKpis(context, data),
              const SizedBox(height: 12),

              // ── 4. Earnings & Deductions Sections ──
              LayoutBuilder(
                builder: (context, constraints) {
                  final isWide = constraints.maxWidth > 580;
                  final earningsCard = _buildPayslipEarningsSection(
                    context,
                    data,
                  );
                  final deductionsCard = _buildPayslipDeductionsSection(
                    context,
                    month,
                    data,
                  );

                  if (isWide) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: earningsCard),
                        const SizedBox(width: 12),
                        Expanded(child: deductionsCard),
                      ],
                    );
                  } else {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        earningsCard,
                        const SizedBox(height: 12),
                        deductionsCard,
                      ],
                    );
                  }
                },
              ),
              const SizedBox(height: 12),

              // ── 5. Net Pay Card ──
              _buildPayslipNetPayCard(context, data),

              // ── 6. Actions (Generate / Email / PDF) ──
              if (_showGenerateButton(month) || _canSharePayslip(data)) ...[
                const SizedBox(height: 12),
                _buildPayslipActions(context, month, data),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// Paid / Unpaid status tags for the expanded tile, shown once the
  /// payslip has been generated (payslip_generated_date set). Paid shows
  /// the salary paid date next to a green tag; until then an orange
  /// Unpaid tag is shown. Reuses the collapsed tile's [_statusTag] chip.
  Widget _buildPaymentStatusTags(BuildContext context, _PayslipData data) {
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    final paidOn = data.paidOn;

    return Wrap(
      spacing: 10,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (paidOn != null) ...[
          _statusTag(context, 'Paid', Colors.green),
          Text(
            'Salary paid on ${DateFormat('dd MMM yyyy').format(paidOn)}',
            style: textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: Colors.green.shade700,
            ),
          ),
        ] else
          _statusTag(context, 'Unpaid', Colors.orange),
      ],
    );
  }

  Widget _buildPayslipMetaBar(
    BuildContext context,
    DateTime month,
    DateTime periodEnd,
    _PayslipData data,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: theme.dividerColor.withValues(alpha: 0.6)),
      ),
      child: Wrap(
        spacing: 16,
        runSpacing: 8,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _buildMetaChip(
            context,
            icon: Icons.calendar_today_outlined,
            label: 'Payroll Period',
            value:
                '${DateFormat('dd MMM').format(month)} – ${DateFormat('dd MMM yyyy').format(periodEnd)}',
          ),
          _buildMetaChip(
            context,
            icon: _isBankPayout
                ? Icons.account_balance_outlined
                : Icons.payments_outlined,
            label: 'Payout Mode',
            value: _isBankPayout ? 'Bank Transfer' : 'Cash',
          ),
          // "Generated On" shows once the payslip exists — payslips are
          // generated on demand from the expanded tile, so there is no
          // scheduled generation date to look forward to.
          if (data.generatedOn != null)
            _buildMetaChip(
              context,
              icon: Icons.verified_outlined,
              label: 'Generated On',
              value: DateFormat('dd MMM yyyy').format(data.generatedOn!),
            ),
          if (data.paidOn != null)
            _buildMetaChip(
              context,
              icon: Icons.task_alt_outlined,
              label: 'Salary Paid On',
              value: DateFormat('dd MMM yyyy').format(data.paidOn!),
              valueColor: Colors.green.shade700,
            ),
        ],
      ),
    );
  }

  Widget _buildMetaChip(
    BuildContext context, {
    required IconData icon,
    required String label,
    required String value,
    Color? valueColor,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          icon,
          size: 16,
          color: colorScheme.primary.withValues(alpha: 0.75),
        ),
        const SizedBox(width: 8),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: textTheme.labelSmall?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.55),
                fontSize: 10,
              ),
            ),
            const SizedBox(height: 1),
            Text(
              value,
              style: textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: valueColor ?? colorScheme.onSurface,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildPayslipKpis(BuildContext context, _PayslipData data) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final totalDeductions = data.totalDeductions;
    final netPay = data.netPay;

    Widget kpiBox({
      required String label,
      required String value,
      required Color color,
      Color? background,
      bool isHighlight = false,
    }) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: background ?? color.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isHighlight
                ? color.withValues(alpha: 0.35)
                : theme.dividerColor.withValues(alpha: 0.6),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.labelSmall?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.6),
                fontWeight: FontWeight.w500,
                fontSize: 10.5,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: color,
              ),
            ),
          ],
        ),
      );
    }

    return Row(
      children: [
        Expanded(
          child: kpiBox(
            label: 'Gross Earnings',
            value: _fmt(data.gross),
            color: Colors.green.shade700,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: kpiBox(
            label: 'Total Deductions',
            value: '- ${_fmt(totalDeductions)}',
            color: colorScheme.error,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: kpiBox(
            label: 'Net Take-Home',
            value: _fmt(netPay),
            color: Colors.green.shade700,
            background: Colors.green.withValues(alpha: 0.08),
            isHighlight: true,
          ),
        ),
      ],
    );
  }

  Widget _buildPayslipEarningsSection(BuildContext context, _PayslipData data) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    // Standard salary components first, then the recurring "Other
    // Additions" group under its own labelled divider.
    final (baseAdditions, otherAdditions) = _splitOtherItems(
      data.additions,
      isAddition: true,
    );
    String pctOfGross(double amount) => data.gross > 0
        ? ((amount / data.gross) * 100).toStringAsFixed(1)
        : '0.0';

    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: theme.dividerColor.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.green.withValues(alpha: 0.07),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(9),
              ),
              border: Border(
                bottom: BorderSide(
                  color: theme.dividerColor.withValues(alpha: 0.6),
                ),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.add_chart_rounded,
                  size: 16,
                  color: Colors.green.shade700,
                ),
                const SizedBox(width: 8),
                Text(
                  'Earnings Breakup',
                  style: textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Column(
              children: [
                if (data.additions.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Center(
                      child: Text(
                        data.isPersisted
                            ? 'No earnings recorded on this payslip'
                            : 'No salary structure configured yet',
                        style: textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurface.withValues(alpha: 0.5),
                        ),
                      ),
                    ),
                  )
                else ...[
                  for (final item in baseAdditions)
                    _payslipAmountRow(
                      context,
                      name: item.name,
                      subtitle: '${pctOfGross(item.amount)}% of gross',
                      amount: item.amount,
                    ),
                  if (otherAdditions.isNotEmpty) ...[
                    _otherItemsDivider(context, 'Other Additions'),
                    for (final item in otherAdditions)
                      _payslipAmountRow(
                        context,
                        name: item.name,
                        subtitle: '${pctOfGross(item.amount)}% of gross',
                        amount: item.amount,
                      ),
                  ],
                ],
                Divider(height: 16, color: theme.dividerColor),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Total Gross Earnings',
                        style: textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: colorScheme.onSurface,
                        ),
                      ),
                    ),
                    Text(
                      _fmt(data.gross),
                      style: textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: Colors.green.shade700,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPayslipDeductionsSection(
    BuildContext context,
    DateTime month,
    _PayslipData data,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final totalDeductions = data.totalDeductions;

    // Persisted payslips render the deductions stored on the row; the
    // running month computes them live. PF is listed only while the firm
    // has PF enabled and the employee is enrolled, and loan recovery only
    // while a recovery is due — otherwise the entry is omitted entirely.
    // The recurring "Other Deductions" group is rendered under its own
    // labelled divider.
    final (base, other) = _splitOtherItems(data.deductions, isAddition: false);
    final standardDeductions = [
      for (final d in base)
        (d.name, d.amount, _resolveDeductionSubtitle(month, d)),
    ];
    final otherDeductions = [
      for (final d in other)
        (d.name, d.amount, _resolveDeductionSubtitle(month, d)),
    ];

    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: theme.dividerColor.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: colorScheme.error.withValues(alpha: 0.07),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(9),
              ),
              border: Border(
                bottom: BorderSide(
                  color: theme.dividerColor.withValues(alpha: 0.6),
                ),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.remove_circle_outline_rounded,
                  size: 16,
                  color: colorScheme.error,
                ),
                const SizedBox(width: 8),
                Text(
                  'Deductions Breakup',
                  style: textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Column(
              children: [
                if (standardDeductions.isEmpty && otherDeductions.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Center(
                      child: Text(
                        data.isPersisted
                            ? 'No deductions recorded on this payslip'
                            : 'No deductions apply this month',
                        style: textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurface.withValues(alpha: 0.5),
                        ),
                      ),
                    ),
                  )
                else ...[
                  for (final item in standardDeductions)
                    _payslipAmountRow(
                      context,
                      name: item.$1,
                      subtitle: item.$3,
                      amount: item.$2,
                    ),
                  if (otherDeductions.isNotEmpty) ...[
                    _otherItemsDivider(context, 'Other Deductions'),
                    for (final item in otherDeductions)
                      _payslipAmountRow(
                        context,
                        name: item.$1,
                        subtitle: item.$3,
                        amount: item.$2,
                      ),
                  ],
                ],
                Divider(height: 16, color: theme.dividerColor),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Total Deductions',
                        style: textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: colorScheme.onSurface,
                        ),
                      ),
                    ),
                    Text(
                      '- ${_fmt(totalDeductions)}',
                      style: textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.error,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPayslipNetPayCard(BuildContext context, _PayslipData data) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final totalDeductions = data.totalDeductions;
    final netPay = data.netPay;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.green.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.green.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.green.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.account_balance_wallet_outlined,
              color: Colors.green.shade700,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Net Take-Home Salary',
                  style: textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Gross (${_fmt(data.gross)}) – Deductions (${_fmt(totalDeductions)})',
                  style: textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurface.withValues(alpha: 0.6),
                    fontSize: 10.5,
                  ),
                ),
              ],
            ),
          ),
          Text(
            _fmt(netPay),
            style: textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
              color: Colors.green.shade700,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPayslipPeriodNotice(BuildContext context, DateTime month) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: Colors.orange.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.orange.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline, size: 16, color: Colors.orange.shade700),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'This payroll period is currently active. Final figures will be locked once the monthly cycle concludes.',
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.75),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Small rounded status chip used on the collapsed month tiles.
  Widget _statusTag(BuildContext context, String label, MaterialColor color) {
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: color.shade600,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: color.shade700,
            ),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────
  // 2. Salary and Account Details Tab
  // ─────────────────────────────────────────────────────────
  Widget _buildSalaryAndAccountTab(BuildContext context) {
    final annualCtc = _totalEarnings * 12;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ── 1. Top KPI Summary ──
          Row(
            children: [
              Expanded(
                child: _buildKpiCard(
                  context,
                  label: 'Annual CTC',
                  value: _fmt(annualCtc),
                  color: Colors.blue.shade600,
                  icon: Icons.work_outline_rounded,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildKpiCard(
                  context,
                  label: 'Monthly Gross',
                  value: _fmt(_totalEarnings),
                  color: Colors.green.shade600,
                  icon: Icons.trending_up_rounded,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          if (!_hasSalaryStructure)
            _addSalaryAndPayoutEmptyState(context)
          else ...[
            // ── 2. Salary Structure & Earnings Breakup Card ──
            _buildSalaryStructureCard(context, annualCtc),
            const SizedBox(height: 16),

            // ── 3. Payout & Disbursement Configuration Card ──
            _buildPayoutConfigCard(context),
          ],
        ],
      ),
    );
  }

  Widget _buildSalaryStructureCard(BuildContext context, double annualCtc) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.dividerColor.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Card Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(11),
              ),
              border: Border(
                bottom: BorderSide(
                  color: theme.dividerColor.withValues(alpha: 0.6),
                ),
              ),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isCompact = constraints.maxWidth < 580;

                final titleRow = Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: colorScheme.primary.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        Icons.table_chart_outlined,
                        size: 18,
                        color: colorScheme.primary,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Salary Structure & Earnings Breakup',
                            style: textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: colorScheme.onSurface,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${_salaryComponents.length} component${_salaryComponents.length == 1 ? '' : 's'} configured',
                            style: textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurface.withValues(
                                alpha: 0.6,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );

                final isDark = theme.brightness == Brightness.dark;
                final historyColor = isDark
                    ? Colors.deepPurple.shade300
                    : Colors.deepPurple.shade700;
                final editColor = isDark
                    ? Colors.blue.shade300
                    : Colors.blue.shade700;

                final actionButtons = <Widget>[
                  if (_hasSalaryHistory)
                    OutlinedButton.icon(
                      onPressed: () => showSalaryHistoryView(
                        context,
                        employeeId: widget.selectedEmp.id,
                        employeeName: widget.selectedEmp.name ?? 'Employee',
                      ),
                      icon: Icon(
                        Icons.history_rounded,
                        size: 15,
                        color: historyColor,
                      ),
                      label: Text(
                        'Salary History',
                        style: TextStyle(
                          color: historyColor,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      style:
                          OutlinedButton.styleFrom(
                            foregroundColor: historyColor,
                            backgroundColor: historyColor.withValues(
                              alpha: 0.08,
                            ),
                            side: BorderSide(
                              color: historyColor.withValues(alpha: 0.45),
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ).copyWith(
                            mouseCursor: const WidgetStatePropertyAll(
                              SystemMouseCursors.click,
                            ),
                          ),
                    ),
                  if (_canUpdatePayroll)
                    OutlinedButton.icon(
                      onPressed: () => _openSalaryEditor(
                        context,
                        section: SalaryPayoutSection.salary,
                      ),
                      icon: Icon(
                        Icons.edit_outlined,
                        size: 15,
                        color: editColor,
                      ),
                      label: Text(
                        'Edit Structure',
                        style: TextStyle(
                          color: editColor,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      style:
                          OutlinedButton.styleFrom(
                            foregroundColor: editColor,
                            backgroundColor: editColor.withValues(alpha: 0.08),
                            side: BorderSide(
                              color: editColor.withValues(alpha: 0.45),
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ).copyWith(
                            mouseCursor: const WidgetStatePropertyAll(
                              SystemMouseCursors.click,
                            ),
                          ),
                    ),
                ];

                if (actionButtons.isEmpty) {
                  return titleRow;
                }

                if (isCompact) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      titleRow,
                      const SizedBox(height: 12),
                      Align(
                        alignment: Alignment.centerRight,
                        child: Wrap(
                          alignment: WrapAlignment.end,
                          spacing: 8,
                          runSpacing: 8,
                          children: actionButtons,
                        ),
                      ),
                    ],
                  );
                }

                return Row(
                  children: [
                    Expanded(child: titleRow),
                    const SizedBox(width: 12),
                    for (var i = 0; i < actionButtons.length; i++) ...[
                      if (i > 0) const SizedBox(width: 8),
                      actionButtons[i],
                    ],
                  ],
                );
              },
            ),
          ),

          // Table Header
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
            child: Row(
              children: [
                Expanded(
                  flex: 5,
                  child: Text(
                    'COMPONENT',
                    style: textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.6,
                      color: colorScheme.onSurface.withValues(alpha: 0.5),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '% OF GROSS',
                      style: textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.6,
                        color: colorScheme.onSurface.withValues(alpha: 0.5),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 3,
                  child: Text(
                    'MONTHLY',
                    textAlign: TextAlign.end,
                    style: textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.6,
                      color: colorScheme.onSurface.withValues(alpha: 0.5),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 4,
                  child: Text(
                    'ANNUAL',
                    textAlign: TextAlign.end,
                    style: textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.6,
                      color: colorScheme.onSurface.withValues(alpha: 0.5),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 12, color: theme.dividerColor.withValues(alpha: 0.4)),

          // Component Rows
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              children: [
                ..._salaryComponents.map((item) {
                  final pct = _totalEarnings > 0
                      ? ((item.amount / _totalEarnings) * 100).toStringAsFixed(
                          1,
                        )
                      : '0.0';
                  final isBasic = item.name.toLowerCase().contains('basic');

                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        Expanded(
                          flex: 5,
                          child: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  item.name,
                                  style: textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: colorScheme.onSurface,
                                  ),
                                ),
                              ),
                              if (isBasic) ...[
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.blue.withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(
                                      color: Colors.blue.withValues(
                                        alpha: 0.25,
                                      ),
                                    ),
                                  ),
                                  child: Text(
                                    'Base',
                                    style: textTheme.labelSmall?.copyWith(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.blue.shade700,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: Text(
                            '$pct%',
                            style: textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurface.withValues(
                                alpha: 0.6,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 3,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerRight,
                            child: Text(
                              _fmt(item.amount),
                              textAlign: TextAlign.end,
                              style: textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: colorScheme.onSurface,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 4,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerRight,
                            child: Text(
                              _fmt(item.amount * 12),
                              textAlign: TextAlign.end,
                              style: textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurface.withValues(
                                  alpha: 0.65,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              ],
            ),
          ),
          Divider(height: 12, color: theme.dividerColor),

          // Total Gross Row
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: Colors.green.withValues(alpha: 0.05),
              borderRadius: const BorderRadius.vertical(
                bottom: Radius.circular(11),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  flex: 5,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Total Gross Salary',
                        style: textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: colorScheme.onSurface,
                        ),
                      ),
                      Text(
                        '100% of employee earnings',
                        style: textTheme.labelSmall?.copyWith(
                          color: colorScheme.onSurface.withValues(alpha: 0.5),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: Text(
                    '100.0%',
                    style: textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: Colors.green.shade700,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 3,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(
                      _fmt(_totalEarnings),
                      textAlign: TextAlign.end,
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: Colors.green.shade700,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 4,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(
                      _fmt(annualCtc),
                      textAlign: TextAlign.end,
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.onSurface.withValues(alpha: 0.85),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPayoutConfigCard(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.dividerColor.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(11),
              ),
              border: Border(
                bottom: BorderSide(
                  color: theme.dividerColor.withValues(alpha: 0.6),
                ),
              ),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isCompact = constraints.maxWidth < 460;

                final titleRow = Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: (_isBankPayout ? Colors.blue : Colors.green)
                            .withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        _isBankPayout
                            ? Icons.account_balance_outlined
                            : Icons.payments_outlined,
                        size: 18,
                        color: _isBankPayout
                            ? Colors.blue.shade700
                            : Colors.green.shade700,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Payout & Disbursement',
                            style: textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: colorScheme.onSurface,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _isBankPayout
                                ? 'Direct Bank Account Transfer'
                                : 'Direct Cash Disbursement',
                            style: textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurface.withValues(
                                alpha: 0.6,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );

                if (!_canUpdatePayroll) {
                  return titleRow;
                }

                final isDark = theme.brightness == Brightness.dark;
                final editColor = isDark
                    ? Colors.blue.shade300
                    : Colors.blue.shade700;

                final editButton = OutlinedButton.icon(
                  onPressed: () => _openSalaryEditor(
                    context,
                    section: SalaryPayoutSection.payout,
                  ),
                  icon: Icon(Icons.edit_outlined, size: 15, color: editColor),
                  label: Text(
                    'Edit Payout',
                    style: TextStyle(
                      color: editColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  style:
                      OutlinedButton.styleFrom(
                        foregroundColor: editColor,
                        backgroundColor: editColor.withValues(alpha: 0.08),
                        side: BorderSide(
                          color: editColor.withValues(alpha: 0.45),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ).copyWith(
                        mouseCursor: const WidgetStatePropertyAll(
                          SystemMouseCursors.click,
                        ),
                      ),
                );

                if (isCompact) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      titleRow,
                      const SizedBox(height: 10),
                      Align(
                        alignment: Alignment.centerRight,
                        child: editButton,
                      ),
                    ],
                  );
                }

                return Row(
                  children: [
                    Expanded(child: titleRow),
                    const SizedBox(width: 12),
                    editButton,
                  ],
                );
              },
            ),
          ),

          // Body
          Padding(
            padding: const EdgeInsets.all(16),
            child: _isBankPayout
                ? (_hasBankDetails
                      ? _buildBankDetailsGrid(context)
                      : _buildMissingBankAlert(context))
                : _buildCashPayoutBanner(context),
          ),
        ],
      ),
    );
  }

  Widget _buildBankDetailsGrid(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    Widget detailTile({
      required IconData icon,
      required String label,
      required String value,
      bool isMono = false,
    }) {
      return Container(
        constraints: const BoxConstraints(minHeight: 68),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.25),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: theme.dividerColor.withValues(alpha: 0.6)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: colorScheme.primary.withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 16, color: colorScheme.primary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: textTheme.labelSmall?.copyWith(
                      color: colorScheme.onSurface.withValues(alpha: 0.55),
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.5,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurface,
                      fontFamily: isMono ? 'monospace' : null,
                      letterSpacing: isMono ? 1.0 : 0.0,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth > 600;
        final bankTile = detailTile(
          icon: Icons.account_balance_rounded,
          label: 'BANK NAME',
          value: _payoutDetails.bankName?.isNotEmpty == true
              ? _payoutDetails.bankName!
              : 'Not configured',
        );
        final accTile = detailTile(
          icon: Icons.credit_card_rounded,
          label: 'ACCOUNT NUMBER',
          value: _payoutDetails.accountNumber?.isNotEmpty == true
              ? _formatAccountNumber(_payoutDetails.accountNumber!)
              : 'Not configured',
          isMono: true,
        );
        final ifscTile = detailTile(
          icon: Icons.pin_outlined,
          label: 'IFSC CODE',
          value: _payoutDetails.ifscCode?.isNotEmpty == true
              ? _payoutDetails.ifscCode!
              : 'Not configured',
          isMono: true,
        );

        if (isWide) {
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: bankTile),
                const SizedBox(width: 12),
                Expanded(child: accTile),
                const SizedBox(width: 12),
                Expanded(child: ifscTile),
              ],
            ),
          );
        } else {
          return Column(
            children: [
              bankTile,
              const SizedBox(height: 10),
              accTile,
              const SizedBox(height: 10),
              ifscTile,
            ],
          );
        }
      },
    );
  }

  Widget _buildMissingBankAlert(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colorScheme.errorContainer.withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colorScheme.error.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Icon(Icons.warning_amber_rounded, size: 22, color: colorScheme.error),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Bank Account Details Missing',
                  style: textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onErrorContainer,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Payout is set to Bank Transfer, but employee bank details have not been saved. Edit payout to provide account number and IFSC.',
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onErrorContainer.withValues(alpha: 0.8),
                    fontSize: 11.5,
                  ),
                ),
              ],
            ),
          ),
          if (_canUpdatePayroll) ...[
            const SizedBox(width: 12),
            ElevatedButton.icon(
              onPressed: () => _openSalaryEditor(
                context,
                section: SalaryPayoutSection.payout,
              ),
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const Text('Add Bank Details'),
              style:
                  ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ).copyWith(
                    mouseCursor: const WidgetStatePropertyAll(
                      SystemMouseCursors.click,
                    ),
                  ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCashPayoutBanner(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.green.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.green.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.green.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.payments_outlined,
              size: 22,
              color: Colors.green.shade700,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Direct Cash Payout Enabled',
                  style: textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Monthly salary will be disbursed directly in cash. No bank account information or electronic transfer verification required.',
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurface.withValues(alpha: 0.75),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Empty state shown in the Salary and Payout tab when no salary has been set yet.
  Widget _addSalaryAndPayoutEmptyState(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 24),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.dividerColor.withValues(alpha: 0.6)),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: colorScheme.primary.withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.payments_outlined,
                size: 38,
                color: colorScheme.primary,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'No salary & payout configured',
              style: textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Configure the salary structure (Basic Salary, HRA, Allowances) and payout method (Bank or Cash) for ${widget.selectedEmp.name ?? 'this employee'}.',
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.6),
              ),
            ),
            if (_canUpdatePayroll) ...[
              const SizedBox(height: 20),
              ElevatedButton.icon(
                onPressed: () => _openSalaryEditor(context),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Add Salary and Payout'),
                style:
                    ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ).copyWith(
                      mouseCursor: const WidgetStatePropertyAll(
                        SystemMouseCursors.click,
                      ),
                    ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────
  // 3. Provident Fund Tab
  // ─────────────────────────────────────────────────────────
  Widget _buildProvidentFundTab(BuildContext context) {
    final cfg = _pfConfig;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ── 1. Top PF KPI Summary (only once PF is configured) ──
          if (_hasPfConfig) ...[
            LayoutBuilder(
              builder: (context, constraints) {
                final isCompact = constraints.maxWidth < 600;

                final empCard = _buildKpiCard(
                  context,
                  label: 'Employee Share (12%)',
                  value: _fmt(_pfEmployeeAmount),
                  color: Colors.blue.shade600,
                  icon: Icons.person_outline_rounded,
                );
                final emplyrCard = _buildKpiCard(
                  context,
                  label: 'Employer Share (12%)',
                  value: _fmt(_round2(_pfEmployerEps + _pfEmployerEpf)),
                  color: Colors.teal.shade600,
                  icon: Icons.business_outlined,
                );
                final totalCard = _buildKpiCard(
                  context,
                  label: 'Total Monthly PF',
                  value: _fmt(_pfTotalDeposit),
                  color: Colors.green.shade600,
                  icon: Icons.savings_outlined,
                  isHighlight: true,
                );

                if (isCompact) {
                  return Column(
                    children: [
                      Row(
                        children: [
                          Expanded(child: empCard),
                          const SizedBox(width: 10),
                          Expanded(child: emplyrCard),
                        ],
                      ),
                      const SizedBox(height: 10),
                      totalCard,
                    ],
                  );
                }

                return Row(
                  children: [
                    Expanded(child: empCard),
                    const SizedBox(width: 10),
                    Expanded(child: emplyrCard),
                    const SizedBox(width: 10),
                    Expanded(child: totalCard),
                  ],
                );
              },
            ),
            const SizedBox(height: 16),
          ],

          if (!_hasPfConfig)
            _addPfEmptyState(context)
          else ...[
            // ── 2. EPF Identification & Account Card ──
            _buildPfAccountCard(context, cfg!),
            const SizedBox(height: 16),

            // ── 3. Contribution & Statutory Split Card ──
            _buildPfContributionSplitCard(context),
            const SizedBox(height: 16),

            // ── 4. Statutory Guidelines Box ──
            _buildPfStatutoryNote(context),
          ],
        ],
      ),
    );
  }

  Widget _buildPfAccountCard(BuildContext context, PerEmployeePfConfig cfg) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final wageTypeLabel =
        PfSnapshot.decode(cfg.activePf)?.pfWageType == kWageTypeCustom
        ? 'Custom'
        : 'Basic Salary';

    Widget pfTile({
      required IconData icon,
      required String label,
      required String value,
      String? badgeText,
      bool isMono = false,
    }) {
      return Container(
        constraints: const BoxConstraints(minHeight: 68),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.25),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: theme.dividerColor.withValues(alpha: 0.6)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: colorScheme.primary.withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 16, color: colorScheme.primary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelSmall?.copyWith(
                      color: colorScheme.onSurface.withValues(alpha: 0.55),
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.5,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          value,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: colorScheme.onSurface,
                            fontFamily: isMono ? 'monospace' : null,
                            letterSpacing: isMono ? 1.0 : 0.0,
                          ),
                        ),
                      ),
                      if (badgeText != null) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.blue.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                              color: Colors.blue.withValues(alpha: 0.25),
                            ),
                          ),
                          child: Text(
                            badgeText,
                            style: textTheme.labelSmall?.copyWith(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: Colors.blue.shade700,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.dividerColor.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(11),
              ),
              border: Border(
                bottom: BorderSide(
                  color: theme.dividerColor.withValues(alpha: 0.6),
                ),
              ),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isCompact = constraints.maxWidth < 580;

                final titleRow = Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.blue.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        Icons.badge_outlined,
                        size: 18,
                        color: Colors.blue.shade700,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'EPF Account & Identification',
                            style: textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: colorScheme.onSurface,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Universal Account Number & member registration details',
                            style: textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurface.withValues(
                                alpha: 0.6,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );

                final isDark = theme.brightness == Brightness.dark;
                final historyColor = isDark
                    ? Colors.deepPurple.shade300
                    : Colors.deepPurple.shade700;
                final editColor = isDark
                    ? Colors.blue.shade300
                    : Colors.blue.shade700;

                final actionButtons = <Widget>[
                  if (PfSnapshot.decodeHistory(cfg.pfHistory).isNotEmpty)
                    OutlinedButton.icon(
                      onPressed: () => showPfHistoryView(
                        context,
                        employeeId: widget.selectedEmp.id,
                        employeeName: widget.selectedEmp.name ?? 'Employee',
                      ),
                      icon: Icon(
                        Icons.history_rounded,
                        size: 15,
                        color: historyColor,
                      ),
                      label: Text(
                        'PF History',
                        style: TextStyle(
                          color: historyColor,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      style:
                          OutlinedButton.styleFrom(
                            foregroundColor: historyColor,
                            backgroundColor: historyColor.withValues(
                              alpha: 0.08,
                            ),
                            side: BorderSide(
                              color: historyColor.withValues(alpha: 0.45),
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ).copyWith(
                            mouseCursor: const WidgetStatePropertyAll(
                              SystemMouseCursors.click,
                            ),
                          ),
                    ),
                  if (_canUpdatePayroll)
                    OutlinedButton.icon(
                      onPressed: () => _openPfEditor(context),
                      icon: Icon(
                        Icons.edit_outlined,
                        size: 15,
                        color: editColor,
                      ),
                      label: Text(
                        'Edit PF',
                        style: TextStyle(
                          color: editColor,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      style:
                          OutlinedButton.styleFrom(
                            foregroundColor: editColor,
                            backgroundColor: editColor.withValues(alpha: 0.08),
                            side: BorderSide(
                              color: editColor.withValues(alpha: 0.45),
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ).copyWith(
                            mouseCursor: const WidgetStatePropertyAll(
                              SystemMouseCursors.click,
                            ),
                          ),
                    ),
                ];

                if (actionButtons.isEmpty) {
                  return titleRow;
                }

                if (isCompact) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      titleRow,
                      const SizedBox(height: 12),
                      Align(
                        alignment: Alignment.centerRight,
                        child: Wrap(
                          alignment: WrapAlignment.end,
                          spacing: 8,
                          runSpacing: 8,
                          children: actionButtons,
                        ),
                      ),
                    ],
                  );
                }

                return Row(
                  children: [
                    Expanded(child: titleRow),
                    const SizedBox(width: 12),
                    for (var i = 0; i < actionButtons.length; i++) ...[
                      if (i > 0) const SizedBox(width: 8),
                      actionButtons[i],
                    ],
                  ],
                );
              },
            ),
          ),

          // 4 Tiles Grid (Uniform Height)
          Padding(
            padding: const EdgeInsets.all(16),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isWide = constraints.maxWidth > 580;
                final uanTile = pfTile(
                  icon: Icons.numbers_rounded,
                  label: 'UNIVERSAL ACCOUNT NUMBER (UAN)',
                  value: cfg.uanNumber?.isNotEmpty == true
                      ? cfg.uanNumber!
                      : '—',
                  isMono: true,
                );
                final memberTile = pfTile(
                  icon: Icons.fingerprint_rounded,
                  label: 'PF MEMBER ID',
                  value: cfg.pfMemberId?.isNotEmpty == true
                      ? cfg.pfMemberId!
                      : '—',
                  isMono: true,
                );
                final joinTile = pfTile(
                  icon: Icons.event_available_outlined,
                  label: 'PF JOINING DATE',
                  value: cfg.pfJoiningDate != null
                      ? DateFormat('dd MMM yyyy').format(cfg.pfJoiningDate!)
                      : '—',
                );
                final wageTile = pfTile(
                  icon: Icons.calculate_outlined,
                  label: 'PF CALCULATION WAGE',
                  value: _fmt(_pfWageForCalc),
                  badgeText: wageTypeLabel,
                );

                if (isWide) {
                  return Column(
                    children: [
                      IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: uanTile),
                            const SizedBox(width: 12),
                            Expanded(child: memberTile),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: joinTile),
                            const SizedBox(width: 12),
                            Expanded(child: wageTile),
                          ],
                        ),
                      ),
                    ],
                  );
                } else {
                  return Column(
                    children: [
                      uanTile,
                      const SizedBox(height: 10),
                      memberTile,
                      const SizedBox(height: 10),
                      joinTile,
                      const SizedBox(height: 10),
                      wageTile,
                    ],
                  );
                }
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPfContributionSplitCard(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    Widget splitRow({
      required String title,
      required String shareType,
      required String rate,
      required String description,
      required double amount,
      required Color badgeColor,
    }) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              margin: const EdgeInsets.only(top: 2),
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: badgeColor.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: badgeColor.withValues(alpha: 0.3)),
              ),
              child: Text(
                rate,
                style: textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: badgeColor,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text.rich(
                    TextSpan(
                      text: title,
                      style: textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onSurface,
                      ),
                      children: [
                        TextSpan(
                          text: ' ($shareType)',
                          style: textTheme.labelSmall?.copyWith(
                            color: colorScheme.onSurface.withValues(alpha: 0.5),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    description,
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurface.withValues(alpha: 0.55),
                      fontSize: 11.5,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Text(
              _fmt(amount),
              style: textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.bold,
                color: colorScheme.onSurface,
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.dividerColor.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(11),
              ),
              border: Border(
                bottom: BorderSide(
                  color: theme.dividerColor.withValues(alpha: 0.6),
                ),
              ),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.teal.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    Icons.pie_chart_outline_rounded,
                    size: 18,
                    color: Colors.teal.shade700,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Contribution Split & Allocation',
                        style: textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: colorScheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Calculated on PF wage of ${_fmt(_pfWageForCalc)} per month',
                        style: textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurface.withValues(alpha: 0.6),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Column(
              children: [
                splitRow(
                  title: 'Employee EPF',
                  shareType: 'Employee Share',
                  rate: '12.00%',
                  description:
                      'Deducted directly from monthly gross salary into EPF account',
                  amount: _pfEmployeeAmount,
                  badgeColor: Colors.blue.shade700,
                ),
                Divider(
                  height: 16,
                  color: theme.dividerColor.withValues(alpha: 0.5),
                ),
                splitRow(
                  title: 'Employer EPS (Pension)',
                  shareType: 'Employer Share',
                  rate: '8.33%',
                  description:
                      'Firm contribution allocated to Employee Pension Scheme',
                  amount: _pfEmployerEps,
                  badgeColor: Colors.teal.shade700,
                ),
                Divider(
                  height: 16,
                  color: theme.dividerColor.withValues(alpha: 0.5),
                ),
                splitRow(
                  title: 'Employer EPF (Provident)',
                  shareType: 'Employer Share',
                  rate: '3.67%',
                  description:
                      'Firm contribution allocated to EPF accumulation account',
                  amount: _pfEmployerEpf,
                  badgeColor: Colors.teal.shade700,
                ),
                Divider(height: 16, color: theme.dividerColor),

                // Employer subtotal
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Total Employer Contribution (12.00%)',
                          style: textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: colorScheme.onSurface.withValues(alpha: 0.7),
                          ),
                        ),
                      ),
                      Text(
                        _fmt(_round2(_pfEmployerEps + _pfEmployerEpf)),
                        style: textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: colorScheme.onSurface,
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(height: 16, color: theme.dividerColor),

                // Total Monthly Deposit Banner
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.green.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: Colors.green.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.green.withValues(alpha: 0.15),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.savings_outlined,
                          color: Colors.green.shade700,
                          size: 18,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Total Monthly EPFO Deposit',
                              style: textTheme.bodySmall?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: colorScheme.onSurface,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Employee Share (12%) + Employer Share (12%) = 24% Total',
                              style: textTheme.labelSmall?.copyWith(
                                color: colorScheme.onSurface.withValues(
                                  alpha: 0.6,
                                ),
                                fontSize: 10.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Text(
                        _fmt(_pfTotalDeposit),
                        style: textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: Colors.green.shade700,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPfStatutoryNote(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: theme.dividerColor.withValues(alpha: 0.6)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.info_outline_rounded,
            size: 18,
            color: colorScheme.primary.withValues(alpha: 0.8),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Under EPFO rules (EPF & MP Act, 1952), 12% is deducted from the employee\'s monthly PF wage, and an equal 12% is contributed by the firm (split into 8.33% EPS and 3.67% EPF). The combined 24% is deposited with EPFO by the 15th of each month.',
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.7),
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _addPfEmptyState(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 24),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.dividerColor.withValues(alpha: 0.6)),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.blue.withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.savings_outlined,
                size: 38,
                color: Colors.blue.shade700,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Provident Fund (EPF) not configured',
              style: textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Set up Universal Account Number (UAN), Member ID, and PF wage to enable 12% statutory EPF deductions and employer contributions for ${widget.selectedEmp.name ?? 'this employee'}.',
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.6),
              ),
            ),
            if (_canUpdatePayroll) ...[
              const SizedBox(height: 20),
              ElevatedButton.icon(
                onPressed: () => _openPfEditor(context),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Configure Provident Fund'),
                style:
                    ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ).copyWith(
                      mouseCursor: const WidgetStatePropertyAll(
                        SystemMouseCursors.click,
                      ),
                    ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildKpiCard(
    BuildContext context, {
    required String label,
    required String value,
    required Color color,
    required IconData icon,
    bool isHighlight = false,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: isHighlight
            ? color.withValues(alpha: 0.08)
            : colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isHighlight
              ? color.withValues(alpha: 0.4)
              : theme.dividerColor.withValues(alpha: 0.6),
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 18, color: color),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurface.withValues(alpha: 0.6),
                    fontWeight: FontWeight.w500,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    value,
                    maxLines: 1,
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: isHighlight ? color : colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────
  // 4. Other Addition Tab
  // ─────────────────────────────────────────────────────────
  Widget _buildOtherAdditionsTab(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final activeAdditions = _recurringAdditions
        .where((x) => x.status == 'Active')
        .toList();
    final totalMonthlyAdditions = activeAdditions.fold<double>(
      0.0,
      (sum, x) => sum + x.amount,
    );

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ── Top Header Row with Add Button ──
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Recurring Additions',
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Recurring allowances, bonuses, and incentives disbursed with monthly payroll',
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.6),
                      ),
                    ),
                  ],
                ),
              ),
              if (_canUpdatePayroll) ...[
                const SizedBox(width: 12),
                ElevatedButton.icon(
                  onPressed: () => _openAdditionEditor(),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Add Addition'),
                  style:
                      ElevatedButton.styleFrom(
                        backgroundColor: colorScheme.primary,
                        foregroundColor: colorScheme.onPrimary,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ).copyWith(
                        mouseCursor: const WidgetStatePropertyAll(
                          SystemMouseCursors.click,
                        ),
                      ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),

          // ── KPI Summary Cards ──
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: StatCard(
                    label: 'Total Monthly Additions',
                    count: _fmt(totalMonthlyAdditions),
                    color: Colors.green.shade600,
                    countFontSize: 18,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: StatCard(
                    label: 'Active Additions',
                    count: '${activeAdditions.length} Active',
                    countFontSize: 18,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: StatCard(
                    label: 'Configured Items',
                    count: '${_recurringAdditions.length} Items',
                    countFontSize: 18,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // ── List of Expandable Recurring Additions ──
          if (_recurringAdditions.isEmpty)
            _buildEmptyRecurringState(context, isAddition: true)
          else ...[
            if (_recurringAdditions.any((x) => x.status == 'Paused'))
              _buildPausedAutoDeleteNotice(context),
            ..._recurringAdditions.map(
              (item) => _buildRecurringItemTile(
                context,
                item: item,
                isAddition: true,
                isExpanded: _expandedAdditionId == item.id,
                onToggle: () {
                  setState(() {
                    _expandedAdditionId = _expandedAdditionId == item.id
                        ? null
                        : item.id;
                  });
                },
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────
  // 5. Other Deductions Tab
  // ─────────────────────────────────────────────────────────
  Widget _buildOtherDeductionsTab(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final activeDeductions = _recurringDeductions
        .where((x) => x.status == 'Active')
        .toList();
    final totalRecurringDeductions = activeDeductions.fold<double>(
      0.0,
      (sum, x) => sum + x.amount,
    );
    final grandTotalDeductions = _round2(
      totalRecurringDeductions + _currentLoanDeduction,
    );

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ── Top Header Row with Add Button ──
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Recurring Deductions',
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Advances, asset recoveries, and voluntary deductions withheld from monthly payroll',
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.6),
                      ),
                    ),
                  ],
                ),
              ),
              if (_canUpdatePayroll) ...[
                const SizedBox(width: 12),
                ElevatedButton.icon(
                  onPressed: () => _openDeductionEditor(),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Add Deduction'),
                  style:
                      ElevatedButton.styleFrom(
                        backgroundColor: colorScheme.primary,
                        foregroundColor: colorScheme.onPrimary,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ).copyWith(
                        mouseCursor: const WidgetStatePropertyAll(
                          SystemMouseCursors.click,
                        ),
                      ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),

          // ── KPI Summary Cards ──
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: StatCard(
                    label: 'Total Deductions',
                    count: _fmt(grandTotalDeductions),
                    countFontSize: 18,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: StatCard(
                    label: 'Active Loan Recovery',
                    count: _fmt(_currentLoanDeduction),
                    countFontSize: 18,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: StatCard(
                    label: 'Recurring Items',
                    count: '${activeDeductions.length} Active',
                    color: Colors.orange.shade700,
                    countFontSize: 18,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // ── List of Expandable Recurring Deductions ──
          if (_recurringDeductions.isEmpty)
            _buildEmptyRecurringState(context, isAddition: false)
          else ...[
            if (_recurringDeductions.any((x) => x.status == 'Paused'))
              _buildPausedAutoDeleteNotice(context),
            ..._recurringDeductions.map(
              (item) => _buildRecurringItemTile(
                context,
                item: item,
                isAddition: false,
                isExpanded: _expandedDeductionId == item.id,
                onToggle: () {
                  setState(() {
                    _expandedDeductionId = _expandedDeductionId == item.id
                        ? null
                        : item.id;
                  });
                },
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Info banner shown above recurring additions/deductions when at least one item is paused.
  Widget _buildPausedAutoDeleteNotice(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.orange.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.orange.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Icon(
            Icons.info_outline_rounded,
            size: 18,
            color: Colors.orange.shade700,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Paused items will be automatically deleted after 14 days of being paused.',
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.8),
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Expandable card for a recurring addition or deduction item.
  Widget _buildRecurringItemTile(
    BuildContext context, {
    required RecurringPayrollItem item,
    required bool isAddition,
    required bool isExpanded,
    required VoidCallback onToggle,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.dividerColor.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            mouseCursor: SystemMouseCursors.click,
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: (isAddition ? Colors.green : Colors.red)
                          .withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      isAddition
                          ? Icons.add_circle_outline_rounded
                          : Icons.remove_circle_outline_rounded,
                      size: 20,
                      color: isAddition
                          ? Colors.green.shade700
                          : Colors.red.shade700,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                item.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: colorScheme.onSurface,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            _statusTag(
                              context,
                              item.status,
                              item.status == 'Active'
                                  ? Colors.green
                                  : (item.status == 'Paused'
                                        ? Colors.orange
                                        : Colors.grey),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 8,
                          runSpacing: 2,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              '${item.category} • ${item.frequency}',
                              style: textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurface.withValues(
                                  alpha: 0.6,
                                ),
                                fontSize: 11.5,
                              ),
                            ),
                            Text(
                              '•',
                              style: TextStyle(
                                color: colorScheme.onSurface.withValues(
                                  alpha: 0.4,
                                ),
                                fontSize: 10,
                              ),
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.date_range_outlined,
                                  size: 13,
                                  color: colorScheme.onSurface.withValues(
                                    alpha: 0.5,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  '${DateFormat('MMM yyyy').format(item.startMonth)} – ${item.endMonth != null ? DateFormat('MMM yyyy').format(item.endMonth!) : 'Ongoing'}',
                                  style: textTheme.bodySmall?.copyWith(
                                    color: colorScheme.onSurface.withValues(
                                      alpha: 0.7,
                                    ),
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${isAddition ? '+' : '-'} ${_fmt(item.amount)}',
                        style: textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: isAddition
                              ? Colors.green.shade700
                              : colorScheme.error,
                        ),
                      ),
                      Text(
                        'per month',
                        style: textTheme.labelSmall?.copyWith(
                          color: colorScheme.onSurface.withValues(alpha: 0.5),
                          fontSize: 10.5,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(width: 8),
                  AnimatedRotation(
                    turns: isExpanded ? 0.5 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      color: colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 200),
            sizeCurve: Curves.easeInOut,
            crossFadeState: isExpanded
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            firstChild: const SizedBox(width: double.infinity),
            secondChild: _buildExpandedItemDetails(
              context,
              item: item,
              isAddition: isAddition,
            ),
          ),
        ],
      ),
    );
  }

  /// Expanded section displaying the item metadata, duration, description and actions.
  Widget _buildExpandedItemDetails(
    BuildContext context, {
    required RecurringPayrollItem item,
    required bool isAddition,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    final isDark = theme.brightness == Brightness.dark;
    final isActive = item.status == 'Active';
    final statusActionColor = isActive
        ? Colors.orange.shade700
        : Colors.green.shade700;
    final editColor = isDark ? Colors.blue.shade300 : Colors.blue.shade700;
    final deleteColor = colorScheme.error;

    final startStr = DateFormat('MMM yyyy').format(item.startMonth);
    final endStr = item.endMonth != null
        ? DateFormat('MMM yyyy').format(item.endMonth!)
        : 'Ongoing (No end month)';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Divider(height: 1, color: theme.dividerColor),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 1. Metadata Bar (Start, End, Category, Frequency)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.25,
                  ),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: theme.dividerColor.withValues(alpha: 0.6),
                  ),
                ),
                child: Wrap(
                  spacing: 16,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _buildMetaChip(
                      context,
                      icon: Icons.play_circle_outline_rounded,
                      label: 'Start Month',
                      value: startStr,
                    ),
                    _buildMetaChip(
                      context,
                      icon: Icons.stop_circle_outlined,
                      label: 'End Month',
                      value: endStr,
                    ),
                    _buildMetaChip(
                      context,
                      icon: Icons.category_outlined,
                      label: 'Category',
                      value: item.category,
                    ),
                    _buildMetaChip(
                      context,
                      icon: Icons.repeat_rounded,
                      label: 'Frequency',
                      value: item.frequency,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),

              // 2. Description / Purpose note
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: colorScheme.surface,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: theme.dividerColor.withValues(alpha: 0.4),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.description_outlined,
                      size: 15,
                      color: colorScheme.onSurface.withValues(alpha: 0.5),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        item.description.isNotEmpty
                            ? item.description
                            : 'No description provided for this recurring item.',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurface.withValues(alpha: 0.75),
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),

              // 3. Action buttons (Pause/Activate, Edit, Delete)
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => _toggleRecurringItemStatus(
                      item,
                      isAddition: isAddition,
                    ),
                    icon: Icon(
                      isActive
                          ? Icons.pause_circle_outline_rounded
                          : Icons.play_circle_outline_rounded,
                      size: 15,
                    ),
                    label: Text(isActive ? 'Pause' : 'Activate'),
                    style:
                        OutlinedButton.styleFrom(
                          foregroundColor: statusActionColor,
                          backgroundColor: statusActionColor.withValues(
                            alpha: 0.08,
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          side: BorderSide(
                            color: statusActionColor.withValues(alpha: 0.45),
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ).copyWith(
                          mouseCursor: const WidgetStatePropertyAll(
                            SystemMouseCursors.click,
                          ),
                        ),
                  ),
                  if (_canUpdatePayroll) ...[
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: () => isAddition
                          ? _openAdditionEditor(existing: item)
                          : _openDeductionEditor(existing: item),
                      icon: Icon(
                        Icons.edit_outlined,
                        size: 15,
                        color: editColor,
                      ),
                      label: Text(
                        'Edit',
                        style: TextStyle(
                          color: editColor,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      style:
                          OutlinedButton.styleFrom(
                            foregroundColor: editColor,
                            backgroundColor: editColor.withValues(alpha: 0.08),
                            side: BorderSide(
                              color: editColor.withValues(alpha: 0.45),
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ).copyWith(
                            mouseCursor: const WidgetStatePropertyAll(
                              SystemMouseCursors.click,
                            ),
                          ),
                    ),
                  ],
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: () =>
                        _deleteRecurringItem(item, isAddition: isAddition),
                    icon: Icon(
                      Icons.delete_outline_rounded,
                      size: 15,
                      color: deleteColor,
                    ),
                    label: Text(
                      'Delete',
                      style: TextStyle(
                        color: deleteColor,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    style:
                        OutlinedButton.styleFrom(
                          foregroundColor: deleteColor,
                          backgroundColor: deleteColor.withValues(alpha: 0.08),
                          side: BorderSide(
                            color: deleteColor.withValues(alpha: 0.45),
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ).copyWith(
                          mouseCursor: const WidgetStatePropertyAll(
                            SystemMouseCursors.click,
                          ),
                        ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Empty state widget shown when no recurring additions or deductions exist.
  Widget _buildEmptyRecurringState(
    BuildContext context, {
    required bool isAddition,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 24),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.dividerColor.withValues(alpha: 0.6)),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: (isAddition ? Colors.green : Colors.orange).withValues(
                  alpha: 0.1,
                ),
                shape: BoxShape.circle,
              ),
              child: Icon(
                isAddition
                    ? Icons.add_circle_outline_rounded
                    : Icons.remove_circle_outline_rounded,
                size: 32,
                color: isAddition
                    ? Colors.green.shade700
                    : Colors.orange.shade700,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              isAddition
                  ? 'No recurring additions configured'
                  : 'No recurring deductions configured',
              style: textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              isAddition
                  ? 'Add recurring allowances or incentives to automatically include them in the monthly payroll cycle.'
                  : 'Add salary advances, loan deductions or asset security retentions to automatically withhold them.',
              textAlign: TextAlign.center,
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.6),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Whether a paused recurring item's payroll window has already elapsed —
  /// true when the item has an end month that falls before the running
  /// month. Items with no end month are ongoing and stay resumable forever.
  bool _isResumeBlocked(RecurringPayrollItem item) {
    final endMonth = item.endMonth;
    if (endMonth == null) return false;
    return DateTime(endMonth.year, endMonth.month).isBefore(_currentMonthStart);
  }

  /// Informational dialog shown in place of the pause/activate confirmation
  /// when the user tries to resume a paused recurring item whose end month
  /// has already passed: the payroll window is closed, so activating it
  /// would apply it to no payroll cycle at all.
  void _showCannotResumeDialog(
    RecurringPayrollItem item, {
    required bool isAddition,
  }) {
    final itemType = isAddition ? 'Recurring Addition' : 'Recurring Deduction';
    final shortType = isAddition ? 'addition' : 'deduction';
    final endMonthLabel = DateFormat('MMM yyyy').format(item.endMonth!);
    final currentMonthLabel = DateFormat('MMM yyyy').format(_currentMonthStart);

    ConfirmationDialog.show(
      context: context,
      title: 'Cannot Resume $itemType',
      message:
          'This $shortType ended in $endMonthLabel, which is before the '
          'current month ($currentMonthLabel). Its payroll window is closed, so '
          '"${item.name}" cannot be resumed — it will not be applied to any '
          'upcoming payroll cycle.\n\n'
          'To use it again, edit the item and set an end month in the future.',
      confirmText: 'Got it',
      showCancelButton: false,
      icon: Icons.info_outline_rounded,
      onConfirm: () {},
    );
  }

  /// Prompts for confirmation then toggles an item between 'Active' and
  /// 'Paused'. Resuming is refused — with an informational dialog instead of
  /// the confirmation — once the item's end month has already passed.
  void _toggleRecurringItemStatus(
    RecurringPayrollItem item, {
    required bool isAddition,
  }) {
    final willPause = item.status == 'Active';

    // Resume requested on an item whose payroll window is already over: the
    // activation would never reach a payroll cycle, so explain why rather
    // than running the regular confirmation.
    if (!willPause && _isResumeBlocked(item)) {
      _showCannotResumeDialog(item, isAddition: isAddition);
      return;
    }

    final actionLabel = willPause ? 'Pause' : 'Activate';
    final itemType = isAddition ? 'Recurring Addition' : 'Recurring Deduction';

    ConfirmationDialog.show(
      context: context,
      title: '$actionLabel $itemType?',
      message: willPause
          ? 'Are you sure you want to pause "${item.name}"? It will not be '
                'applied to future payroll cycles until resumed.'
          : 'Are you sure you want to activate "${item.name}"? It will resume '
                'being applied in upcoming payroll cycles.',
      confirmText: actionLabel,
      cancelText: 'Cancel',
      isDestructive: willPause,
      icon: willPause
          ? Icons.pause_circle_outline_rounded
          : Icons.play_circle_outline_rounded,
      onConfirm: () async {
        final newStatus = willPause ? 'Paused' : 'Active';
        final firmId = Globals.firmDetails?.id ?? Globals.userDetails?.firmId;
        if (isAddition) {
          await LocalToCloud.saveEmpPayrollAddition(
            id: item.id,
            firmId: firmId,
            employeeId: widget.selectedEmp.id,
            name: item.name,
            amount: item.amount,
            category: item.category,
            frequency: item.frequency,
            startMonth: item.startMonthKey,
            endMonth: item.endMonthKey,
            isOngoing: item.endMonth == null,
            status: newStatus,
            description: item.description,
          );
        } else {
          await LocalToCloud.saveEmpPayrollDeduction(
            id: item.id,
            firmId: firmId,
            employeeId: widget.selectedEmp.id,
            name: item.name,
            amount: item.amount,
            category: item.category,
            frequency: item.frequency,
            startMonth: item.startMonthKey,
            endMonth: item.endMonthKey,
            isOngoing: item.endMonth == null,
            status: newStatus,
            description: item.description,
          );
        }
        if (mounted) {
          ToastService.show(
            '${item.name} ${willPause ? 'paused' : 'activated'}',
            type: ToastType.success,
          );
        }
      },
    );
  }

  /// Prompts for confirmation then removes the item from the list.
  void _deleteRecurringItem(
    RecurringPayrollItem item, {
    required bool isAddition,
  }) {
    ConfirmationDialog.show(
      context: context,
      title: isAddition
          ? 'Delete Recurring Addition?'
          : 'Delete Recurring Deduction?',
      message:
          'Are you sure you want to delete "${item.name}"? This item will no '
          'longer be included in future payroll cycles.',
      confirmText: 'Delete',
      cancelText: 'Cancel',
      isDestructive: true,
      icon: Icons.delete_outline_rounded,
      onConfirm: () async {
        if (isAddition) {
          await LocalToCloud.deleteEmpPayrollAddition(item.id);
          if (_expandedAdditionId == item.id) {
            setState(() => _expandedAdditionId = null);
          }
        } else {
          await LocalToCloud.deleteEmpPayrollDeduction(item.id);
          if (_expandedDeductionId == item.id) {
            setState(() => _expandedDeductionId = null);
          }
        }
        if (mounted) {
          ToastService.show('${item.name} removed');
        }
      },
    );
  }

  /// Opens the Add / Edit Addition drawer (right-side panel, same style as
  /// the district panel).
  void _openAdditionEditor({RecurringPayrollItem? existing}) {
    showAddOrEditAddition(
      context,
      item: existing,
      employeeId: widget.selectedEmp.id,
    );
  }

  /// Opens the Add / Edit Deduction drawer (right-side panel, same style as
  /// the district panel).
  void _openDeductionEditor({RecurringPayrollItem? existing}) {
    showAddOrEditDeduction(
      context,
      item: existing,
      employeeId: widget.selectedEmp.id,
    );
  }
}

/// One line item of a payslip breakup: [name] / [amount] plus an optional
/// [kind] tag (`other_addition` / `other_deduction`) marking recurring
/// entries so the breakup cards can group them under their divider, and an
/// optional [subtitle] explaining the rate or basis of deduction.
typedef _PayslipItem = ({
  String name,
  double amount,
  String? kind,
  String? subtitle,
});

/// Aggregated Paid Leave deduction for one payroll month: the total
/// deducted [days], the summed [amount], and the uniform per-day rate when
/// every contributing leave used the same rate (null when rates differ).
typedef _PaidLeaveSummary = ({double days, double amount, double? perDay});

/// Unified view of one payslip month for the Payslips tab: either decoded
/// from a persisted `payslip_list` row (its salary_addition /
/// salary_deduction JSON) or computed live for the still-running month.
class _PayslipData {
  const _PayslipData({
    required this.isPersisted,
    required this.additions,
    required this.deductions,
    this.generatedOn,
    this.paidOn,
  });

  /// True when this month comes from a persisted payslip_list row (as
  /// opposed to the live, still-running month).
  final bool isPersisted;

  final List<_PayslipItem> additions;
  final List<_PayslipItem> deductions;

  /// When the payslip was generated (persisted rows only).
  final DateTime? generatedOn;

  /// When the salary was paid — the payment date picked in the generation
  /// dialog for payslips generated with the current flow.
  final DateTime? paidOn;

  double get gross => additions.fold(0, (sum, item) => sum + item.amount);

  double get totalDeductions =>
      deductions.fold(0, (sum, item) => sum + item.amount);

  double get netPay => gross - totalDeductions;
}
