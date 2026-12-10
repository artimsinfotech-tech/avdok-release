import 'package:avdok/Global/functions/financial_year.dart';
import 'dart:async';
import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:rxdart/rxdart.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:uuid/uuid.dart';
import 'add_or_edit_leave_config.dart';
import '../../../../Global/Components/section_card.dart';
import '../../../../database/database.dart'
    show AppDatabase, AppUser, DesignationData, LeavePackage;
import '../../../../database/local_to_cloud.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/functions/notification_recipients.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/file_viewer.dart' show storageImageProvider;
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../services/designation_service.dart';
import '../../../../services/globals.dart';
import '../../../../services/user_service.dart';

class LeaveConfiguration extends StatefulWidget {
  const LeaveConfiguration({super.key, this.asBottomSheet = false});

  /// When true the panel renders full-width with a drag handle and rounded
  /// top corners, suitable for [showModalBottomSheet] on phone layouts.
  final bool asBottomSheet;

  @override
  State<LeaveConfiguration> createState() => _LeaveConfigurationState();
}

class _LeaveConfigurationState extends State<LeaveConfiguration> {
  List<LeavePackage> _packages = [];
  Map<String, String> _leaveTypeNames = {}; // id → leaveName
  StreamSubscription? _packageSub;
  StreamSubscription? _leaveTypeSub;

  List<String> _financialYears = [];
  late String _selectedFY;

  String get _currentFY {
    final now = DateTime.now();
    final startYear = FinancialYear.current.startYearOf(now);
    return FinancialYear.current.label(startYear);
  }

  List<String> _buildFYList() {
    final createdAt = Globals.firmDetails?.createdAt;
    final now = DateTime.now();
    final int firstYear;
    if (createdAt != null) {
      firstYear = FinancialYear.current.startYearOf(createdAt);
    } else {
      firstYear = FinancialYear.current.startYearOf(now);
    }
    final currentYear = FinancialYear.current.startYearOf(now);
    return [
      for (var y = firstYear; y <= currentYear; y++)
        FinancialYear.current.label(y),
    ];
  }

  @override
  void initState() {
    super.initState();
    _financialYears = _buildFYList();
    _selectedFY = _currentFY;
    _initStreams();
  }

  void _initStreams() {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;
    final db = AppDatabase.instance;

    _leaveTypeSub =
        (db.select(db.leaveTypes)..where(
              (t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false),
            ))
            .watch()
            .listen((rows) {
              if (mounted) {
                setState(() {
                  _leaveTypeNames = {
                    for (final r in rows)
                      if (r.leaveName != null) r.id: r.leaveName!,
                  };
                });
              }
            });

    _subscribePackages(firmId);
  }

  void _subscribePackages(String firmId) {
    _packageSub?.cancel();
    final db = AppDatabase.instance;
    _packageSub =
        (db.select(db.leavePackages)
              ..where(
                (t) =>
                    t.firmId.equals(firmId) &
                    t.fyYear.equals(_selectedFY) &
                    t.rowDeleted.equals(false),
              )
              ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
            .watch()
            .listen((rows) {
              if (mounted) setState(() => _packages = rows);
            });
  }

  void _onFYChanged(String fy) {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;
    setState(() => _selectedFY = fy);
    _subscribePackages(firmId);
  }

  @override
  void dispose() {
    _packageSub?.cancel();
    _leaveTypeSub?.cancel();
    super.dispose();
  }

  Future<void> _addLeaveConfig() async {
    if (!Globals.checkInternetWithToast()) return;
    if (widget.asBottomSheet) {
      await showAddNewLeaveSheet(context, fyYear: _selectedFY);
    } else {
      await showAddNewLeaveDialog(context, fyYear: _selectedFY);
    }
  }

  Future<void> _editLeaveConfig(LeavePackage item) async {
    if (!Globals.checkInternetWithToast()) return;
    final data = LeaveConfigData.fromLeavePackage(item);
    if (widget.asBottomSheet) {
      await showAddNewLeaveSheet(context, initialData: data);
    } else {
      await showAddNewLeaveDialog(context, initialData: data);
    }
  }

  Future<void> _removeLeaveConfig(LeavePackage item) async {
    if (!Globals.checkInternetWithToast()) return;
    final db = AppDatabase.instance;

    // Warn if any leaves reference this leave_type_id in the current FY
    final affectedLeaves =
        await (db.select(db.leaves)..where(
              (l) =>
                  l.leaveTypeId.equalsNullable(item.leaveTypeId) &
                  l.rowDeleted.equals(false),
            ))
            .get();

    final leaveName = _leaveTypeNames[item.leaveTypeId] ?? 'this leave type';
    final String message;
    if (affectedLeaves.isEmpty) {
      message =
          'Are you sure you want to remove the config for "$leaveName" (${item.fyYear})?';
    } else {
      final count = affectedLeaves.length;
      message =
          'Are you sure you want to remove the config for "$leaveName" (${item.fyYear})?\n\n'
          'There ${count == 1 ? 'is' : 'are'} $count leave application${count == 1 ? '' : 's'} '
          'linked to this leave type. Those applications will remain but will no longer '
          'be associated with a package.';
    }

    if (!mounted) return;
    ConfirmationDialog.show(
      context: context,
      title: 'Remove Leave Config',
      message: message,
      confirmText: 'Remove',
      isDestructive: true,
      icon: Icons.delete_outline_rounded,
      onConfirm: () => _doDelete(item),
    );
  }

  Future<void> _doDelete(LeavePackage item) async {
    if (!mounted) return;
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;

    final permission = await userPermission('leave_package');
    final user = Globals.userDetails;
    final isAdmin =
        user?.admin == true ||
        user?.adminAdvocate == true ||
        user?.designationId == null;

    if (!mounted) return;

    final leaveName = _leaveTypeNames[item.leaveTypeId] ?? 'leave type config';
    final bool canDelete = permission.hasCanDelete;
    final bool deleteNeedsApproval = permission.hasDeleteNeedsApproval;

    if (isAdmin || (canDelete && !deleteNeedsApproval)) {
      await LocalToCloud.syncData(
        context: context,
        ops: [
          SyncOp(
            tableName: 'leave_package',
            type: SyncType.delete,
            description:
                'Deleted leave config for "$leaveName" (${item.fyYear})',
            data: {'id': item.id, 'firm_id': firmId},
          ),
        ],
        onPop: () =>
            ToastService.show('Leave config removed', type: ToastType.success),
      );
    } else if (canDelete && deleteNeedsApproval) {
      final recipientIds = await getApprovalRecipients('leave_package');
      final ops = <SyncOp>[
        SyncOp(
          tableName: 'global_approval',
          type: SyncType.insert,
          description: 'Leave config delete request: $leaveName',
          data: {
            'id': _uuid(),
            'description': 'Delete Leave Config: $leaveName (${item.fyYear})',
            'approval_type': 'Delete',
            'status': 'Pending',
            'action_by': user!.id,
            'firm_id': firmId,
            'table_name': 'leave_package',
            'update_or_delete_row_id': item.id,
          },
        ),
      ];
      if (recipientIds.isNotEmpty) {
        ops.add(
          SyncOp(
            tableName: 'notifications',
            type: SyncType.insert,
            data: {
              'id': _uuid(),
              'title': 'Leave Config Delete Request',
              'text':
                  'A request to delete leave config for "$leaveName" was submitted by ${user.name ?? 'Employee'}.',
              'route_page': 'notifications',
              'send_to': jsonEncode(recipientIds),
            },
          ),
        );
      }
      if (mounted) {
        await LocalToCloud.syncData(
          context: context,
          ops: ops,
          onPop: () => ToastService.show(
            'Delete request sent for approval',
            type: ToastType.success,
          ),
        );
      }
    } else {
      ToastService.show(
        'You do not have permission to delete leave configs',
        type: ToastType.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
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
            // ── Header ──────────────────────────────────────────────────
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
                            'Leave Packages',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            '${FinancialYear.current.monthsLabel} financial year',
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

            // ── Body ────────────────────────────────────────────────────
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_financialYears.length > 1) ...[
                      CustomDropdown<String>(
                        value: _selectedFY,
                        hintText: 'Financial Year',
                        validate: false,
                        isRequired: false,
                        items: _financialYears
                            .map(
                              (fy) => DropdownMenuItem<String>(
                                value: fy,
                                child: Text('FY $fy'),
                              ),
                            )
                            .toList(),
                        onChanged: (v) {
                          if (v != null) _onFYChanged(v);
                        },
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (_packages.isNotEmpty) ...[
                      ...List.generate(_packages.length, (i) {
                        final pkg = _packages[i];
                        return Padding(
                          padding: EdgeInsets.only(
                            bottom: i < _packages.length - 1 ? 16 : 0,
                          ),
                          child: _LeaveEntry(
                            key: ValueKey(pkg.id),
                            item: pkg,
                            leaveName:
                                _leaveTypeNames[pkg.leaveTypeId] ??
                                pkg.leaveTypeId ??
                                'Leave',
                            theme: theme,
                            colorScheme: colorScheme,
                            onEdit: () => _editLeaveConfig(pkg),
                            onRemove: () => _removeLeaveConfig(pkg),
                          ),
                        );
                      }),
                      const SizedBox(height: 16),
                    ],

                    if (_packages.isEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          vertical: 48,
                          horizontal: 24,
                        ),
                        child: Column(
                          children: [
                            Icon(
                              Icons.event_busy_rounded,
                              size: 48,
                              color: colorScheme.onSurfaceVariant.withValues(
                                alpha: 0.35,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              'No leave configs for $_currentFY',
                              style: theme.textTheme.bodyLarge?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Add leave configurations for your organisation',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant.withValues(
                                  alpha: 0.6,
                                ),
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      ),

                    OutlinedButton.icon(
                      onPressed: _addLeaveConfig,
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: Text(
                        _packages.isEmpty ? 'Add Leave Config' : 'Add More',
                      ),
                      style:
                          OutlinedButton.styleFrom(
                            foregroundColor: colorScheme.primary,
                            side: BorderSide(
                              color: colorScheme.primary.withValues(alpha: 0.3),
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ).copyWith(
                            mouseCursor: WidgetStateProperty.all(
                              SystemMouseCursors.click,
                            ),
                          ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _uuid() => const Uuid().v4();

// ─────────────────────────────────────────────────────────────────────────────
//  Single package entry card
// ─────────────────────────────────────────────────────────────────────────────

class _LeaveEntry extends StatelessWidget {
  const _LeaveEntry({
    super.key,
    required this.item,
    required this.leaveName,
    required this.theme,
    required this.colorScheme,
    required this.onEdit,
    required this.onRemove,
  });

  final LeavePackage item;
  final String leaveName;
  final ThemeData theme;
  final ColorScheme colorScheme;
  final VoidCallback onEdit;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final cs = colorScheme;

    final deductLabel = item.deductMoney
        ? 'Every Month · '
              '${item.amountDeductionType == 'custom' ? '₹${item.customDeductionAmount?.toStringAsFixed(0) ?? ''}' : 'Per day salary'}'
        : '—';

    return SectionCard(
      title: leaveName,
      icon: Icons.event_available_outlined,
      headerActions: [
        IconButton(
          onPressed: onEdit,
          icon: Icon(Icons.edit_outlined, size: 18, color: cs.primary),
          tooltip: 'Edit config',
          style: IconButton.styleFrom(
            padding: const EdgeInsets.all(6),
            minimumSize: const Size(32, 32),
            foregroundColor: cs.primary,
            backgroundColor: cs.primary.withValues(alpha: 0.08),
          ),
        ),
        const SizedBox(width: 6),
        IconButton(
          onPressed: onRemove,
          icon: Icon(Icons.delete_outline_rounded, size: 18, color: cs.error),
          tooltip: 'Remove config',
          style: IconButton.styleFrom(
            padding: const EdgeInsets.all(6),
            minimumSize: const Size(32, 32),
            foregroundColor: cs.error,
            backgroundColor: cs.error.withValues(alpha: 0.08),
          ),
        ),
      ],
      children: [
        _infoRow(
          cs,
          icon: Icons.format_list_numbered_rounded,
          label: 'Number of Days',
          value: item.numberOfDays != null
              ? item.numberOfDays!.toStringAsFixed(0)
              : '—',
        ),
        const SizedBox(height: 10),

        // Monthly cap
        _toggleInfoRow(
          cs,
          icon: Icons.calendar_month_outlined,
          label: 'Monthly Cap',
          active: item.monthlyCap,
          detail: item.monthlyCap && item.maxMonthlyCap != null
              ? 'Max ${item.maxMonthlyCap} days/month'
              : null,
        ),
        const SizedBox(height: 10),

        // Applicable employees
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.people_outline_rounded,
              size: 15,
              color: cs.onSurfaceVariant.withValues(alpha: 0.6),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: item.assignedToAll
                  ? Row(
                      children: [
                        Text(
                          'Applicable Employees: ',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: cs.primary.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: cs.primary.withValues(alpha: 0.3),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.people_rounded,
                                size: 12,
                                color: cs.primary,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'All',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: cs.primary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    )
                  : _CustomEmployeeList(
                      theme: theme,
                      cs: cs,
                      assignedIds: List<String>.from(
                        jsonDecode(
                              item.customAssignedTo.isNotEmpty
                                  ? item.customAssignedTo
                                  : '[]',
                            )
                            as List,
                      ),
                    ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Divider(color: cs.outline.withValues(alpha: 0.5), height: 1),
        const SizedBox(height: 10),

        _toggleInfoRow(
          cs,
          icon: Icons.remove_circle_outline_rounded,
          label: 'Deduct money',
          active: item.deductMoney,
          detail: item.deductMoney ? deductLabel : null,
        ),
        const SizedBox(height: 10),
        Divider(color: cs.outline.withValues(alpha: 0.5), height: 1),
        const SizedBox(height: 10),

        _infoRow(
          cs,
          icon: Icons.event_repeat_rounded,
          label: 'Unused leave policy',
          value: item.unusedLeaveType == 'carry_forward'
              ? 'Carry Forward · ${item.carryForwardYears ?? 1} ${(item.carryForwardYears ?? 1) == 1 ? 'Year' : 'Years'}'
              : 'None',
        ),
        const SizedBox(height: 10),
        Divider(color: cs.outline.withValues(alpha: 0.5), height: 1),
        const SizedBox(height: 10),

        _toggleInfoRow(
          cs,
          icon: Icons.history_rounded,
          label: 'Past date submission',
          active: item.allowPastDate,
        ),
      ],
    );
  }

  Widget _infoRow(
    ColorScheme cs, {
    required IconData icon,
    required String label,
    required String value,
  }) {
    return Row(
      children: [
        Icon(icon, size: 15, color: cs.onSurfaceVariant.withValues(alpha: 0.6)),
        const SizedBox(width: 8),
        Text(
          '$label: ',
          style: theme.textTheme.bodySmall?.copyWith(
            color: cs.onSurfaceVariant.withValues(alpha: 0.7),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: cs.onSurface,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  Widget _toggleInfoRow(
    ColorScheme cs, {
    required IconData icon,
    required String label,
    required bool active,
    String? detail,
  }) {
    return Row(
      children: [
        Icon(
          icon,
          size: 15,
          color: active
              ? cs.tertiary
              : cs.onSurfaceVariant.withValues(alpha: 0.4),
        ),
        const SizedBox(width: 8),
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: cs.onSurfaceVariant.withValues(alpha: 0.7),
          ),
        ),
        const SizedBox(width: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: active
                ? cs.tertiary.withValues(alpha: 0.1)
                : cs.outline.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            active ? 'Yes' : 'No',
            style: theme.textTheme.labelSmall?.copyWith(
              color: active
                  ? cs.tertiary
                  : cs.onSurfaceVariant.withValues(alpha: 0.5),
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if (detail != null) ...[
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              '· $detail',
              style: theme.textTheme.bodySmall?.copyWith(
                color: cs.onSurfaceVariant.withValues(alpha: 0.6),
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
//  Custom assigned employee chips
// ─────────────────────────────────────────────────────────────────────────────

class _CustomEmployeeList extends StatelessWidget {
  const _CustomEmployeeList({
    required this.theme,
    required this.cs,
    required this.assignedIds,
  });

  final ThemeData theme;
  final ColorScheme cs;
  final List<String> assignedIds;

  @override
  Widget build(BuildContext context) {
    if (assignedIds.isEmpty) {
      return Text(
        'Applicable Employees: —',
        style: theme.textTheme.bodySmall?.copyWith(
          color: cs.onSurfaceVariant.withValues(alpha: 0.7),
        ),
      );
    }
    return StreamBuilder<(List<AppUser>, List<DesignationData>)>(
      stream: CombineLatestStream.combine2(
        UserService.streamUsers(),
        DesignationService.streamDesignations(),
        (a, b) => (a, b),
      ),
      builder: (context, snapshot) {
        final users = snapshot.data?.$1 ?? [];
        final designations = snapshot.data?.$2 ?? [];
        final matched = assignedIds
            .map((id) => users.where((u) => u.id == id).firstOrNull)
            .whereType<AppUser>()
            .toList();

        if (matched.isEmpty) {
          return Text(
            'Applicable Employees: —',
            style: theme.textTheme.bodySmall?.copyWith(
              color: cs.onSurfaceVariant.withValues(alpha: 0.7),
            ),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Applicable Employees',
              style: theme.textTheme.bodySmall?.copyWith(
                color: cs.onSurfaceVariant.withValues(alpha: 0.7),
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: matched.map((user) {
                final dsgName = designations
                    .where((d) => d.id == user.designationId)
                    .firstOrNull
                    ?.designationName;
                return Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: cs.outline.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircleAvatar(
                        radius: 12,
                        backgroundColor: cs.primary.withValues(alpha: 0.1),
                        backgroundImage:
                            user.userImage != null && user.userImage!.isNotEmpty
                            ? storageImageProvider(user.userImage!)
                            : null,
                        child: user.userImage == null || user.userImage!.isEmpty
                            ? Icon(Icons.person, size: 12, color: cs.primary)
                            : null,
                      ),
                      const SizedBox(width: 6),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            user.name ?? user.email ?? 'Unknown',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: cs.onSurface,
                            ),
                          ),
                          if (dsgName != null) ...[
                            const SizedBox(height: 2),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.purple.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                  color: Colors.purple.withValues(alpha: 0.3),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.work_outline,
                                    size: 9,
                                    color: Colors.purple,
                                  ),
                                  const SizedBox(width: 2),
                                  Text(
                                    dsgName,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: Colors.purple,
                                      fontWeight: FontWeight.w600,
                                      fontSize: 9,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
          ],
        );
      },
    );
  }
}

/// Phone entry point: opens [LeaveConfiguration] as a full-height modal
/// bottom sheet instead of the desktop right-hand drawer.
void showLeaveConfigurationSheet(BuildContext context) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (context) => const FractionallySizedBox(
      heightFactor: 1,
      child: LeaveConfiguration(asBottomSheet: true),
    ),
  );
}

void showLeaveConfiguration(BuildContext context) {
  showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Leave Configuration',
    barrierColor: Colors.black54,
    transitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (context, anim1, anim2) => const Align(
      alignment: Alignment.centerRight,
      child: LeaveConfiguration(),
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
