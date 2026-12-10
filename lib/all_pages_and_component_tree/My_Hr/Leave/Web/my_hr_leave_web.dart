import 'package:avdok/Global/functions/financial_year.dart';
import 'dart:async';
import 'dart:convert';
import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../Global/Components/section_card.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/functions/salary_helpers.dart';
import '../../../../services/globals.dart';
import '../Common/new_leave.dart';

class MyHrLeaveWeb extends StatefulWidget {
  const MyHrLeaveWeb({super.key});

  @override
  State<MyHrLeaveWeb> createState() => _MyHrLeaveWebState();
}

class _MyHrLeaveWebState extends State<MyHrLeaveWeb> {
  AppUser? _currentAppUser;
  StreamSubscription? _userSub;

  @override
  void initState() {
    super.initState();
    _initStreams();
  }

  @override
  void dispose() {
    _userSub?.cancel();
    super.dispose();
  }

  void _initStreams() {
    final userId = Globals.userDetails?.id;
    if (userId == null) return;
    final db = AppDatabase.instance;
    _userSub = (db.select(db.appUsers)
          ..where((u) => u.id.equals(userId))
          ..limit(1))
        .watch()
        .listen((rows) {
      if (mounted && rows.isNotEmpty) setState(() => _currentAppUser = rows.first);
    });
  }

  void _openApplyLeave() {
    if (!Globals.checkInternetWithToast()) return;
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Apply Leave',
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 250),
      pageBuilder: (_, _, _) => Align(
        alignment: Alignment.centerRight,
        child: NewLeave(
          onCreated: () => Navigator.pop(context),
        ),
      ),
      transitionBuilder: (_, anim, _, child) => SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(1, 0),
          end: Offset.zero,
        ).animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
        child: child,
      ),
    );
  }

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
              Icon(Icons.beach_access_rounded, size: 28, color: colorScheme.primary),
              const SizedBox(width: 12),
              Text(
                'Leave',
                style: textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  letterSpacing: -0.5,
                ),
              ),
              const Spacer(),
              ElevatedButton.icon(
                onPressed: _openApplyLeave,
                style: ElevatedButton.styleFrom(
                  backgroundColor: colorScheme.primary,
                  foregroundColor: colorScheme.onPrimary,
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.add, size: 20),
                label: const Text(
                  'Apply Leave',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 22),
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: colorScheme.surface.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: colorScheme.outline.withValues(alpha: 0.4),
                ),
              ),
              child: _LeaveDetailsPanel(selectedEmp: _currentAppUser!),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
//  Inner panel
// ─────────────────────────────────────────────────────────────────────────────

class _LeaveDetailsPanel extends StatefulWidget {
  final AppUser selectedEmp;

  const _LeaveDetailsPanel({required this.selectedEmp});

  @override
  State<_LeaveDetailsPanel> createState() => _LeaveDetailsPanelState();
}

class _LeaveDetailsPanelState extends State<_LeaveDetailsPanel> {
  List<String> _financialYears = [];
  String? _selectedHistoryFY;
  String _selectedLeaveStatus = 'Pending';

  // leave_type: id → row
  Map<String, LeaveType> _leaveTypesById = {};
  StreamSubscription? _leaveTypeSub;

  // leave_package for current FY, indexed by leaveTypeId
  Map<String, LeavePackage> _packageByTypeId = {};
  StreamSubscription? _packagesSub;

  // leave_package for previous FY, keyed by leaveTypeId
  Map<String, LeavePackage> _prevPackageByTypeId = {};
  StreamSubscription? _prevPackagesSub;

  List<Leave> _leavesData = [];
  StreamSubscription? _leavesDataSub;
  StreamSubscription<PerEmpSalaryData?>? _salarySub;
  bool _hasSalary = false;

  String get _currentFY {
    final now = DateTime.now();
    final startYear = FinancialYear.current.startYearOf(now);
    return FinancialYear.current.label(startYear);
  }

  String get _statusFY => _selectedHistoryFY ?? _currentFY;

  int _fyStartYear(String fy) => int.parse(fy.split('-').first);

  (DateTime, DateTime) _fyDateRange(String fy) {
    final s = _fyStartYear(fy);
    return (FinancialYear.current.firstDay(s), FinancialYear.current.lastMoment(s));
  }

  /// Packages applicable to this employee for the current FY.
  List<LeavePackage> get _applicablePackages {
    final empId = widget.selectedEmp.id;
    return _packageByTypeId.values.where((pkg) {
      if (!_hasSalary && pkg.deductMoney) return false;
      if (pkg.assignedToAll) return true;
      try {
        final ids = List<String>.from(jsonDecode(pkg.customAssignedTo) as List);
        return ids.contains(empId);
      } catch (_) {
        return false;
      }
    }).toList();
  }

  Map<String, String> get _leaveNameById {
    return {
      for (final e in _leaveTypesById.entries)
        if (e.value.leaveName != null) e.key: e.value.leaveName!,
    };
  }

  @override
  void initState() {
    super.initState();
    _buildFinancialYears();
    _watchSalary();
    _initLeaveTypeStream();
    _initPackageStream();
    _initPrevPackageStream();
    _initLeavesStream();
  }

  @override
  void didUpdateWidget(covariant _LeaveDetailsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedEmp.id != widget.selectedEmp.id) {
      _leavesDataSub?.cancel();
      _initLeavesStream();
      _watchSalary();
    }
  }

  @override
  void dispose() {
    _leavesDataSub?.cancel();
    _leaveTypeSub?.cancel();
    _packagesSub?.cancel();
    _prevPackagesSub?.cancel();
    _salarySub?.cancel();
    super.dispose();
  }

  void _watchSalary() {
    _salarySub?.cancel();
    final firmId = Globals.firmDetails?.id;
    final empId = widget.selectedEmp.id;
    if (firmId == null || empId.isEmpty) {
      if (mounted) setState(() => _hasSalary = false);
      return;
    }
    final db = AppDatabase.instance;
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
              final hasSalary = isEmployeeSalaryConfigured(salaryRow);
              if (_hasSalary != hasSalary) {
                setState(() => _hasSalary = hasSalary);
              }
            });
  }

  void _buildFinancialYears() {
    final createdAt = Globals.firmDetails?.createdAt;
    if (createdAt == null) return;
    final now = DateTime.now();
    int startYear = FinancialYear.current.startYearOf(createdAt);
    int currentYear = FinancialYear.current.startYearOf(now);
    final years = <String>[];
    for (var y = startYear; y <= currentYear; y++) {
      years.add(FinancialYear.current.label(y));
    }
    setState(() {
      _financialYears = years;
      _selectedHistoryFY = years.isNotEmpty ? years.last : null;
    });
  }

  void _initLeaveTypeStream() {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;
    final db = AppDatabase.instance;
    _leaveTypeSub = (db.select(db.leaveTypes)
          ..where((t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false))
          ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
        .watch()
        .listen((rows) {
      if (mounted) {
        setState(() {
          _leaveTypesById = {for (final r in rows) r.id: r};
        });
      }
    });
  }

  void _initPackageStream() {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;
    final fy = _statusFY;
    final db = AppDatabase.instance;
    _packagesSub?.cancel();
    _packagesSub = (db.select(db.leavePackages)
          ..where(
            (t) =>
                t.firmId.equals(firmId) &
                t.fyYear.equals(fy) &
                t.rowDeleted.equals(false),
          ))
        .watch()
        .listen((rows) {
      if (!mounted) return;
      final byTypeId = <String, LeavePackage>{};
      for (final pkg in rows) {
        if (pkg.leaveTypeId != null) byTypeId[pkg.leaveTypeId!] = pkg;
      }
      setState(() => _packageByTypeId = byTypeId);
    });
  }

  void _initPrevPackageStream() {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;
    final fyS = _fyStartYear(_statusFY);
    final prevFyStart = fyS - 1;
    final prevFY = FinancialYear.current.label(prevFyStart);
    final db = AppDatabase.instance;
    _prevPackagesSub?.cancel();
    _prevPackagesSub = (db.select(db.leavePackages)
          ..where(
            (t) =>
                t.firmId.equals(firmId) &
                t.fyYear.equals(prevFY) &
                t.rowDeleted.equals(false),
          ))
        .watch()
        .listen((rows) {
      if (!mounted) return;
      final byTypeId = <String, LeavePackage>{};
      for (final pkg in rows) {
        if (pkg.leaveTypeId != null) byTypeId[pkg.leaveTypeId!] = pkg;
      }
      setState(() => _prevPackageByTypeId = byTypeId);
    });
  }

  void _initLeavesStream() {
    final userId = widget.selectedEmp.id;
    final db = AppDatabase.instance;
    _leavesDataSub = (db.select(db.leaves)
          ..where((t) => t.appliedById.equals(userId))
          ..where((t) => t.rowDeleted.equals(false))
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
        .watch()
        .listen((leaves) {
      if (mounted) setState(() => _leavesData = leaves);
    });
  }

  int _computeCarryForward(LeavePackage pkg) {
    if (pkg.unusedLeaveType != 'carry_forward') return 0;

    final prevPkg = _prevPackageByTypeId[pkg.leaveTypeId];
    if (prevPkg == null || prevPkg.unusedLeaveType != 'carry_forward') return 0;

    final fyS = _fyStartYear(_statusFY);
    final prevFyStart = fyS - 1;
    final expiryFyStart = prevFyStart + (prevPkg.carryForwardYears ?? 1);
    if (fyS > expiryFyStart) return 0;

    final prevTotal = prevPkg.numberOfDays?.toInt() ?? 0;
    final prevStart = FinancialYear.current.firstDay(prevFyStart);
    final prevEnd = FinancialYear.current.lastMoment(fyS - 1);

    final prevUsed = _leavesData.where((l) {
      if (l.status != 'Approved' || l.leaveTypeId != pkg.leaveTypeId) return false;
      final d = l.fromDate;
      return d != null && !d.isBefore(prevStart) && !d.isAfter(prevEnd);
    }).fold<int>(0, (sum, l) => sum + (l.numberOfDays?.toInt() ?? 1));
    return (prevTotal - prevUsed).clamp(0, prevTotal);
  }

  Future<void> _handleDeleteLeave(BuildContext context, Leave leave) async {
    if (!Globals.checkInternetWithToast()) return;
    final confirmed = await ConfirmationDialog.show(
      context: context,
      title: 'Delete Leave?',
      message: 'Are you sure you want to delete this leave application?',
      confirmText: 'Delete',
      isDestructive: true,
      icon: Icons.delete_outline_rounded,
      onConfirm: () {},
    );
    if (confirmed != true) return;
    await LocalToCloud.syncData(
      ops: [
        SyncOp(
          tableName: 'leaves',
          type: SyncType.delete,
          description: 'Deleted leave: ${leave.leaveTypeId}',
          data: {'id': leave.id},
        ),
      ],
      popOnSuccess: false,
    );
    if (context.mounted) {
      ToastService.show('Leave deleted successfully', type: ToastType.success);
    }
  }

  List<Widget> _intersperse(List<Widget> items, Widget separator) {
    final result = <Widget>[];
    for (var i = 0; i < items.length; i++) {
      result.add(items[i]);
      if (i < items.length - 1) result.add(separator);
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final packages = _applicablePackages;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SectionCard(
                  title: 'Leave Status · $_statusFY',
                  icon: Icons.event_note_rounded,
                  headerActions: [
                    if (_financialYears.isNotEmpty)
                      SizedBox(
                        width: 120,
                        child: CustomDropdown<String>(
                          value: _selectedHistoryFY,
                          hintText: 'FY Year',
                          validate: false,
                          fillColor: cs.outline.withValues(alpha: 0.15),
                          items: _financialYears
                              .map((fy) => DropdownMenuItem(value: fy, child: Text(fy)))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) {
                              setState(() => _selectedHistoryFY = v);
                              _initPackageStream();
                              _initPrevPackageStream();
                            }
                          },
                        ),
                      ),
                  ],
                  children: packages.isEmpty
                      ? [
                          Text(
                            'No leave configuration for $_statusFY',
                            style: textTheme.bodySmall?.copyWith(
                              color: cs.onSurface.withValues(alpha: 0.4),
                            ),
                          ),
                        ]
                      : _intersperse(
                          packages.map((pkg) {
                            final total = pkg.numberOfDays?.toInt() ?? 0;
                            final carryForward = _computeCarryForward(pkg);
                            final (fyFrom, fyTo) = _fyDateRange(_statusFY);
                            final used = _leavesData.where((l) {
                              if (l.status != 'Approved') return false;
                              if (l.leaveTypeId != pkg.leaveTypeId) return false;
                              final d = l.fromDate;
                              return d != null && !d.isBefore(fyFrom) && !d.isAfter(fyTo);
                            }).fold<int>(
                                0, (s, l) => s + (l.numberOfDays?.toInt() ?? 1));
                            final pending = _leavesData.where((l) {
                              final s = l.status ?? 'Pending';
                              if (s != 'Pending' && s != 'Submitted') return false;
                              if (l.leaveTypeId != pkg.leaveTypeId) return false;
                              final d = l.fromDate;
                              return d != null && !d.isBefore(fyFrom) && !d.isAfter(fyTo);
                            }).fold<int>(
                                0, (s, l) => s + (l.numberOfDays?.toInt() ?? 1));
                            final left =
                                (total + carryForward - used).clamp(0, total + carryForward);
                            return _LeaveCategoryRow(
                              package: pkg,
                              leaveName: _leaveNameById[pkg.leaveTypeId] ??
                                  pkg.leaveTypeId ??
                                  'Leave',
                              left: left,
                              used: used,
                              pending: pending,
                              carryForward: carryForward,
                              cs: cs,
                              textTheme: textTheme,
                            );
                          }).toList(),
                          Divider(
                            color: cs.outline.withValues(alpha: 0.3),
                            height: 20,
                          ),
                        ),
                ),
                const SizedBox(height: 24),
                SectionCard(
                  title: 'Leaves',
                  icon: Icons.history_rounded,
                  headerActions: [
                    SizedBox(
                      width: 120,
                      child: CustomDropdown<String>(
                        value: _selectedLeaveStatus,
                        hintText: 'Filter',
                        validate: false,
                        fillColor: cs.outline.withValues(alpha: 0.15),
                        items: const [
                          DropdownMenuItem(value: 'Pending', child: Text('Pending')),
                          DropdownMenuItem(value: 'All', child: Text('All')),
                        ],
                        onChanged: (v) {
                          if (v != null) setState(() => _selectedLeaveStatus = v);
                        },
                      ),
                    ),
                  ],
                  children: () {
                    final filtered = _selectedLeaveStatus == 'Pending'
                        ? _leavesData
                            .where((l) => l.status == 'Submitted' || l.status == 'Pending')
                            .toList()
                        : _leavesData;
                    if (filtered.isEmpty) {
                      return [
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _selectedLeaveStatus == 'Pending'
                                    ? Icons.pending_actions_outlined
                                    : Icons.beach_access_outlined,
                                size: 36,
                                color: cs.onSurface.withValues(alpha: 0.2),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                _selectedLeaveStatus == 'Pending'
                                    ? 'No pending leaves'
                                    : 'No leave records',
                                style: textTheme.bodySmall?.copyWith(
                                  color: cs.onSurface.withValues(alpha: 0.4),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ];
                    }
                    return _intersperse(
                      filtered
                          .map((leave) => LeaveDetailTile(
                                leave: leave,
                                leaveNameById: _leaveNameById,
                                onDelete: (leave.status == 'Submitted' ||
                                        leave.status == 'Pending')
                                    ? () => _handleDeleteLeave(context, leave)
                                    : null,
                              ))
                          .toList(),
                      Divider(color: cs.outline.withValues(alpha: 0.5), height: 24),
                    );
                  }(),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
//  Leave category row (uses LeavePackage for all config)
// ─────────────────────────────────────────────────────────────────────────────

class _LeaveCategoryRow extends StatelessWidget {
  final LeavePackage package;
  final String leaveName;
  final int left;
  final int used;
  final int pending;
  final int carryForward;
  final ColorScheme cs;
  final TextTheme textTheme;

  const _LeaveCategoryRow({
    required this.package,
    required this.leaveName,
    required this.left,
    required this.used,
    required this.pending,
    required this.carryForward,
    required this.cs,
    required this.textTheme,
  });

  Widget _statPill(String label, int value, Color color) {
    final dayText = value == 1 ? 'day' : 'days';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.22)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(
            '$value $dayText',
            style: textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w800,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: textTheme.labelSmall?.copyWith(
              color: color.withValues(alpha: 0.7),
              fontSize: 10,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _infoBadge(
      {required IconData icon, required String label, required Color color}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.2)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: color.withValues(alpha: 0.85)),
          const SizedBox(width: 4),
          Text(
            label,
            style: textTheme.labelSmall?.copyWith(
              color: color.withValues(alpha: 0.85),
              fontSize: 10,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  String _deductionLabel() {
    const when = 'monthly';
    if (package.amountDeductionType == 'custom' &&
        package.customDeductionAmount != null) {
      final perDay = package.customDeductionAmount!;
      if (used > 0) {
        final total = (perDay * used).toStringAsFixed(0);
        return '₹$total deducted ($used d × ₹${perDay.toStringAsFixed(0)}) · $when';
      }
      return '₹${perDay.toStringAsFixed(0)}/day · deducted $when';
    }
    return 'Per day salary deducted · $when${used > 0 ? ' ($used d taken)' : ''}';
  }

  String _carryForwardValidUpto() {
    final now = DateTime.now();
    final fyStart = FinancialYear.current.startYearOf(now);
    final years = package.carryForwardYears ?? 1;
    final expiryStart = fyStart + years - 1;
    return 'FY ${FinancialYear.current.label(expiryStart)}';
  }

  @override
  Widget build(BuildContext context) {
    final total = package.numberOfDays?.toInt() ?? 0;
    final hasExtras = package.deductMoney ||
        (package.monthlyCap && package.maxMonthlyCap != null);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.event_available_outlined, size: 14, color: cs.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      leaveName,
                      style: textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: cs.primary.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: cs.primary.withValues(alpha: 0.2)),
                    ),
                    child: Text(
                      '$total ${total == 1 ? 'day' : 'days'}',
                      style: textTheme.labelSmall?.copyWith(
                        color: cs.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (carryForward > 0) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.teal.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: Colors.teal.withValues(alpha: 0.3)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.forward_rounded,
                              size: 10, color: Colors.teal),
                          const SizedBox(width: 3),
                          Text(
                            '+$carryForward ${carryForward == 1 ? 'day' : 'days'} · valid upto ${_carryForwardValidUpto()}',
                            style: textTheme.labelSmall?.copyWith(
                              color: Colors.teal,
                              fontWeight: FontWeight.w700,
                              fontSize: 10,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            _statPill('Left', left, Colors.green),
            const SizedBox(width: 6),
            _statPill('Used', used, Colors.orange),
            const SizedBox(width: 6),
            _statPill('Pending', pending, cs.tertiary),
          ],
        ),
        if (hasExtras) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              if (package.monthlyCap && package.maxMonthlyCap != null)
                _infoBadge(
                  icon: Icons.calendar_month_outlined,
                  label: 'Max ${package.maxMonthlyCap} days/month',
                  color: cs.secondary,
                ),
              if (package.deductMoney)
                _infoBadge(
                  icon: Icons.remove_circle_outline_rounded,
                  label: _deductionLabel(),
                  color: Colors.red,
                ),
            ],
          ),
        ],
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
//  Leave detail tile (employee self-service view)
// ─────────────────────────────────────────────────────────────────────────────

class LeaveDetailTile extends StatelessWidget {
  final Leave leave;
  final VoidCallback? onDelete;
  final Map<String, String>? leaveNameById;

  const LeaveDetailTile({
    super.key,
    required this.leave,
    this.onDelete,
    this.leaveNameById,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final Color statusColor;
    switch (leave.status) {
      case 'Approved':
        statusColor = Colors.green;
      case 'Denied':
        statusColor = Colors.red;
      default:
        statusColor = Colors.orange;
    }

    final fmt = DateFormat('dd MMM yyyy');
    final from = leave.fromDate != null ? fmt.format(leave.fromDate!) : 'N/A';
    final upto = leave.uptoDate != null ? fmt.format(leave.uptoDate!) : 'N/A';
    final range = from == upto ? from : '$from – $upto';
    final days = leave.numberOfDays != null
        ? '${leave.numberOfDays!.toInt()} day${leave.numberOfDays!.toInt() == 1 ? '' : 's'}'
        : '';

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                leaveNameById?[leave.leaveTypeId] ??
                    leave.leaveTypeId ??
                    'Leave',
                style:
                    textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Icon(Icons.calendar_today_rounded,
                      size: 13,
                      color: cs.onSurface.withValues(alpha: 0.5)),
                  const SizedBox(width: 6),
                  Text(range,
                      style: textTheme.bodySmall?.copyWith(
                          color: cs.onSurface.withValues(alpha: 0.7))),
                  if (days.isNotEmpty) ...[
                    const SizedBox(width: 10),
                    Container(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: cs.primary.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(days,
                          style: textTheme.labelSmall?.copyWith(
                              color: cs.primary,
                              fontWeight: FontWeight.w600)),
                    ),
                  ],
                ],
              ),
              if (leave.leaveDetails != null && leave.leaveDetails!.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    leave.leaveDetails!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                        color: cs.onSurface.withValues(alpha: 0.55)),
                  ),
                ),
              if (leave.status == 'Denied' &&
                  leave.deniedReason != null &&
                  leave.deniedReason!.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    'Reason: ${leave.deniedReason!}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall
                        ?.copyWith(color: Colors.red.shade300),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: statusColor.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            leave.status ?? 'Pending',
            style: TextStyle(
                color: statusColor,
                fontSize: 12,
                fontWeight: FontWeight.w600),
          ),
        ),
        if (onDelete != null) ...[
          const SizedBox(width: 4),
          IconButton(
            onPressed: onDelete,
            icon: Icon(Icons.delete_outline_rounded,
                size: 18, color: cs.error),
            constraints: const BoxConstraints(),
            padding: const EdgeInsets.all(6),
            tooltip: 'Delete',
          ),
        ],
      ],
    );
  }
}
