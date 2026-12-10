import 'package:avdok/Global/functions/financial_year.dart';
import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/widgets/pdf_viewer.dart';
import '../../../../database/database.dart';
import '../../../../services/globals.dart';
import '../../../People/Payroll/Common/add_or_edit_pf.dart';
import '../../../People/Payroll/Common/add_or_edit_salary_and_payout.dart';
import '../../../People/Payroll/Common/payslip_generation_dialog.dart';
import '../../../People/Payroll/Common/payslip_pdf_generator.dart';
import '../../../People/Payroll/Common/pf_history_view.dart';
import '../../../People/Payroll/Common/recurring_payroll_item.dart';
import '../../../People/Payroll/Common/salary_history_view.dart';
import '../../../People/Payroll/Common/send_payslip_via_email_comp.dart';

/// My HR → Payslip (web).
///
/// Self-service view: the logged-in user views their own monthly payslips,
/// salary structure, payout details, and provident fund configuration in
/// read-only mode. No add, edit, or delete controls are shown anywhere.
class MyHrPayslipWeb extends StatefulWidget {
  const MyHrPayslipWeb({super.key});

  @override
  State<MyHrPayslipWeb> createState() => _MyHrPayslipWebState();
}

class _MyHrPayslipWebState extends State<MyHrPayslipWeb> {
  final NumberFormat _currency = NumberFormat('#,##0.00');

  AppUser? _currentAppUser;
  StreamSubscription? _userSub;

  List<SalaryStructureComponent> _salaryComponents = [];
  bool _hasSalaryHistory = false;
  DateTime? _salaryCreatedAt;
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

  AttendanceConfiguration? _attendanceConfig;
  final Map<String, PayslipAbsenceSummary> _absenceByMonth = {};
  List<Loan> _employeeLoans = [];
  List<Leave> _employeeLeaves = [];
  Map<String, LeavePackage> _leavePackagesById = {};
  PerEmployeePfConfig? _pfConfig;
  bool _pfEnabled = false;
  PayrollConfiguration? _payrollConfig;
  List<PayslipList> _payslipRows = [];

  bool _isSavingPayslip = false;
  String? _savingAction;

  late int _selectedFyStartYear;
  String? _expandedMonthKey;

  List<RecurringPayrollItem> _recurringAdditions = [];
  List<RecurringPayrollItem> _recurringDeductions = [];

  bool get _isBankPayout => _payoutDetails.isBank;
  bool get _hasSalaryStructure => _salaryComponents.isNotEmpty;
  bool get _hasBankDetails =>
      _payoutDetails.bankName?.trim().isNotEmpty == true ||
      _payoutDetails.accountNumber?.trim().isNotEmpty == true;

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
  ];

  List<(String, IconData)> get _visibleTabs => [
    _baseTabs[0],
    _baseTabs[1],
    if (_pfEnabled) _baseTabs[2],
  ];

  static const int _payslipsTabIndex = 0;

  @override
  void initState() {
    super.initState();
    _selectedFyStartYear = _defaultFyStartYear;
    _expandedMonthKey = _defaultExpandedMonthKey();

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

    _initUserStream();
  }

  @override
  void dispose() {
    _userSub?.cancel();
    _cancelDataSubscriptions();
    DashboardCache.payrollConfigNotifier.removeListener(
      _onDashboardConfigChanged,
    );
    DashboardCache.attendanceConfigNotifier.removeListener(
      _onAttendanceConfigChanged,
    );
    super.dispose();
  }

  void _onDashboardConfigChanged() {
    if (!mounted) return;
    final config = DashboardCache.payrollConfig;
    if (config == null || identical(config, _payrollConfig)) return;
    setState(() {
      _payrollConfig = config;
      _pfEnabled = config.pfEnabled;
    });
  }

  void _onAttendanceConfigChanged() {
    if (!mounted) return;
    setState(() => _attendanceConfig = DashboardCache.attendanceConfig);
    _refreshAbsenceSummaries();
  }

  void _initUserStream() {
    final userId = Globals.userDetails?.id;
    if (userId == null) return;
    final db = AppDatabase.instance;
    _userSub =
        (db.select(db.appUsers)
              ..where((u) => u.id.equals(userId))
              ..limit(1))
            .watch()
            .listen((rows) {
              if (mounted && rows.isNotEmpty) {
                final user = rows.first;
                final isFirstLoad = _currentAppUser == null;
                setState(() => _currentAppUser = user);
                if (isFirstLoad) {
                  _initDataSubscriptions(user);
                }
              }
            });
  }

  void _cancelDataSubscriptions() {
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
  }

  void _initDataSubscriptions(AppUser user) {
    _cancelDataSubscriptions();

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

    final firmId =
        Globals.firmDetails?.id ?? Globals.userDetails?.firmId ?? user.firmId;
    if (firmId == null) return;
    final empId = user.id;
    final db = AppDatabase.instance;

    if (Globals.internet.value) {
      _fetchPayslipsFromCloud(firmId, empId);
      _subscribePayslipsRealtime(firmId, empId);
      _fetchAdditionsFromCloud(firmId, empId);
      _fetchDeductionsFromCloud(firmId, empId);
    }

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
                _expandedMonthKey ??= _defaultExpandedMonthKey();
              });
              _refreshAbsenceSummaries();
            });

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
            });

    _payrollConfigSub =
        (db.select(db.payrollConfigurations)..where(
              (t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false),
            ))
            .watchSingleOrNull()
            .listen((configRow) {
              if (!mounted) return;
              setState(() {
                _payrollConfig = configRow;
                _pfEnabled = configRow?.pfEnabled ?? false;
              });
            });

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
            });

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
              _refreshAbsenceSummaries();
            });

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
            });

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
            });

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
              _refreshAbsenceSummaries();
            });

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
              _refreshAbsenceSummaries();
            });
  }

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
          'realtime-my_hr_payslip-$empId-${DateTime.now().millisecondsSinceEpoch}',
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

  double get _totalEarnings =>
      _salaryComponents.fold(0, (sum, item) => sum + item.amount);

  double _pfDeductionForMonth(DateTime month) {
    if (!_pfEnabled || !_hasPfConfig) return 0.0;
    return _pfEmployeeAmount;
  }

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

  double _loanDeductionForMonth(DateTime month) {
    double total = 0.0;
    for (final loan in _employeeLoans) {
      if (!_isLoanRecoverableForMonth(loan, month)) continue;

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

  double _perDaySalaryForMonth(DateTime month) {
    final config = _attendanceConfig ?? DashboardCache.attendanceConfig;
    if (config == null) return 0.0;
    return PayslipAbsenceCalculator.perDaySalary(
      workingDays: config.workingDays,
      monthlyGross: _totalEarnings,
      month: month,
    );
  }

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

  String _formatLeaveDays(double days) =>
      days % 1 == 0 ? days.toInt().toString() : days.toStringAsFixed(1);

  String _paidLeaveSubtitle(DateTime month) {
    final paidLeave = _paidLeaveForMonth(month);
    if (paidLeave == null) return '';
    return '${_formatLeaveDays(paidLeave.days)} paid leave day'
        '${paidLeave.days == 1 ? '' : 's'}'
        '${paidLeave.perDay != null ? ' · ${_fmt(paidLeave.perDay!)} per day' : ''}';
  }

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
    final user = _currentAppUser;
    if (user == null) return PayslipAbsenceSummary.empty;
    final firmId =
        Globals.firmDetails?.id ?? Globals.userDetails?.firmId ?? user.firmId;
    if (firmId == null) return PayslipAbsenceSummary.empty;
    return PayslipAbsenceCalculator.calculate(
      database: AppDatabase.instance,
      firmId: firmId,
      employee: user,
      month: month,
      monthlyGross: _totalEarnings,
      attendanceConfiguration:
          _attendanceConfig ?? DashboardCache.attendanceConfig,
    );
  }

  Future<void> _refreshAbsenceSummaries() async {
    final user = _currentAppUser;
    if (user == null) return;
    final employeeId = user.id;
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
    if (!mounted || _currentAppUser?.id != employeeId) return;
    setState(() {
      for (final entry in entries) {
        _absenceByMonth[entry.key] = entry.value;
      }
    });
  }

  String _fmt(double amount) => '₹${_currency.format(amount)}';

  bool get _hasPfConfig => _pfConfig != null;

  double get _basicSalaryAmount {
    for (final c in _salaryComponents) {
      final name = c.name.toLowerCase().trim();
      if (name == 'basic salary' || name.contains('basic salary')) {
        return c.amount;
      }
    }
    return 0;
  }

  PfSnapshot? get _pfSnapshot => PfSnapshot.decode(_pfConfig?.activePf);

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

  // ── Financial Year & Month resolution ──

  static int _fyStartYearOf(DateTime date) =>
      FinancialYear.current.startYearOf(date);

  static int get _currentFyStartYear => _fyStartYearOf(DateTime.now());

  int get _defaultFyStartYear => _currentFyStartYear;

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

  DateTime get _currentMonthStart {
    final now = DateTime.now();
    return DateTime(now.year, now.month);
  }

  bool _isPeriodEnded(DateTime month) => month.isBefore(_currentMonthStart);

  DateTime? _monthFromKey(String? monthYear) => parseMonthYear(monthYear);

  PayslipList? _payslipRowFor(DateTime month) {
    for (final row in _payslipRows) {
      final m = _monthFromKey(row.monthYear);
      if (m != null && m.year == month.year && m.month == month.month) {
        return row;
      }
    }
    return null;
  }

  DateTime? get _salaryCreatedMonth {
    final created = _salaryCreatedAt;
    if (created == null) return null;
    final local = created.toLocal();
    return DateTime(local.year, local.month);
  }

  /// Payslip months of the selected financial year, newest first — only
  /// months whose payslip has actually been generated (a persisted
  /// payslip_list row exists). The running month and other ungenerated
  /// months never appear in the accordion until their payslip is generated.
  List<DateTime> _payslipMonths() {
    final monthsByKey = <String, DateTime>{};
    for (final row in _payslipRows) {
      final m = _monthFromKey(row.monthYear);
      if (m == null) continue;
      if (_fyStartYearOf(m) != _selectedFyStartYear) continue;
      monthsByKey[_monthKey(m)] = m;
    }
    final months = monthsByKey.values.toList()..sort((a, b) => b.compareTo(a));
    return months;
  }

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
    _refreshAbsenceSummaries();
  }

  bool _isPayslipGenerated(DateTime month) => _payslipRowFor(month) != null;

  static const String _kOtherAddition = 'other_addition';
  static const String _kOtherDeduction = 'other_deduction';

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
        if (paidLeave != null)
          (
            name: 'Paid Leave',
            amount: paidLeave.amount,
            kind: null,
            subtitle: paidLeaveSubtitle,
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

  bool _canSharePayslip(_PayslipData data) =>
      data.isPersisted && data.generatedOn != null;

  Future<Uint8List> _buildPayslipPdfBytes(DateTime month, _PayslipData data) {
    return buildPayslipPdfBytes(
      month: month,
      employee: _currentAppUser!,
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

  Future<void> _openPayslipPdf(DateTime month, _PayslipData data) async {
    if (!Globals.checkInternetWithToast()) return;
    if (_isSavingPayslip) return;
    setState(() {
      _isSavingPayslip = true;
      _savingAction = 'pdf';
    });
    try {
      final bytes = await _buildPayslipPdfBytes(month, data);
      if (!mounted) return;
      final employeePart = (_currentAppUser?.name ?? 'employee').replaceAll(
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

  Future<void> _emailPayslip(DateTime month, _PayslipData data) async {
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

    if (!mounted || _currentAppUser == null) return;
    await SendPayslipViaEmailComp.show(
      context: context,
      employee: _currentAppUser!,
      month: month,
      netPay: _currency.format(data.netPay),
      pdfBytes: bytes,
    );
  }

  // ─────────────────────────────────────────────────────────
  // Build
  // ─────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    if (_currentAppUser == null) {
      return const Center(child: CircularProgressIndicator());
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.payments_outlined,
                size: 28,
                color: colorScheme.primary,
              ),
              const SizedBox(width: 12),
              Text(
                'Salary',
                style: textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  letterSpacing: -0.5,
                ),
              ),
              const Spacer(),
            ],
          ),
          const SizedBox(height: 18),
          Expanded(
            child: Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: colorScheme.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: colorScheme.outline.withValues(alpha: 0.5),
                ),
              ),
              child: !_hasSalaryStructure
                  ? _buildSalaryNotConfiguredView(colorScheme, textTheme)
                  : DefaultTabController(
                      length: _visibleTabs.length,
                      child: _buildPanel(colorScheme, textTheme),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSalaryNotConfiguredView(
    ColorScheme colorScheme,
    TextTheme textTheme,
  ) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: _salaryEmptyState(context),
      ),
    );
  }

  Widget _buildPanel(ColorScheme colorScheme, TextTheme textTheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ── Tab Bar (+ Financial Year picker while Payslips is selected) ──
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
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTabBarRow(Widget tabBar) {
    return Builder(
      builder: (tabBarContext) {
        final controller = DefaultTabController.of(tabBarContext);
        return LayoutBuilder(
          builder: (context, constraints) {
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

  // ─────────────────────────────────────────────────────────
  // 1. Payslips Tab
  // ─────────────────────────────────────────────────────────

  Widget _buildPayslipsTab(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final months = _payslipMonths();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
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
                    'No generated payslips yet for ${_fyLabel(_selectedFyStartYear)}',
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

  Widget _buildPayslipMonthTile(BuildContext context, DateTime month) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final key = _monthKey(month);
    final expanded = _expandedMonthKey == key;
    final periodEnded = _isPeriodEnded(month);
    final payslipGenerated = _isPayslipGenerated(month);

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

  Widget _buildPayslipMonthDetails(BuildContext context, DateTime month) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final periodEnd = DateTime(month.year, month.month + 1, 0);
    final periodEnded = _isPeriodEnded(month);
    final payslipGenerated = _isPayslipGenerated(month);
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
              if (!periodEnded) ...[
                _buildPayslipPeriodNotice(context, month),
                const SizedBox(height: 12),
              ],

              if (periodEnded && !payslipGenerated) ...[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerHighest.withValues(
                      alpha: 0.3,
                    ),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: theme.dividerColor.withValues(alpha: 0.5),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.schedule_rounded,
                        size: 16,
                        color: colorScheme.onSurface.withValues(alpha: 0.6),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'The payslip for this month has not been generated by the employer yet.',
                          style: textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurface.withValues(alpha: 0.75),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],

              if (data.isPersisted && data.generatedOn != null) ...[
                _buildPaymentStatusTags(context, data),
                const SizedBox(height: 12),
              ],

              _buildPayslipMetaBar(context, month, periodEnd, data),
              const SizedBox(height: 12),

              _buildPayslipKpis(context, data),
              const SizedBox(height: 12),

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

              _buildPayslipNetPayCard(context, data),

              if (_canSharePayslip(data)) ...[
                const SizedBox(height: 12),
                _buildPayslipShareActions(context, month, data),
              ],
            ],
          ),
        ),
      ],
    );
  }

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

  Widget _buildPayslipShareActions(
    BuildContext context,
    DateTime month,
    _PayslipData data,
  ) {
    final colorScheme = Theme.of(context).colorScheme;

    Widget actionButton({
      required String label,
      required IconData icon,
      required bool busy,
      required Color color,
      required VoidCallback onPressed,
      bool filled = true,
    }) {
      final resolvedForeground = filled
          ? (color == colorScheme.primary
                ? colorScheme.onPrimary
                : Colors.white)
          : color;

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
                      side: BorderSide(color: color.withValues(alpha: 0.5)),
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

    return Row(
      children: [
        actionButton(
          label: 'Email Payslip',
          icon: Icons.mail_outline_rounded,
          busy: _isSavingPayslip && _savingAction == 'email',
          color: colorScheme.primary,
          filled: false,
          onPressed: () => _emailPayslip(month, data),
        ),
        const SizedBox(width: 10),
        actionButton(
          label: 'View / Download PDF',
          icon: Icons.picture_as_pdf_outlined,
          busy: _isSavingPayslip && _savingAction == 'pdf',
          color: colorScheme.primary,
          filled: true,
          onPressed: () => _openPayslipPdf(month, data),
        ),
      ],
    );
  }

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
            _salaryEmptyState(context)
          else ...[
            _buildSalaryStructureCard(context, annualCtc),
            const SizedBox(height: 16),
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
                          color: colorScheme.onSurface.withValues(alpha: 0.6),
                        ),
                      ),
                    ],
                  ),
                ),
                if (_hasSalaryHistory)
                  OutlinedButton.icon(
                    onPressed: () {
                      final user = _currentAppUser;
                      if (user == null) return;
                      showSalaryHistoryView(
                        context,
                        employeeId: user.id,
                        employeeName: user.name ?? 'Employee',
                      );
                    },
                    icon: const Icon(Icons.history_rounded, size: 15),
                    label: const Text('Salary History'),
                    style:
                        OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          side: BorderSide(
                            color: colorScheme.outline.withValues(alpha: 0.4),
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
          ),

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
                Expanded(
                  flex: 3,
                  child: Text(
                    '% OF GROSS',
                    style: textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.6,
                      color: colorScheme.onSurface.withValues(alpha: 0.5),
                    ),
                  ),
                ),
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
                Expanded(
                  flex: 3,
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
                        Expanded(
                          flex: 3,
                          child: Text(
                            '$pct%',
                            style: textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurface.withValues(
                                alpha: 0.6,
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          flex: 3,
                          child: Text(
                            _fmt(item.amount),
                            textAlign: TextAlign.end,
                            style: textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: colorScheme.onSurface,
                            ),
                          ),
                        ),
                        Expanded(
                          flex: 3,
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
                      ],
                    ),
                  );
                }),
              ],
            ),
          ),
          Divider(height: 12, color: theme.dividerColor),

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
                Expanded(
                  flex: 3,
                  child: Text(
                    '100.0%',
                    style: textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: Colors.green.shade700,
                    ),
                  ),
                ),
                Expanded(
                  flex: 3,
                  child: Text(
                    _fmt(_totalEarnings),
                    textAlign: TextAlign.end,
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: Colors.green.shade700,
                    ),
                  ),
                ),
                Expanded(
                  flex: 3,
                  child: Text(
                    '${_fmt(annualCtc)}/yr',
                    textAlign: TextAlign.end,
                    style: textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurface.withValues(alpha: 0.7),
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
                  'Payout is set to Bank Transfer, but employee bank details have not been saved. Please contact HR to provide your account number and IFSC.',
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onErrorContainer.withValues(alpha: 0.8),
                    fontSize: 11.5,
                  ),
                ),
              ],
            ),
          ),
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
                  'Monthly salary is disbursed directly in cash. No bank account information or electronic transfer verification required.',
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

  Widget _salaryEmptyState(BuildContext context) {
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
              'Your salary structure and payout method have not been configured yet. Please contact HR or your firm administrator.',
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.6),
              ),
            ),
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
          Row(
            children: [
              Expanded(
                child: _buildKpiCard(
                  context,
                  label: 'Employee Share (12%)',
                  value: _fmt(_pfEmployeeAmount),
                  color: Colors.blue.shade600,
                  icon: Icons.person_outline_rounded,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildKpiCard(
                  context,
                  label: 'Employer Share (12%)',
                  value: _fmt(_round2(_pfEmployerEps + _pfEmployerEpf)),
                  color: Colors.teal.shade600,
                  icon: Icons.business_outlined,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildKpiCard(
                  context,
                  label: 'Total Monthly PF',
                  value: _fmt(_pfTotalDeposit),
                  color: Colors.green.shade600,
                  icon: Icons.savings_outlined,
                  isHighlight: true,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          if (!_hasPfConfig)
            _addPfEmptyState(context)
          else ...[
            _buildPfAccountCard(context, cfg!),
            const SizedBox(height: 16),
            _buildPfContributionSplitCard(context),
            const SizedBox(height: 16),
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
                mainAxisSize: MainAxisSize.min,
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
                          color: colorScheme.onSurface.withValues(alpha: 0.6),
                        ),
                      ),
                    ],
                  ),
                ),
                if (PfSnapshot.decodeHistory(cfg.pfHistory).isNotEmpty)
                  OutlinedButton.icon(
                    onPressed: () {
                      final user = _currentAppUser;
                      if (user == null) return;
                      showPfHistoryView(
                        context,
                        employeeId: user.id,
                        employeeName: user.name ?? 'Employee',
                      );
                    },
                    icon: const Icon(Icons.history_rounded, size: 15),
                    label: const Text('PF History'),
                    style:
                        OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          side: BorderSide(
                            color: colorScheme.outline.withValues(alpha: 0.4),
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
          ),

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
                  Row(
                    children: [
                      Text(
                        title,
                        style: textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: colorScheme.onSurface,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '($shareType)',
                        style: textTheme.labelSmall?.copyWith(
                          color: colorScheme.onSurface.withValues(alpha: 0.5),
                        ),
                      ),
                    ],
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
              'EPF has not been configured for your account yet. Contact your HR or firm administrator for assistance.',
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.6),
              ),
            ),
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
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurface.withValues(alpha: 0.6),
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: isHighlight ? color : colorScheme.onSurface,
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

typedef _PayslipItem = ({
  String name,
  double amount,
  String? kind,
  String? subtitle,
});

typedef _PaidLeaveSummary = ({double days, double amount, double? perDay});

class _PayslipData {
  const _PayslipData({
    required this.isPersisted,
    required this.additions,
    required this.deductions,
    this.generatedOn,
    this.paidOn,
  });

  final bool isPersisted;
  final List<_PayslipItem> additions;
  final List<_PayslipItem> deductions;
  final DateTime? generatedOn;
  final DateTime? paidOn;

  double get gross => additions.fold(0, (sum, item) => sum + item.amount);
  double get totalDeductions =>
      deductions.fold(0, (sum, item) => sum + item.amount);
  double get netPay => gross - totalDeductions;
}
