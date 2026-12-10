import 'package:avdok/Global/functions/financial_year.dart';
import 'dart:async';
import 'dart:convert';
import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../Global/Components/section_card.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/functions/salary_helpers.dart';
import '../../../../services/globals.dart';
import '../../../My_Hr/Leave/Common/new_leave.dart';

class LeaveDetailsPanel extends StatefulWidget {
  final AppUser selectedEmp;
  final List<GlobalApproval> employeeLeaves;
  final VoidCallback? onApplyLeave;

  /// When true a drag handle is shown above the header so the panel reads as a
  /// modal bottom sheet on phone layouts.
  final bool asBottomSheet;

  const LeaveDetailsPanel({
    super.key,
    required this.selectedEmp,
    required this.employeeLeaves,
    this.onApplyLeave,
    this.asBottomSheet = false,
  });

  @override
  State<LeaveDetailsPanel> createState() => _LeaveDetailsPanelState();
}

class _LeaveDetailsPanelState extends State<LeaveDetailsPanel>
    with SingleTickerProviderStateMixin {
  List<String> _financialYears = [];
  String? _selectedHistoryFY;
  late TabController _tabController;
  int _selectedTabIndex = 0;

  // leave_type: id → row
  Map<String, LeaveType> _leaveTypesById = {};
  StreamSubscription? _leaveTypeSub;

  // leave_package for current FY, keyed by leaveTypeId
  Map<String, LeavePackage> _packageByTypeId = {};
  StreamSubscription? _packagesSub;

  // leave_package for previous FY, keyed by leaveTypeId
  Map<String, LeavePackage> _prevPackageByTypeId = {};
  StreamSubscription? _prevPackagesSub;

  List<Leave> _leavesData = [];
  StreamSubscription? _leavesDataSub;
  StreamSubscription<Permission>? _permissionSub;
  StreamSubscription<PerEmpSalaryData?>? _salarySub;
  bool _canManageApproval = false;
  bool _hasSalary = false;

  bool get _isAdmin {
    final user = Globals.userDetails;
    return user?.admin == true || user?.adminAdvocate == true;
  }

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

  /// Packages applicable to the selected employee.
  List<LeavePackage> get _applicablePackages {
    final empId = widget.selectedEmp.id;
    return _packageByTypeId.values.where((pkg) {
      // Deduction type of leave is only shown if employee salary is set.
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
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(_handleTabSelection);
    _buildFinancialYears();
    _watchSalary();
    _initLeaveTypeStream();
    _initPackageStream();
    _initPrevPackageStream();
    _initLeavesStream();
    _permissionSub = watchUserPermission('leave').listen((permission) {
      if (!mounted) return;
      final canManageApproval = permission.hasManagesApproval;
      if (_canManageApproval == canManageApproval) return;
      setState(() => _canManageApproval = canManageApproval);
    });
  }

  void _handleTabSelection() {
    if (mounted && _selectedTabIndex != _tabController.index) {
      setState(() {
        _selectedTabIndex = _tabController.index;
      });
    }
  }

  @override
  void didUpdateWidget(covariant LeaveDetailsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedEmp.id != widget.selectedEmp.id) {
      _leavesDataSub?.cancel();
      _initLeavesStream();
      _watchSalary();
    }
  }

  @override
  void dispose() {
    _tabController.removeListener(_handleTabSelection);
    _tabController.dispose();
    _leavesDataSub?.cancel();
    _leaveTypeSub?.cancel();
    _packagesSub?.cancel();
    _prevPackagesSub?.cancel();
    _permissionSub?.cancel();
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

  Widget _buildBadge({required String label, required Color color}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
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
    _leaveTypeSub =
        (db.select(db.leaveTypes)
              ..where(
                (t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false),
              )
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
    _packagesSub =
        (db.select(db.leavePackages)..where(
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
    final prevFY =
        FinancialYear.current.label(prevFyStart);
    final db = AppDatabase.instance;
    _prevPackagesSub?.cancel();
    _prevPackagesSub =
        (db.select(db.leavePackages)..where(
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
    final db = AppDatabase.instance;
    _leavesDataSub =
        (db.select(db.leaves)
              ..where((t) => t.appliedById.equals(widget.selectedEmp.id))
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

    final prevUsed = _leavesData
        .where((l) {
          if (l.status != 'Approved' || l.leaveTypeId != pkg.leaveTypeId) {
            return false;
          }
          final d = l.fromDate;
          return d != null && !d.isBefore(prevStart) && !d.isAfter(prevEnd);
        })
        .fold<int>(0, (sum, l) => sum + (l.numberOfDays?.toInt() ?? 1));

    return (prevTotal - prevUsed).clamp(0, prevTotal);
  }

  Future<void> _handleApprove(BuildContext context, Leave leave) async {
    if (!Globals.checkInternetWithToast()) return;

    final confirmed = await ConfirmationDialog.show(
      context: context,
      title: 'Approve Leave?',
      message:
          'Are you sure you want to approve ${widget.selectedEmp.name ?? 'this employee'}\'s '
          '${_leaveNameById[leave.leaveTypeId] ?? leave.leaveTypeId ?? 'leave'} request?',
      confirmText: 'Approve',
      isDestructive: false,
      icon: Icons.check_circle_outline_rounded,
      onConfirm: () {},
    );
    if (confirmed != true) return;

    final ops = [
      SyncOp(
        tableName: 'leaves',
        type: SyncType.update,
        description: 'Approved leave: ${leave.leaveTypeId}',
        data: {
          'id': leave.id,
          'status': 'Approved',
          'approved_or_denied_by_id': Globals.userDetails?.id,
        },
      ),
    ];

    final applicant = leave.appliedById != null
        ? await (AppDatabase.instance.select(AppDatabase.instance.appUsers)
                ..where((u) => u.id.equals(leave.appliedById!))
                ..limit(1))
              .getSingleOrNull()
        : null;
    if (applicant?.userId != null) {
      ops.add(
        SyncOp(
          tableName: 'notifications',
          type: SyncType.insert,
          description: 'Leave approved notification',
          data: {
            'id': const Uuid().v4(),
            'title': 'Leave Approved',
            'text':
                'Your ${_leaveNameById[leave.leaveTypeId] ?? leave.leaveTypeId ?? 'leave'} '
                'request has been approved by ${Globals.userDetails?.name ?? 'admin'}.',
            'send_to': [applicant!.userId!],
            'route_page': 'my_hr_leave',
          },
        ),
      );
    }

    await LocalToCloud.syncData(ops: ops, popOnSuccess: false);
    if (context.mounted) {
      ToastService.show('Leave approved', type: ToastType.success);
    }
  }

  Future<void> _handleDeny(BuildContext context, Leave leave) async {
    if (!Globals.checkInternetWithToast()) return;

    final reasonController = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Deny Leave'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Reason for denying ${widget.selectedEmp.name ?? 'this employee'}\'s '
              '${_leaveNameById[leave.leaveTypeId] ?? leave.leaveTypeId ?? 'leave'} request:',
              style: Theme.of(ctx).textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            TextField(
              selectAllOnFocus: false,
              controller: reasonController,
              autofocus: true,
              maxLines: 3,
              textCapitalization: TextCapitalization.sentences,
              inputFormatters: [CapitalizeSentencesFormatter()],
              style: const TextStyle(fontSize: 12),
              decoration: InputDecoration(
                hintText: 'Enter reason (optional)',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, reasonController.text.trim()),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            child: const Text('Deny'),
          ),
        ],
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => reasonController.dispose(),
    );

    if (reason == null) return;

    final ops = [
      SyncOp(
        tableName: 'leaves',
        type: SyncType.update,
        description: 'Denied leave: ${leave.leaveTypeId}',
        data: {
          'id': leave.id,
          'status': 'Denied',
          'approved_or_denied_by_id': Globals.userDetails?.id,
          if (reason.isNotEmpty) 'denied_reason': reason,
        },
      ),
    ];

    final applicant = leave.appliedById != null
        ? await (AppDatabase.instance.select(AppDatabase.instance.appUsers)
                ..where((u) => u.id.equals(leave.appliedById!))
                ..limit(1))
              .getSingleOrNull()
        : null;
    if (applicant?.userId != null) {
      ops.add(
        SyncOp(
          tableName: 'notifications',
          type: SyncType.insert,
          description: 'Leave denied notification',
          data: {
            'id': const Uuid().v4(),
            'title': 'Leave Denied',
            'text': reason.isNotEmpty
                ? 'Your ${_leaveNameById[leave.leaveTypeId] ?? leave.leaveTypeId ?? 'leave'} '
                      'request was denied. Reason: $reason'
                : 'Your ${_leaveNameById[leave.leaveTypeId] ?? leave.leaveTypeId ?? 'leave'} '
                      'request has been denied by ${Globals.userDetails?.name ?? 'admin'}.',
            'send_to': [applicant!.userId!],
            'route_page': 'my_hr_leave',
          },
        ),
      );
    }

    await LocalToCloud.syncData(ops: ops, popOnSuccess: false);
    if (context.mounted) {
      ToastService.show('Leave denied', type: ToastType.error);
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

  List<Widget> _buildLeaveStatusContent({
    required List<LeavePackage> packages,
    required ColorScheme cs,
    required TextTheme textTheme,
  }) {
    if (packages.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Text(
            'No leave configuration for $_statusFY',
            style: textTheme.bodySmall?.copyWith(
              color: cs.onSurface.withValues(alpha: 0.4),
            ),
          ),
        ),
      ];
    }
    return _intersperse(
      packages.map((pkg) {
        final total = pkg.numberOfDays?.toInt() ?? 0;
        final carryForward = _computeCarryForward(pkg);
        final (fyFrom, fyTo) = _fyDateRange(_statusFY);
        final used = _leavesData
            .where((l) {
              if (l.status != 'Approved') return false;
              if (l.leaveTypeId != pkg.leaveTypeId) {
                return false;
              }
              final d = l.fromDate;
              return d != null && !d.isBefore(fyFrom) && !d.isAfter(fyTo);
            })
            .fold<int>(0, (s, l) => s + (l.numberOfDays?.toInt() ?? 1));
        final pending = _leavesData
            .where((l) {
              final s = l.status ?? 'Pending';
              if (s != 'Pending' && s != 'Submitted') {
                return false;
              }
              if (l.leaveTypeId != pkg.leaveTypeId) {
                return false;
              }
              final d = l.fromDate;
              return d != null && !d.isBefore(fyFrom) && !d.isAfter(fyTo);
            })
            .fold<int>(0, (s, l) => s + (l.numberOfDays?.toInt() ?? 1));
        final left = (total + carryForward - used).clamp(
          0,
          total + carryForward,
        );
        return _LeaveCategoryRow(
          package: pkg,
          leaveName:
              _leaveNameById[pkg.leaveTypeId] ?? pkg.leaveTypeId ?? 'Leave',
          left: left,
          used: used,
          pending: pending,
          carryForward: carryForward,
          cs: cs,
          textTheme: textTheme,
          isPhone: widget.asBottomSheet,
        );
      }).toList(),
      Divider(color: cs.outline.withValues(alpha: 0.3), height: 20),
    );
  }

  Widget _buildLeavesTabCard(
    BuildContext context, {
    required List<Leave> pendingLeaves,
    required List<Leave> historyLeaves,
    required ColorScheme cs,
    required TextTheme textTheme,
    bool isFixedHeight = false,
  }) {
    final showingPending = _selectedTabIndex == 0;
    final filtered = showingPending ? pendingLeaves : historyLeaves;

    Widget body;
    if (filtered.isEmpty) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                showingPending
                    ? Icons.pending_actions_outlined
                    : Icons.history_rounded,
                size: 36,
                color: cs.onSurface.withValues(alpha: 0.2),
              ),
              const SizedBox(height: 10),
              Text(
                showingPending ? 'No pending leaves' : 'No leave history found',
                style: textTheme.bodySmall?.copyWith(
                  color: cs.onSurface.withValues(alpha: 0.4),
                ),
              ),
            ],
          ),
        ),
      );
    } else if (isFixedHeight) {
      body = ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: filtered.length,
        separatorBuilder: (_, _) =>
            Divider(color: cs.outline.withValues(alpha: 0.5), height: 24),
        itemBuilder: (context, index) {
          final leave = filtered[index];
          final isPending =
              leave.status == 'Submitted' || leave.status == 'Pending';
          return LeaveDetailTile(
            leave: leave,
            leaveNameById: _leaveNameById,
            onApprove: isPending ? () => _handleApprove(context, leave) : null,
            onDeny: isPending ? () => _handleDeny(context, leave) : null,
          );
        },
      );
    } else {
      body = Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: _intersperse(
            filtered.map((leave) {
              final isPending =
                  leave.status == 'Submitted' || leave.status == 'Pending';
              return LeaveDetailTile(
                leave: leave,
                leaveNameById: _leaveNameById,
                onApprove: isPending
                    ? () => _handleApprove(context, leave)
                    : null,
                onDeny: isPending ? () => _handleDeny(context, leave) : null,
              );
            }).toList(),
            Divider(color: cs.outline.withValues(alpha: 0.5), height: 24),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: cs.outline.withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cs.outline.withValues(alpha: 0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(color: cs.outline.withValues(alpha: 0.5)),
              ),
            ),
            child: TabBar(
              controller: _tabController,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              dividerColor: Colors.transparent,
              overlayColor: WidgetStateProperty.all(Colors.transparent),
              labelColor: cs.primary,
              unselectedLabelColor: cs.onSurface.withValues(alpha: 0.6),
              indicatorColor: cs.primary,
              labelStyle: textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
              unselectedLabelStyle: textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w500,
              ),
              onTap: (index) {
                if (_selectedTabIndex != index) {
                  setState(() {
                    _selectedTabIndex = index;
                  });
                }
              },
              tabs: [
                Tab(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('Pending'),
                      if (pendingLeaves.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        _buildBadge(
                          label: '${pendingLeaves.length}',
                          color: Colors.orange,
                        ),
                      ],
                    ],
                  ),
                ),
                const Tab(text: 'History'),
              ],
            ),
          ),
          if (isFixedHeight) Expanded(child: body) else body,
        ],
      ),
    );
  }

  void _openAddLeaveDrawer() {
    if (!Globals.checkInternetWithToast()) return;

    if (widget.onApplyLeave != null) {
      widget.onApplyLeave!();
      return;
    }

    if (widget.asBottomSheet) {
      showNewLeaveSheet(context, employee: widget.selectedEmp);
      return;
    }

    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Add Leave',
      barrierColor: Colors.black.withValues(alpha: 0.4),
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: Colors.transparent,
            child: NewLeave(employee: widget.selectedEmp),
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        final curvedAnimation = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(1, 0),
            end: Offset.zero,
          ).animate(curvedAnimation),
          child: child,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final packages = _applicablePackages;
    final pendingLeaves = _leavesData
        .where((l) => l.status == 'Submitted' || l.status == 'Pending')
        .toList();
    final historyLeaves = _leavesData
        .where((l) => l.status != 'Submitted' && l.status != 'Pending')
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.asBottomSheet)
          Center(
            child: Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(top: 10, bottom: 2),
              decoration: BoxDecoration(
                color: cs.onSurfaceVariant.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        // Panel header
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: cs.outline.withValues(alpha: 0.8)),
            ),
          ),
          child: Row(
            children: [
              Icon(Icons.description_outlined, color: cs.tertiary, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '${widget.selectedEmp.name ?? 'Employee'}\'s Leaves',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (_financialYears.isNotEmpty)
                Container(
                  width: 130,
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: cs.outline.withValues(alpha: 0.6),
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: CustomDropdown<String>(
                    value: _selectedHistoryFY,
                    hintText: 'FY Year',
                    validate: false,
                    fillColor: cs.outline.withValues(alpha: 0.15),
                    items: _financialYears
                        .map(
                          (fy) => DropdownMenuItem(value: fy, child: Text(fy)),
                        )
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
              if (_isAdmin) ...[
                if (_financialYears.isNotEmpty) const SizedBox(width: 12),
                ElevatedButton.icon(
                  onPressed: () {
                    if (!Globals.checkInternetWithToast()) return;
                    _openAddLeaveDrawer();
                  },
                  icon: Icon(
                    Icons.add_rounded,
                    size: 18,
                    color: cs.brightness == Brightness.light
                        ? Colors.white
                        : Colors.black,
                  ),
                  label: Text(
                    'Add Leave',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: cs.brightness == Brightness.light
                          ? Colors.white
                          : Colors.black,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: cs.brightness == Brightness.light
                        ? Colors.black
                        : Colors.white,
                    foregroundColor: cs.brightness == Brightness.light
                        ? Colors.white
                        : Colors.black,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),

        // Body: fixed-height layout on desktop, scrollable on phone sheet
        Expanded(
          child: widget.asBottomSheet
              ? SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SectionCard(
                        title: 'Leave Status · $_statusFY',
                        icon: Icons.event_note_rounded,
                        children: _buildLeaveStatusContent(
                          packages: packages,
                          cs: cs,
                          textTheme: textTheme,
                        ),
                      ),
                      const SizedBox(height: 20),
                      _buildLeavesTabCard(
                        context,
                        pendingLeaves: pendingLeaves,
                        historyLeaves: historyLeaves,
                        cs: cs,
                        textTheme: textTheme,
                        isFixedHeight: false,
                      ),
                    ],
                  ),
                )
              : Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: 235,
                        child: SectionCard(
                          title: 'Leave Status · $_statusFY',
                          icon: Icons.event_note_rounded,
                          children: [
                            Expanded(
                              child: SingleChildScrollView(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: _buildLeaveStatusContent(
                                    packages: packages,
                                    cs: cs,
                                    textTheme: textTheme,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      Expanded(
                        child: _buildLeavesTabCard(
                          context,
                          pendingLeaves: pendingLeaves,
                          historyLeaves: historyLeaves,
                          cs: cs,
                          textTheme: textTheme,
                          isFixedHeight: true,
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}

/// Phone entry point: opens [LeaveDetailsPanel] for [selectedEmp] as a
/// full-height modal bottom sheet instead of the desktop side panel.
void showLeaveDetailsSheet(
  BuildContext context, {
  required AppUser selectedEmp,
  required List<GlobalApproval> employeeLeaves,
  VoidCallback? onApplyLeave,
}) {
  FocusManager.instance.primaryFocus?.unfocus();
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (context) {
      final cs = Theme.of(context).colorScheme;
      return FractionallySizedBox(
        heightFactor: 1,
        child: Container(
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(20),
              topRight: Radius.circular(20),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: SafeArea(
            child: LeaveDetailsPanel(
              selectedEmp: selectedEmp,
              employeeLeaves: employeeLeaves,
              onApplyLeave: onApplyLeave,
              asBottomSheet: true,
            ),
          ),
        ),
      );
    },
  );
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

  /// Phone layouts stack the name, totals and stat pills vertically; every
  /// other form factor keeps the original single-line row.
  final bool isPhone;

  const _LeaveCategoryRow({
    required this.package,
    required this.leaveName,
    required this.left,
    required this.used,
    required this.pending,
    required this.carryForward,
    required this.cs,
    required this.textTheme,
    this.isPhone = false,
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

  Widget _infoBadge({
    required IconData icon,
    required String label,
    required Color color,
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

  /// Total allocated days badge, shared by both layouts.
  Widget _totalBadge(int total) {
    return Container(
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
    );
  }

  /// Carry-forward badge, shared by both layouts.
  Widget _carryForwardBadge() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.teal.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: Colors.teal.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.forward_rounded, size: 10, color: Colors.teal),
          const SizedBox(width: 3),
          Flexible(
            child: Text(
              '+$carryForward ${carryForward == 1 ? 'day' : 'days'} · valid upto ${_carryForwardValidUpto()}',
              style: textTheme.labelSmall?.copyWith(
                color: Colors.teal,
                fontWeight: FontWeight.w700,
                fontSize: 10,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  /// Phone header: name and allocation on the first line, carry-forward on its
  /// own line, then the three stat pills split evenly across the full width.
  List<Widget> _phoneHeader(int total) {
    return [
      Row(
        children: [
          Icon(Icons.event_available_outlined, size: 14, color: cs.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              leaveName,
              style: textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: cs.onSurface,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 6),
          _totalBadge(total),
        ],
      ),
      if (carryForward > 0) ...[
        const SizedBox(height: 6),
        Row(children: [Flexible(child: _carryForwardBadge())]),
      ],
      const SizedBox(height: 10),
      Row(
        children: [
          Expanded(child: _statPill('Left', left, Colors.green)),
          const SizedBox(width: 6),
          Expanded(child: _statPill('Used', used, Colors.orange)),
          const SizedBox(width: 6),
          Expanded(child: _statPill('Pending', pending, cs.tertiary)),
        ],
      ),
    ];
  }

  /// Original single-line layout, kept as-is for tablet/desktop/web.
  Widget _wideHeader(int total) {
    return Row(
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
              _totalBadge(total),
              if (carryForward > 0) ...[
                const SizedBox(width: 6),
                _carryForwardBadge(),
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
    );
  }

  @override
  Widget build(BuildContext context) {
    final total = package.numberOfDays?.toInt() ?? 0;
    final hasExtras = package.deductMoney ||
        (package.monthlyCap && package.maxMonthlyCap != null);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (isPhone) ..._phoneHeader(total) else _wideHeader(total),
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
//  Leave detail tile (admin / manager view with approve / deny buttons)
// ─────────────────────────────────────────────────────────────────────────────

class LeaveDetailTile extends StatefulWidget {
  final Leave leave;
  final VoidCallback? onApprove;
  final VoidCallback? onDeny;
  final Map<String, String>? leaveNameById;

  const LeaveDetailTile({
    super.key,
    required this.leave,
    this.onApprove,
    this.onDeny,
    this.leaveNameById,
  });

  @override
  State<LeaveDetailTile> createState() => _LeaveDetailTileState();
}

class _LeaveDetailTileState extends State<LeaveDetailTile> {
  StreamSubscription<Permission>? _permSub;
  bool _canManagesApproval = false;

  @override
  void initState() {
    super.initState();
    _permSub = watchUserPermission('leave').listen((p) {
      if (!mounted) return;
      setState(() => _canManagesApproval = p.hasManagesApproval);
    });
  }

  @override
  void dispose() {
    _permSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final Color statusColor;
    switch (widget.leave.status) {
      case 'Approved':
        statusColor = Colors.green;
      case 'Denied':
        statusColor = Colors.red;
      default:
        statusColor = Colors.orange;
    }

    final fmt = DateFormat('dd MMM yyyy');
    final from = widget.leave.fromDate != null
        ? fmt.format(widget.leave.fromDate!)
        : 'N/A';
    final upto = widget.leave.uptoDate != null
        ? fmt.format(widget.leave.uptoDate!)
        : 'N/A';
    final range = from == upto ? from : '$from – $upto';
    final days = widget.leave.numberOfDays != null
        ? '${widget.leave.numberOfDays!.toInt()} day${widget.leave.numberOfDays!.toInt() == 1 ? '' : 's'}'
        : '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.leaveNameById?[widget.leave.leaveTypeId] ??
                        widget.leave.leaveTypeId ??
                        'Leave',
                    style: textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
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
                      if (days.isNotEmpty) ...[
                        const SizedBox(width: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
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
                    ],
                  ),
                  if (widget.leave.leaveDetails != null &&
                      widget.leave.leaveDetails!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        widget.leave.leaveDetails!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall?.copyWith(
                          color: cs.onSurface.withValues(alpha: 0.55),
                        ),
                      ),
                    ),
                  if (widget.leave.status == 'Denied' &&
                      widget.leave.deniedReason != null &&
                      widget.leave.deniedReason!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        'Reason: ${widget.leave.deniedReason!}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall?.copyWith(
                          color: Colors.red.shade300,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: statusColor.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                widget.leave.status ?? 'Pending',
                style: TextStyle(
                  color: statusColor,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        if ((_canManagesApproval ||
                Globals.userDetails?.admin == true ||
                Globals.userDetails?.adminAdvocate == true) &&
            (widget.leave.status == 'Pending' ||
                widget.leave.status == 'Submitted')) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 32,
                  child: ElevatedButton.icon(
                    onPressed: widget.onApprove,
                    icon: const Icon(Icons.check_circle_outline, size: 16),
                    label: const Text(
                      'Approve',
                      style: TextStyle(fontSize: 12),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.green.withValues(alpha: 0.1),
                      foregroundColor: Colors.green,
                      elevation: 0,
                      shadowColor: Colors.transparent,
                      side: const BorderSide(color: Colors.green),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SizedBox(
                  height: 32,
                  child: ElevatedButton.icon(
                    onPressed: widget.onDeny,
                    icon: const Icon(Icons.cancel_outlined, size: 16),
                    label: const Text('Deny', style: TextStyle(fontSize: 12)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.red.withValues(alpha: 0.1),
                      foregroundColor: Colors.red,
                      elevation: 0,
                      shadowColor: Colors.transparent,
                      side: const BorderSide(color: Colors.red),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
