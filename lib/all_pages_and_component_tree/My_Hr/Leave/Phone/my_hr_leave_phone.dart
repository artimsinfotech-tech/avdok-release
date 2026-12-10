import 'package:avdok/Global/functions/financial_year.dart';
import 'package:avdok/Global/widgets/app_back_button.dart';
import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/Components/section_card.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/functions/salary_helpers.dart';
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../services/globals.dart';
import '../Common/new_leave.dart';

/// Phone version of `MyHrLeaveWeb`.
///
/// Shows the logged-in employee's own leave: their applicable leave packages
/// for a financial year (left / used / pending, plus carry-forward) and their
/// leave history with a status filter. Approve / deny is intentionally absent —
/// an employee must never action their own leave. Deleting is offered only for
/// their own still-pending applications, matching the web page.
class MyHrLeavePhone extends StatefulWidget {
  const MyHrLeavePhone({super.key});

  @override
  State<MyHrLeavePhone> createState() => _MyHrLeavePhoneState();
}

class _MyHrLeavePhoneState extends State<MyHrLeavePhone> {
  AppUser? _currentAppUser;
  bool _userLoaded = false;
  StreamSubscription<List<AppUser>>? _userSub;

  List<String> _financialYears = const [];
  String? _selectedHistoryFY;
  String _selectedLeaveStatus = 'Pending';

  // leave_type: id → row
  Map<String, LeaveType> _leaveTypesById = {};
  StreamSubscription<List<LeaveType>>? _leaveTypeSub;

  // leave_package for the selected FY, keyed by leaveTypeId
  Map<String, LeavePackage> _packageByTypeId = {};
  StreamSubscription<List<LeavePackage>>? _packagesSub;

  // leave_package for the previous FY, keyed by leaveTypeId
  Map<String, LeavePackage> _prevPackageByTypeId = {};
  StreamSubscription<List<LeavePackage>>? _prevPackagesSub;

  List<Leave> _leavesData = const [];
  StreamSubscription<List<Leave>>? _leavesDataSub;
  StreamSubscription<PerEmpSalaryData?>? _salarySub;
  bool _hasSalary = false;

  String? get _userId => _currentAppUser?.id ?? Globals.userDetails?.id;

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

  /// Packages applicable to this employee for the selected FY.
  List<LeavePackage> get _applicablePackages {
    final empId = _userId;
    if (empId == null) return const [];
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

  Map<String, String> get _leaveNameById => {
        for (final e in _leaveTypesById.entries)
          if (e.value.leaveName != null) e.key: e.value.leaveName!,
      };

  @override
  void initState() {
    super.initState();
    _buildFinancialYears();
    _watchSalary();
    _initUserStream();
    _initLeaveTypeStream();
    _initPackageStream();
    _initPrevPackageStream();
    _initLeavesStream();
  }

  @override
  void dispose() {
    _userSub?.cancel();
    _leaveTypeSub?.cancel();
    _packagesSub?.cancel();
    _prevPackagesSub?.cancel();
    _leavesDataSub?.cancel();
    _salarySub?.cancel();
    super.dispose();
  }

  void _watchSalary() {
    _salarySub?.cancel();
    final firmId = Globals.firmDetails?.id;
    final empId = _userId;
    if (firmId == null || empId == null || empId.isEmpty) {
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
    final years = <String>[];
    if (createdAt != null) {
      final now = DateTime.now();
      final startYear =
          FinancialYear.current.startYearOf(createdAt);
      final currentYear = FinancialYear.current.startYearOf(now);
      for (var y = startYear; y <= currentYear; y++) {
        years.add(FinancialYear.current.label(y));
      }
    }
    _financialYears = years;
    _selectedHistoryFY = years.isNotEmpty ? years.last : null;
  }

  void _initUserStream() {
    final userId = Globals.userDetails?.id;
    if (userId == null) {
      _userLoaded = true;
      return;
    }
    final db = AppDatabase.instance;
    _userSub = (db.select(db.appUsers)
          ..where((u) => u.id.equals(userId))
          ..limit(1))
        .watch()
        .listen((rows) {
      if (!mounted) return;
      setState(() {
        _userLoaded = true;
        if (rows.isNotEmpty) {
          final wasNull = _currentAppUser == null;
          _currentAppUser = rows.first;
          if (wasNull) _watchSalary();
        }
      });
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
      if (!mounted) return;
      setState(() => _leaveTypesById = {for (final r in rows) r.id: r});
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
    final prevFyStart = _fyStartYear(_statusFY) - 1;
    final prevFY =
        FinancialYear.current.label(prevFyStart);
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
    final userId = Globals.userDetails?.id;
    if (userId == null) return;
    final db = AppDatabase.instance;
    _leavesDataSub = (db.select(db.leaves)
          ..where((t) =>
              t.appliedById.equals(userId) & t.rowDeleted.equals(false))
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
        .watch()
        .listen((leaves) {
      if (!mounted) return;
      setState(() => _leavesData = leaves);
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
      if (l.status != 'Approved' || l.leaveTypeId != pkg.leaveTypeId) {
        return false;
      }
      final d = l.fromDate;
      return d != null && !d.isBefore(prevStart) && !d.isAfter(prevEnd);
    }).fold<int>(0, (sum, l) => sum + (l.numberOfDays?.toInt() ?? 1));

    return (prevTotal - prevUsed).clamp(0, prevTotal);
  }

  Future<void> _openApplyLeave() async {
    if (!Globals.checkInternetWithToast()) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      // Keeps the sheet clear of the status bar / notch. Bottom padding is
      // left intact for the `SafeArea` inside [NewLeave] to consume.
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => NewLeave(
        onCreated: () => Navigator.pop(sheetContext),
      ),
    );
  }

  Future<void> _handleDeleteLeave(Leave leave) async {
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
    if (confirmed != true || !mounted) return;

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
    if (!mounted) return;
    ToastService.show('Leave deleted successfully', type: ToastType.success);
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
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final textTheme = theme.textTheme;

    return PhoneScaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        backgroundColor: cs.surface,
        elevation: 0,
        leading: const AppBackButton(iconSize: 20),
        // Same header treatment as My Attendance.
        title: Align(
          alignment: Alignment.centerRight,
          child: Text(
            'My Leave',
            style: textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: cs.onSurface,
            ),
          ),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _openApplyLeave,
        backgroundColor: cs.primary,
        foregroundColor: cs.onPrimary,
        icon: const Icon(Icons.add, size: 20),
        label: const Text(
          'Apply Leave',
          style: TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      body: _buildBody(cs, textTheme),
    );
  }

  Widget _buildBody(ColorScheme cs, TextTheme textTheme) {
    if (Globals.userDetails?.id == null) {
      return _emptyState(
        cs,
        textTheme,
        icon: Icons.person_off_outlined,
        message: 'No signed-in employee found',
      );
    }
    if (!_userLoaded && _currentAppUser == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_currentAppUser == null) {
      return _emptyState(
        cs,
        textTheme,
        icon: Icons.badge_outlined,
        message: 'Your employee profile is not available yet',
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildBalanceCard(cs, textTheme),
          const SizedBox(height: 16),
          _buildHistoryCard(cs, textTheme),
        ],
      ),
    );
  }

  Widget _buildBalanceCard(ColorScheme cs, TextTheme textTheme) {
    final packages = _applicablePackages;
    return SectionCard(
      icon: Icons.event_note_rounded,
      title: 'Leave Status · $_statusFY',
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
                if (v == null) return;
                setState(() => _selectedHistoryFY = v);
                _initPackageStream();
                _initPrevPackageStream();
              },
            ),
          ),
      ],
      children: packages.isEmpty
          ? [
              _cardEmpty(
                cs,
                textTheme,
                icon: Icons.event_busy_outlined,
                message: 'No leave configuration for $_statusFY',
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
                }).fold<int>(0, (s, l) => s + (l.numberOfDays?.toInt() ?? 1));

                final pending = _leavesData.where((l) {
                  final s = l.status ?? 'Pending';
                  if (s != 'Pending' && s != 'Submitted') return false;
                  if (l.leaveTypeId != pkg.leaveTypeId) return false;
                  final d = l.fromDate;
                  return d != null && !d.isBefore(fyFrom) && !d.isAfter(fyTo);
                }).fold<int>(0, (s, l) => s + (l.numberOfDays?.toInt() ?? 1));

                final left = (total + carryForward - used)
                    .clamp(0, total + carryForward);

                return _LeavePackageCard(
                  package: pkg,
                  leaveName: _leaveNameById[pkg.leaveTypeId] ??
                      pkg.leaveTypeId ??
                      'Leave',
                  left: left,
                  used: used,
                  pending: pending,
                  carryForward: carryForward,
                  statusFY: _statusFY,
                );
              }).toList(),
              Divider(color: cs.outline.withValues(alpha: 0.3), height: 22),
            ),
    );
  }

  Widget _buildHistoryCard(ColorScheme cs, TextTheme textTheme) {
    final isPendingFilter = _selectedLeaveStatus == 'Pending';
    final filtered = isPendingFilter
        ? _leavesData
            .where((l) => l.status == 'Submitted' || l.status == 'Pending')
            .toList()
        : _leavesData;

    return SectionCard(
      icon: Icons.history_rounded,
      title: 'Leaves',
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
      children: filtered.isEmpty
          ? [
              _cardEmpty(
                cs,
                textTheme,
                icon: isPendingFilter
                    ? Icons.pending_actions_outlined
                    : Icons.beach_access_outlined,
                message: isPendingFilter
                    ? 'No pending leaves'
                    : 'No leave records',
              ),
            ]
          : _intersperse(
              filtered
                  .map(
                    (leave) => _LeaveHistoryTile(
                      leave: leave,
                      leaveName: _leaveNameById[leave.leaveTypeId] ??
                          leave.leaveTypeId ??
                          'Leave',
                      // Own pending leave can be withdrawn, exactly as on web.
                      onDelete: (leave.status == 'Submitted' ||
                              leave.status == 'Pending')
                          ? () => _handleDeleteLeave(leave)
                          : null,
                    ),
                  )
                  .toList(),
              Divider(color: cs.outline.withValues(alpha: 0.5), height: 24),
            ),
    );
  }

  /// Centred placeholder for a [SectionCard] that has no rows to show.
  Widget _cardEmpty(
    ColorScheme cs,
    TextTheme textTheme, {
    required IconData icon,
    required String message,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 20),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 36, color: cs.onSurface.withValues(alpha: 0.2)),
            const SizedBox(height: 10),
            Text(
              message,
              textAlign: TextAlign.center,
              style: textTheme.bodySmall?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.4),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _emptyState(
    ColorScheme cs,
    TextTheme textTheme, {
    required IconData icon,
    required String message,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 44, color: cs.onSurface.withValues(alpha: 0.2)),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.5),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
//  Leave package card (phone layout of the web `_LeaveCategoryRow`)
// ─────────────────────────────────────────────────────────────────────────────

class _LeavePackageCard extends StatelessWidget {
  final LeavePackage package;
  final String leaveName;
  final int left;
  final int used;
  final int pending;
  final int carryForward;
  final String statusFY;

  const _LeavePackageCard({
    required this.package,
    required this.leaveName,
    required this.left,
    required this.used,
    required this.pending,
    required this.carryForward,
    required this.statusFY,
  });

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
    final fyStart = int.parse(statusFY.split('-').first);
    final years = package.carryForwardYears ?? 1;
    final expiryStart = fyStart + years - 1;
    return 'FY ${FinancialYear.current.label(expiryStart)}';
  }

  Widget _statPill(
    String label,
    int value,
    Color color,
    TextTheme textTheme,
  ) {
    final dayText = value == 1 ? 'day' : 'days';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.22)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$value $dayText',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w800,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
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

  Widget _infoBadge({
    required IconData icon,
    required String label,
    required Color color,
    required TextTheme textTheme,
  }) {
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
          Flexible(
            child: Text(
              label,
              style: textTheme.labelSmall?.copyWith(
                color: color.withValues(alpha: 0.85),
                fontSize: 10,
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
    final cs = theme.colorScheme;
    final textTheme = theme.textTheme;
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
              child: Text(
                leaveName,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: cs.onSurface,
                ),
              ),
            ),
            const SizedBox(width: 8),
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
          ],
        ),
        if (carryForward > 0) ...[
          const SizedBox(height: 6),
          _infoBadge(
            icon: Icons.forward_rounded,
            label:
                '+$carryForward ${carryForward == 1 ? 'day' : 'days'} carried · valid upto ${_carryForwardValidUpto()}',
            color: Colors.teal,
            textTheme: textTheme,
          ),
        ],
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(child: _statPill('Left', left, Colors.green, textTheme)),
            const SizedBox(width: 6),
            Expanded(child: _statPill('Used', used, Colors.orange, textTheme)),
            const SizedBox(width: 6),
            Expanded(
              child: _statPill('Pending', pending, cs.tertiary, textTheme),
            ),
          ],
        ),
        if (hasExtras) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              if (package.monthlyCap && package.maxMonthlyCap != null)
                _infoBadge(
                  icon: Icons.calendar_month_outlined,
                  label: 'Max ${package.maxMonthlyCap} days/month',
                  color: cs.secondary,
                  textTheme: textTheme,
                ),
              if (package.deductMoney)
                _infoBadge(
                  icon: Icons.remove_circle_outline_rounded,
                  label: _deductionLabel(),
                  color: Colors.red,
                  textTheme: textTheme,
                ),
            ],
          ),
        ],
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
//  Leave history tile (employee self-service — no approve / deny)
// ─────────────────────────────────────────────────────────────────────────────

class _LeaveHistoryTile extends StatelessWidget {
  final Leave leave;
  final String leaveName;
  final VoidCallback? onDelete;

  const _LeaveHistoryTile({
    required this.leave,
    required this.leaveName,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final textTheme = theme.textTheme;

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
    final dayCount = leave.numberOfDays?.toInt();
    final days = dayCount != null ? '$dayCount day${dayCount == 1 ? '' : 's'}' : '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                leaveName,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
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
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (onDelete != null)
              IconButton(
                onPressed: onDelete,
                icon: Icon(
                  Icons.delete_outline_rounded,
                  size: 18,
                  color: cs.error,
                ),
                constraints: const BoxConstraints(),
                padding: const EdgeInsets.all(6),
                visualDensity: VisualDensity.compact,
                tooltip: 'Delete',
              ),
          ],
        ),
        const SizedBox(height: 6),
        // Wrap (not a fixed Row) so the date range and day count reflow
        // instead of overflowing on narrow screens.
        Wrap(
          spacing: 10,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.calendar_today_rounded,
                  size: 13,
                  color: cs.onSurface.withValues(alpha: 0.5),
                ),
                const SizedBox(width: 6),
                Text(
                  range,
                  style: textTheme.bodySmall?.copyWith(
                    color: cs.onSurface.withValues(alpha: 0.7),
                  ),
                ),
              ],
            ),
            if (days.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  days,
                  style: textTheme.labelSmall?.copyWith(
                    color: cs.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
          ],
        ),
        if (leave.leaveDetails != null && leave.leaveDetails!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              leave.leaveDetails!,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodySmall?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.55),
              ),
            ),
          ),
        if (leave.status == 'Denied' &&
            leave.deniedReason != null &&
            leave.deniedReason!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Reason: ${leave.deniedReason!}',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodySmall?.copyWith(color: Colors.red.shade300),
            ),
          ),
      ],
    );
  }
}
