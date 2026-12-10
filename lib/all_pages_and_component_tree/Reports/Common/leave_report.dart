import 'package:avdok/Global/functions/financial_year.dart';
import 'dart:async';
import 'dart:convert';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../../../Global/Components/section_card.dart';
import '../../../../Global/functions/salary_helpers.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/widgets/file_viewer.dart' show storageImageProvider;
import '../../../../database/database.dart';
import '../../../../services/designation_service.dart';
import '../../../../services/globals.dart';
import '../../../../services/user_service.dart';
import '../Function/generate_leave_report_pdf.dart';
import '../Function/hr_reports_excel.dart';
import '../Function/report_excel.dart';
import '../../../../Global/functions/email_recipient_memory.dart';
import 'report_email_button.dart';
import 'report_excel_button.dart';
import 'report_live.dart';

/// Leave report — pick an employee, a financial year and (optionally) a month.
/// Shows the FY leave balance, the leave applications in the period and
/// exports both to PDF and Excel.
class LeaveReport extends StatefulWidget {
  const LeaveReport({super.key});

  @override
  State<LeaveReport> createState() => _LeaveReportState();
}

class _LeaveReportState extends State<LeaveReport>
    with LiveFirmReport<LeaveReport> {
  static const int _allMonths = 0;
  static List<int> get _monthOrder => FinancialYear.current.monthOrder;

  String? _selectedEmpId;
  late String _selectedFy;
  // Defaults to the current month.
  int _selectedMonth = DateTime.now().month;

  List<AppUser> _employees = [];
  List<DesignationData> _designations = [];
  List<Leave> _leaves = [];
  List<LeavePackage> _packages = [];
  Map<String, String> _leaveNameById = {};
  Set<String> _salaryConfiguredIds = {};
  bool _employeesLoaded = false;
  final Set<String> _pendingInitialData = {};

  bool get _loading => _pendingInitialData.isNotEmpty;

  final List<StreamSubscription> _subs = [];

  @override
  void initState() {
    super.initState();
    _selectedFy = _currentFy();
    attachLiveFirm();
    _initStreams();
  }

  @override
  void dispose() {
    detachLiveFirm();
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  @override
  void restartStreams() {
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    _employees = [];
    _designations = [];
    _leaves = [];
    _packages = [];
    _leaveNameById = {};
    _salaryConfiguredIds = {};
    _selectedEmpId = null;
    _employeesLoaded = false;
    _initStreams();
  }

  void _initStreams() {
    final firmId = Globals.firmDetails?.id;
    final db = AppDatabase.instance;
    if (firmId == null) {
      _pendingInitialData.clear();
      _employeesLoaded = true;
      return;
    }
    _pendingInitialData
      ..clear()
      ..addAll({
        'employees',
        'designations',
        'leaves',
        'leaveTypes',
        'packages',
        'salary',
      });

    _subs.add(
      UserService.streamUsers().listen((rows) {
        if (!mounted) return;
        setState(() {
          _employees = rows
              .where(
                (u) => !u.terminated && !u.rowDeleted && u.firmId == firmId,
              )
              .toList();
          _employeesLoaded = true;
          _pendingInitialData.remove('employees');
          if (_selectedEmpId == null ||
              !_employees.any((e) => e.id == _selectedEmpId)) {
            _selectedEmpId = _employees.isNotEmpty ? _employees.first.id : null;
          }
        });
      }),
    );
    _subs.add(
      DesignationService.streamDesignations().listen((rows) {
        if (!mounted) return;
        setState(() {
          _designations = rows.where((d) => !d.rowDeleted).toList();
          _pendingInitialData.remove('designations');
        });
      }),
    );

    _subs.add(
      (db.select(db.leaves)
            ..where((t) => t.firmId.equals(firmId))
            ..where((t) => t.rowDeleted.equals(false)))
          .watch()
          .listen((rows) {
            if (!mounted) return;
            setState(() {
              _leaves = rows;
              _pendingInitialData.remove('leaves');
            });
          }),
    );
    _subs.add(
      (db.select(db.leaveTypes)
            ..where((t) => t.firmId.equals(firmId))
            ..where((t) => t.rowDeleted.equals(false)))
          .watch()
          .listen((rows) {
            if (!mounted) return;
            setState(() {
              _leaveNameById = {
                for (final lt in rows)
                  if (lt.leaveName != null) lt.id: lt.leaveName!,
              };
              _pendingInitialData.remove('leaveTypes');
            });
          }),
    );
    _subs.add(
      (db.select(db.leavePackages)
            ..where((t) => t.firmId.equals(firmId))
            ..where((t) => t.rowDeleted.equals(false)))
          .watch()
          .listen((rows) {
            if (!mounted) return;
            setState(() {
              _packages = rows;
              _pendingInitialData.remove('packages');
            });
          }),
    );
    _subs.add(
      (db.select(db.perEmpSalary)
            ..where((t) => t.firmId.equals(firmId))
            ..where((t) => t.rowDeleted.equals(false)))
          .watch()
          .listen((rows) {
            if (!mounted) return;
            setState(() {
              _salaryConfiguredIds = {
                for (final r in rows)
                  if (r.employeeId != null && isEmployeeSalaryConfigured(r))
                    r.employeeId!,
              };
              _pendingInitialData.remove('salary');
            });
          }),
    );
  }

  // ── Financial-year helpers — leave packages use the "2025-26" format ──────

  static String _fyLabel(int startYear) =>
      FinancialYear.current.label(startYear);

  static int _fyStartOfDate(DateTime d) => FinancialYear.current.startYearOf(d);

  static String _currentFy() => _fyLabel(_fyStartOfDate(DateTime.now()));

  static int _fyStart(String fy) => int.parse(fy.split('-').first);

  static (DateTime, DateTime) _fyRange(String fy) {
    final s = _fyStart(fy);
    return (FinancialYear.current.firstDay(s), FinancialYear.current.lastMoment(s));
  }

  /// Newest first. Starts from the firm's creation (or the employee's
  /// earliest leave, whichever is older) up to the current FY.
  List<String> _availableFys(String? empId) {
    final current = _fyStartOfDate(DateTime.now());
    var first = current;
    final createdAt = Globals.firmDetails?.createdAt;
    if (createdAt != null) {
      first = _fyStartOfDate(createdAt);
    }
    for (final l in _leaves) {
      if (l.appliedById != empId || l.fromDate == null) continue;
      final y = _fyStartOfDate(l.fromDate!);
      if (y < first) first = y;
    }
    if (first > current) first = current;
    return [for (var y = current; y >= first; y--) _fyLabel(y)];
  }

  // ── Leave maths ───────────────────────────────────────────────────────────

  double _days(Leave l) => l.numberOfDays ?? 1;

  /// Normalises the stored status into Approved / Pending / Denied.
  String _statusOf(Leave l) {
    final s = l.status ?? 'Pending';
    if (s == 'Approved') return 'Approved';
    if (s == 'Denied') return 'Denied';
    return 'Pending'; // Pending | Submitted
  }

  bool _inRange(DateTime? d, DateTime from, DateTime to) =>
      d != null && !d.isBefore(from) && !d.isAfter(to);

  bool _packageApplies(LeavePackage pkg, String empId) {
    if (pkg.deductMoney && !_salaryConfiguredIds.contains(empId)) return false;
    if (pkg.assignedToAll) return true;
    try {
      final ids = List<String>.from(jsonDecode(pkg.customAssignedTo) as List);
      return ids.contains(empId);
    } catch (_) {
      return false;
    }
  }

  double _carryForward(LeavePackage pkg, String fy, List<Leave> empLeaves) {
    if (pkg.unusedLeaveType != 'carry_forward') return 0;

    final fyS = _fyStart(fy);
    final prevFyStart = fyS - 1;
    final prevPkg = _packages.firstWhereOrNull(
      (p) =>
          p.fyYear == _fyLabel(prevFyStart) && p.leaveTypeId == pkg.leaveTypeId,
    );
    if (prevPkg == null || prevPkg.unusedLeaveType != 'carry_forward') return 0;

    final expiryFyStart = prevFyStart + (prevPkg.carryForwardYears ?? 1);
    if (fyS > expiryFyStart) return 0;

    final prevTotal = prevPkg.numberOfDays ?? 0;
    final (prevFrom, prevTo) = _fyRange(_fyLabel(prevFyStart));
    final prevUsed = empLeaves
        .where(
          (l) =>
              l.status == 'Approved' &&
              l.leaveTypeId == pkg.leaveTypeId &&
              _inRange(l.fromDate, prevFrom, prevTo),
        )
        .fold<double>(0, (s, l) => s + _days(l));

    return (prevTotal - prevUsed).clamp(0, prevTotal).toDouble();
  }

  List<LeaveReportBalance> _buildBalances(
    String empId,
    String fy,
    List<Leave> empLeaves,
  ) {
    final (from, to) = _fyRange(fy);
    final pkgs = _packages
        .where((p) => p.fyYear == fy && _packageApplies(p, empId))
        .toList();

    return pkgs.map((pkg) {
      final total = pkg.numberOfDays ?? 0;
      final carry = _carryForward(pkg, fy, empLeaves);

      double sumFor(bool Function(Leave) test) => empLeaves
          .where(
            (l) =>
                l.leaveTypeId == pkg.leaveTypeId &&
                _inRange(l.fromDate, from, to) &&
                test(l),
          )
          .fold<double>(0, (s, l) => s + _days(l));

      final used = sumFor((l) => l.status == 'Approved');
      final pending = sumFor((l) => _statusOf(l) == 'Pending');
      final left = (total + carry - used).clamp(0, total + carry).toDouble();

      return LeaveReportBalance(
        leaveType:
            _leaveNameById[pkg.leaveTypeId] ?? pkg.leaveTypeId ?? 'Leave',
        total: total,
        carryForward: carry,
        used: used,
        pending: pending,
        left: left,
      );
    }).toList()..sort((a, b) => a.leaveType.compareTo(b.leaveType));
  }

  String _monthLabel(String fy) {
    if (_selectedMonth == _allMonths) return 'All Months';
    final start = _fyStart(fy);
    final year = _selectedMonth >= FinancialYear.current.startMonth
        ? start
        : start + 1;
    return DateFormat('MMMM yyyy').format(DateTime(year, _selectedMonth));
  }

  static String _fmt(double d) =>
      d == d.roundToDouble() ? d.toInt().toString() : d.toStringAsFixed(1);

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    final emp = _employees.where((e) => e.id == _selectedEmpId).firstOrNull;
    if (emp == null) {
      return _buildEmptyState(
        icon: Icons.person_search_rounded,
        message: _employeesLoaded
            ? 'No employees found'
            : 'Loading employees...',
        colorScheme: colorScheme,
        textTheme: textTheme,
      );
    }

    final fys = _availableFys(emp.id);
    final fy = fys.contains(_selectedFy) ? _selectedFy : fys.first;
    final (fyFrom, fyTo) = _fyRange(fy);

    final empLeaves = _leaves.where((l) => l.appliedById == emp.id).toList();
    final periodLeaves = empLeaves.where((l) {
      if (!_inRange(l.fromDate, fyFrom, fyTo)) return false;
      if (_selectedMonth != _allMonths && l.fromDate!.month != _selectedMonth) {
        return false;
      }
      return true;
    }).toList()..sort((a, b) => b.fromDate!.compareTo(a.fromDate!));

    double approved = 0, pending = 0, denied = 0;
    for (final l in periodLeaves) {
      switch (_statusOf(l)) {
        case 'Approved':
          approved += _days(l);
        case 'Denied':
          denied += _days(l);
        default:
          pending += _days(l);
      }
    }

    final balances = _buildBalances(emp.id, fy, empLeaves);
    final entries = _buildReportEntries(periodLeaves);
    final summary = LeaveReportSummary(
      applications: periodLeaves.length,
      approvedDays: approved,
      pendingDays: pending,
      deniedDays: denied,
    );
    final dsg = _designations
        .where((d) => d.id == emp.designationId)
        .firstOrNull;
    final monthLabel = _monthLabel(fy);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            spacing: 16,
            children: [
              Expanded(flex: 2, child: _buildEmployeeDropdown(emp)),
              Expanded(child: _buildFyDropdown(fys, fy)),
              Expanded(child: _buildMonthDropdown(fy)),
            ],
          ),
          const SizedBox(height: 20),

          Row(
            children: [
              Expanded(
                child: _StatCard(
                  label: 'Applications',
                  value: '${periodLeaves.length}',
                  icon: Icons.event_note_rounded,
                  color: Colors.blue,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _StatCard(
                  label: 'Approved Days',
                  value: _fmt(approved),
                  icon: Icons.check_circle_rounded,
                  color: Colors.green,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _StatCard(
                  label: 'Pending Days',
                  value: _fmt(pending),
                  icon: Icons.hourglass_bottom_rounded,
                  color: Colors.orange,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _StatCard(
                  label: 'Denied Days',
                  value: _fmt(denied),
                  icon: Icons.cancel_rounded,
                  color: Colors.red,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          SectionCard(
            title: 'Leave Balance · FY $fy',
            icon: Icons.account_balance_wallet_rounded,
            children: [
              if (balances.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: _buildEmptyState(
                    icon: Icons.event_busy_outlined,
                    message: 'No leave configuration for FY $fy',
                    colorScheme: colorScheme,
                    textTheme: textTheme,
                  ),
                )
              else
                for (var i = 0; i < balances.length; i++)
                  _BalanceRow(
                    item: balances[i],
                    fmt: _fmt,
                    isLast: i == balances.length - 1,
                  ),
            ],
          ),
          const SizedBox(height: 16),

          SectionCard(
            title: 'Leave Applications',
            icon: Icons.beach_access_rounded,
            headerActions: [
              SectionCardActionButton(
                icon: Icons.picture_as_pdf_rounded,
                tooltip: 'Export PDF',
                onPressed: () =>
                    _generatePdf(emp, fy, entries, balances, summary),
                color: Colors.red,
              ),
              const SizedBox(width: 8),
              ReportExcelButton(
                fileName: reportExcelFileName(
                  'Leave Report',
                  subject: emp.name ?? 'Unknown',
                  period: 'FY $fy - $monthLabel',
                ),
                buildBytes: () => buildLeaveReportXlsx(
                  firmName: Globals.firmDetails?.firmName ?? '',
                  employeeName: emp.name ?? 'Unknown',
                  employeeCode: emp.employeeId,
                  designationName: dsg?.designationName,
                  financialYear: fy,
                  monthLabel: monthLabel,
                  summary: summary,
                  entries: entries,
                  balances: balances,
                ),
              ),
              const SizedBox(width: 8),
              ReportEmailButton(
                reportTitle: 'Leave Report',
                periodLabel: 'FY $fy - $monthLabel',
                rememberScope: EmailRecipientMemory.employeeScope(emp.id),
                defaultEmail: emp.email,
                recipientName: emp.name,
                pdfFileName:
                    'Leave Report - ${emp.name ?? 'Unknown'} (FY $fy)',
                buildPdf: () async => generateLeaveReportPdf(
                  employeeName: emp.name ?? 'Unknown',
                  designationName: dsg?.designationName,
                  employeeCode: emp.employeeId,
                  financialYear: fy,
                  monthLabel: monthLabel,
                  summary: summary,
                  balances: balances,
                  entries: entries,
                  firmDetails: await loadReportFirmRecord(),
                ),
                excelFileName: reportExcelFileName(
                  'Leave Report',
                  subject: emp.name ?? 'Unknown',
                  period: 'FY $fy - $monthLabel',
                ),
                buildExcel: () => buildLeaveReportXlsx(
                  firmName: Globals.firmDetails?.firmName ?? '',
                  employeeName: emp.name ?? 'Unknown',
                  employeeCode: emp.employeeId,
                  designationName: dsg?.designationName,
                  financialYear: fy,
                  monthLabel: monthLabel,
                  summary: summary,
                  entries: entries,
                  balances: balances,
                ),
              ),
            ],
            children: [
              periodLeaves.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 40),
                      child: _buildEmptyState(
                        icon: Icons.inbox_rounded,
                        message:
                            'No leave applications found for the selected period',
                        colorScheme: colorScheme,
                        textTheme: textTheme,
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: periodLeaves.length,
                      itemBuilder: (context, index) {
                        final l = periodLeaves[index];
                        return _LeaveRow(
                          from: l.fromDate!,
                          upto: l.uptoDate ?? l.fromDate!,
                          leaveType: _leaveNameById[l.leaveTypeId] ?? 'Leave',
                          days: _fmt(_days(l)),
                          status: _statusOf(l),
                          details: l.leaveDetails,
                          deniedReason: l.deniedReason,
                          isLast: index == periodLeaves.length - 1,
                        );
                      },
                    ),
            ],
          ),
        ],
      ),
    );
  }

  // ── Filters ───────────────────────────────────────────────────────────────

  Widget _buildEmployeeDropdown(AppUser selected) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    Widget avatar(AppUser emp) => CircleAvatar(
      radius: 14,
      backgroundColor: colorScheme.primary.withValues(alpha: 0.1),
      backgroundImage: emp.userImage != null && emp.userImage!.isNotEmpty
          ? storageImageProvider(emp.userImage!)
          : null,
      child: emp.userImage == null || emp.userImage!.isEmpty
          ? Icon(
              CupertinoIcons.person_fill,
              size: 14,
              color: colorScheme.primary,
            )
          : null,
    );

    return CustomDropdown<AppUser>(
      value: selected,
      title: 'Employee',
      hintText: 'Select Employee',
      items: _employees.map((emp) {
        final dsg = _designations
            .where((d) => d.id == emp.designationId)
            .firstOrNull;
        return DropdownMenuItem(
          value: emp,
          child: Row(
            spacing: 10,
            children: [
              avatar(emp),
              Expanded(
                child: Text(
                  emp.name ?? 'No Name',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (dsg?.designationName != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.purple.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: Colors.purple.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Text(
                    dsg!.designationName!,
                    style: const TextStyle(
                      fontSize: 10,
                      color: Colors.purple,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
        );
      }).toList(),
      selectedItemBuilder: (emp) {
        if (emp == null) return const Text('Select Employee');
        return Row(
          spacing: 10,
          children: [
            avatar(emp),
            Expanded(
              child: Text(
                emp.name ?? 'No Name',
                style: textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        );
      },
      searchTextBuilder: (item) => item.value?.name ?? '',
      showSearch: true,
      searchHintText: 'Search employees...',
      validate: false,
      onChanged: (v) {
        if (v == null) return;
        setState(() {
          _selectedEmpId = v.id;
          _selectedFy = _currentFy();
          _selectedMonth = DateTime.now().month;
        });
      },
    );
  }

  Widget _buildFyDropdown(List<String> fys, String effectiveFy) {
    return CustomDropdown<String>(
      value: effectiveFy,
      title: 'Financial Year',
      items: fys
          .map((fy) => DropdownMenuItem(value: fy, child: Text('FY $fy')))
          .toList(),
      onChanged: (v) {
        if (v != null) setState(() => _selectedFy = v);
      },
      hintText: 'Financial Year',
      validate: false,
      isRequired: false,
      menuMaxHeight: 280,
    );
  }

  Widget _buildMonthDropdown(String fy) {
    final start = _fyStart(fy);
    String labelFor(int m) =>
        DateFormat('MMMM yyyy').format(DateTime(m >= FinancialYear.current.startMonth ? start : start + 1, m));

    return CustomDropdown<int>(
      value: _selectedMonth,
      title: 'Month',
      items: [
        const DropdownMenuItem<int>(
          value: _allMonths,
          child: Text('All Months'),
        ),
        ..._monthOrder.map(
          (m) => DropdownMenuItem<int>(value: m, child: Text(labelFor(m))),
        ),
      ],
      onChanged: (v) {
        if (v != null) setState(() => _selectedMonth = v);
      },
      hintText: 'Month',
      validate: false,
      isRequired: false,
      menuMaxHeight: 320,
    );
  }

  Widget _buildEmptyState({
    required IconData icon,
    required String message,
    required ColorScheme colorScheme,
    required TextTheme textTheme,
  }) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 56,
            color: colorScheme.primary.withValues(alpha: 0.25),
          ),
          const SizedBox(height: 16),
          Text(
            message,
            style: textTheme.bodyLarge?.copyWith(
              color: colorScheme.onSurface.withValues(alpha: 0.4),
            ),
          ),
        ],
      ),
    );
  }

  List<LeaveReportEntry> _buildReportEntries(List<Leave> periodLeaves) {
    return periodLeaves.reversed.map((leave) {
      final status = _statusOf(leave);
      final details = (leave.leaveDetails ?? '').trim();
      final denied = (leave.deniedReason ?? '').trim();
      final remark = status == 'Denied' && denied.isNotEmpty
          ? (details.isEmpty ? 'Denied: $denied' : '$details (Denied: $denied)')
          : details;
      return LeaveReportEntry(
        from: leave.fromDate!,
        upto: leave.uptoDate ?? leave.fromDate!,
        leaveType: _leaveNameById[leave.leaveTypeId] ?? 'Leave',
        days: _days(leave),
        status: status,
        remark: remark,
      );
    }).toList();
  }

  // ── PDF ───────────────────────────────────────────────────────────────────

  Future<void> _generatePdf(
    AppUser emp,
    String fy,
    List<LeaveReportEntry> entries,
    List<LeaveReportBalance> balances,
    LeaveReportSummary summary,
  ) async {
    final monthLabel = _monthLabel(fy);
    final dsg = _designations
        .where((d) => d.id == emp.designationId)
        .firstOrNull;
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;
    Firm? firmRecord;

    if (firmId != null) {
      try {
        firmRecord = await (db.select(
          db.firms,
        )..where((t) => t.id.equals(firmId))).getSingleOrNull();
      } catch (e) {
        debugPrint('Error fetching firm details: $e');
      }
    }

    if (!mounted) return;
    await openLeaveReportPdf(
      context: context,
      employeeName: emp.name ?? 'Unknown',
      designationName: dsg?.designationName,
      employeeCode: emp.employeeId,
      financialYear: fy,
      monthLabel: monthLabel,
      summary: summary,
      balances: balances,
      entries: entries,
      firmDetails: firmRecord,
    );
  }
}

extension _FirstWhereOrNull<T> on Iterable<T> {
  T? firstWhereOrNull(bool Function(T) test) {
    for (final e in this) {
      if (test(e)) return e;
    }
    return null;
  }
}

// ---------------------------------------------------------------------------
// Stat Card
// ---------------------------------------------------------------------------

class _StatCard extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color color;

  const _StatCard({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 18),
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
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurface.withValues(alpha: 0.6),
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  value,
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onSurface,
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

// ---------------------------------------------------------------------------
// Balance Row (one leave type for the selected FY)
// ---------------------------------------------------------------------------

class _BalanceRow extends StatelessWidget {
  final LeaveReportBalance item;
  final String Function(double) fmt;
  final bool isLast;

  const _BalanceRow({
    required this.item,
    required this.fmt,
    required this.isLast,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final entitled = item.total + item.carryForward;
    final usedRatio = entitled <= 0
        ? 0.0
        : (item.used / entitled).clamp(0, 1).toDouble();

    final progressBar = ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: LinearProgressIndicator(
        value: usedRatio,
        minHeight: 8,
        backgroundColor: Colors.green.withValues(alpha: 0.12),
        valueColor: AlwaysStoppedAnimation<Color>(
          usedRatio >= 1 ? Colors.red : Colors.blue,
        ),
      ),
    );

    final typeColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          item.leaveType,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        Text(
          item.carryForward > 0
              ? '${fmt(item.total)} + ${fmt(item.carryForward)} carried forward'
              : '${fmt(item.total)} days entitled',
          style: textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurface.withValues(alpha: 0.5),
          ),
        ),
      ],
    );

    final balanceColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          '${fmt(item.left)} left',
          style: textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.bold,
            color: item.left > 0 ? Colors.green : Colors.red,
          ),
        ),
        Text(
          item.pending > 0
              ? 'Used ${fmt(item.used)} · Pending ${fmt(item.pending)}'
              : 'Used ${fmt(item.used)}',
          style: textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurface.withValues(alpha: 0.6),
          ),
        ),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final isPhone = constraints.maxWidth < 600;

        final content = isPhone
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(child: typeColumn),
                      const SizedBox(width: 8),
                      balanceColumn,
                    ],
                  ),
                  const SizedBox(height: 8),
                  progressBar,
                ],
              )
            : Row(
                children: [
                  SizedBox(width: 170, child: typeColumn),
                  const SizedBox(width: 12),
                  Expanded(child: progressBar),
                  const SizedBox(width: 12),
                  SizedBox(width: 150, child: balanceColumn),
                ],
              );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: content,
            ),
            if (!isLast)
              Divider(
                color: colorScheme.outline.withValues(alpha: 0.4),
                height: 1,
              ),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Leave Row (one application)
// ---------------------------------------------------------------------------

class _LeaveRow extends StatelessWidget {
  final DateTime from;
  final DateTime upto;
  final String leaveType;
  final String days;
  final String status;
  final String? details;
  final String? deniedReason;
  final bool isLast;

  const _LeaveRow({
    required this.from,
    required this.upto,
    required this.leaveType,
    required this.days,
    required this.status,
    required this.details,
    required this.deniedReason,
    required this.isLast,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final fmt = DateFormat('dd MMM yyyy');

    final statusColor = switch (status) {
      'Approved' => Colors.green,
      'Denied' => Colors.red,
      _ => Colors.orange,
    };
    final sameDay = DateUtils.isSameDay(from, upto);
    final range = sameDay
        ? fmt.format(from)
        : '${fmt.format(from)} - ${fmt.format(upto)}';
    final hasDetails = details?.trim().isNotEmpty == true;
    final hasDenied =
        status == 'Denied' && deniedReason?.trim().isNotEmpty == true;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.blue.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.event_outlined,
                  color: Colors.blue,
                  size: 18,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      range,
                      style: textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onSurface.withValues(alpha: 0.7),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      leaveType,
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (hasDetails)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          details!.trim(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurface.withValues(alpha: 0.5),
                          ),
                        ),
                      ),
                    if (hasDenied)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          'Denied: ${deniedReason!.trim()}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(
                            color: Colors.red,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '$days ${days == '1' ? 'day' : 'days'}',
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: Colors.blue,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: statusColor.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Text(
                      status,
                      style: textTheme.bodySmall?.copyWith(
                        color: statusColor,
                        fontWeight: FontWeight.w600,
                        fontSize: 11,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (!isLast)
          Divider(color: colorScheme.outline.withValues(alpha: 0.4), height: 1),
      ],
    );
  }
}
