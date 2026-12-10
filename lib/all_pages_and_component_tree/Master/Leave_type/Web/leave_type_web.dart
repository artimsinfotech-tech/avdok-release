import 'dart:async';
import 'dart:convert';
import 'package:drift/drift.dart' hide Column;
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxdart/rxdart.dart';
import 'package:uuid/uuid.dart';

import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../services/globals.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/functions/notification_recipients.dart';
import '../../../../services/approval_service.dart';
import '../Common/add_or_edit_leave_type.dart';
import '../Common/empty_leave_type.dart';
import '../Common/leave_type_card.dart';

class LeaveTypeWeb extends StatefulWidget {
  const LeaveTypeWeb({super.key});

  @override
  State<LeaveTypeWeb> createState() => _LeaveTypeWebState();
}

class _LeaveTypeWebState extends State<LeaveTypeWeb> {
  String _searchQuery = '';
  late FocusNode _searchFocusNode;
  late Stream<Map<String, dynamic>> _dataStream;
  bool _isAdmin = false;
  Permission? _permission;
  StreamSubscription<Permission>? _permissionSub;

  @override
  void initState() {
    super.initState();
    _isAdmin = Globals.userDetails?.admin == true;
    _setupPermissionStream();
    _searchFocusNode = FocusNode();

    final firmId = Globals.firmDetails?.id ?? '';
    final db = AppDatabase.instance;

    _dataStream = Rx.combineLatest2(
      (db.select(db.leaveTypes)
            ..where((t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false))
            ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
          .watch(),
      ApprovalService.watchPendingApprovalIds('leave_type'),
      (leaveTypes, pendingIds) => {
        'leaveTypes': leaveTypes,
        'pendingIds': pendingIds,
      },
    );

    selectedTabId.addListener(_handleTabChange);

    if (selectedTabId.value == 'leave_type') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _searchFocusNode.requestFocus();
      });
    }
  }

  void _setupPermissionStream() {
    _permissionSub?.cancel();
    _permissionSub = watchUserPermission('leave_type').listen((perm) {
      if (mounted) setState(() => _permission = perm);
    });
  }

  @override
  void dispose() {
    _permissionSub?.cancel();
    selectedTabId.removeListener(_handleTabChange);
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _handleTabChange() {
    if (selectedTabId.value == 'leave_type' && mounted) {
      Future.delayed(const Duration(milliseconds: 100), () {
        if (mounted && selectedTabId.value == 'leave_type') {
          FocusScope.of(context).requestFocus(_searchFocusNode);
        }
      });
    }
  }

  Future<void> _openAddSheet() async {
    if (!Globals.checkInternetWithToast()) return;
    showGeneralDialog(
      context: context,
      barrierColor: Colors.black54,
      barrierDismissible: true,
      barrierLabel: 'Add Leave Type',
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (context, animation, secondaryAnimation) {
        return Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: Colors.transparent,
            child: AddOrEditLeaveType(onCreated: () => Navigator.pop(context)),
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        return SlideTransition(
          position: Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero)
              .animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
          child: child,
        );
      },
    );
  }

  Future<void> _openEditSheet(LeaveType item) async {
    if (!Globals.checkInternetWithToast()) return;
    showGeneralDialog(
      context: context,
      barrierColor: Colors.black54,
      barrierDismissible: true,
      barrierLabel: 'Edit Leave Type',
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (context, animation, secondaryAnimation) {
        return Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: Colors.transparent,
            child: AddOrEditLeaveType(
              leaveType: item,
              edit: true,
              onCreated: () => Navigator.pop(context),
            ),
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        return SlideTransition(
          position: Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero)
              .animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
          child: child,
        );
      },
    );
  }

  Future<void> _delete(LeaveType item) async {
    if (!Globals.checkInternetWithToast()) return;

    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;

    final affectedLeaves = await (db.select(db.leaves)
          ..where((l) => l.leaveTypeId.equals(item.id) & l.rowDeleted.equals(false)))
        .get();

    final leaveName = item.leaveName ?? 'this leave type';
    final String message;
    if (affectedLeaves.isEmpty) {
      message = 'Are you sure you want to delete "$leaveName"?';
    } else {
      final count = affectedLeaves.length;
      message = 'Are you sure you want to delete "$leaveName"?\n\n'
          'This will also permanently delete $count leave application${count == 1 ? '' : 's'} '
          'that used this leave type.';
    }

    if (!mounted) return;
    final confirm = await ConfirmationDialog.show(
      context: context,
      title: 'Delete Leave Type',
      message: message,
      confirmText: 'Delete',
      isDestructive: true,
      icon: Icons.delete_outline_rounded,
      onConfirm: () {},
    );

    if (confirm != true) return;
    if (!mounted) return;

    final permission = await userPermission('leave_type');
    final user = Globals.userDetails;
    final isAdmin = user?.admin == true || user?.adminAdvocate == true || user?.designationId == null;

    if (!mounted) return;

    final bool canDelete = permission.hasCanDelete;
    final bool deleteNeedsApproval = permission.hasDeleteNeedsApproval;

    if (isAdmin || (canDelete && !deleteNeedsApproval)) {
      await LocalToCloud.syncData(
        context: context,
        ops: [
          SyncOp(
            tableName: 'leave_type',
            type: SyncType.delete,
            description: 'Deleted leave type "${item.leaveName}"',
            data: {'id': item.id, 'firm_id': firmId},
          ),
          for (final leave in affectedLeaves)
            SyncOp(
              tableName: 'leaves',
              type: SyncType.delete,
              description: 'Deleted leave application linked to leave type "${item.leaveName}"',
              data: {'id': leave.id, 'firm_id': firmId},
            ),
        ],
        popOnSuccess: false,
      );
      if (mounted) ToastService.show('Leave type deleted', type: ToastType.success);
    } else if (canDelete && deleteNeedsApproval) {
      final recipientIds = await getApprovalRecipients('leave_type');
      final approvalOp = SyncOp(
        tableName: 'global_approval',
        type: SyncType.insert,
        description: 'Leave type delete request: ${item.leaveName}',
        data: {
          'id': const Uuid().v4(),
          'description': 'Delete Leave Type: ${item.leaveName}',
          'approval_type': 'Delete',
          'status': 'Pending',
          'action_by': user!.id,
          'firm_id': firmId,
          'table_name': 'leave_type',
          'update_or_delete_row_id': item.id,
          'old_data': jsonEncode({
            'id': item.id,
            'leave_name': item.leaveName,
            'firm_id': item.firmId,
          }),
        },
      );
      final ops = <SyncOp>[approvalOp];
      if (recipientIds.isNotEmpty) {
        ops.add(SyncOp(
          tableName: 'notifications',
          type: SyncType.insert,
          description: 'Created approval notification for leave type delete',
          data: {
            'id': const Uuid().v4(),
            'title': 'Leave Type Delete Request',
            'text': 'A request to delete "${item.leaveName}" was submitted by ${user.name ?? 'Employee'}.',
            'route_page': 'global_approval_phone',
            'send_to': jsonEncode(recipientIds),
          },
        ));
      }
      if (mounted) {
        await LocalToCloud.syncData(context: context, ops: ops, popOnSuccess: false);
        ToastService.show('Delete request sent for approval', type: ToastType.success);
      }
    } else {
      ToastService.show('You do not have permission to delete leave types', type: ToastType.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final canCreate = _isAdmin || (_permission?.canCreate.contains('leave_type') ?? false);
    final canEdit = _isAdmin || (_permission?.canUpdate.contains('leave_type') ?? false);
    final canDelete = _isAdmin || (_permission?.canDelete.contains('leave_type') ?? false);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(Icons.beach_access_rounded, size: 28, color: colorScheme.primary),
                  const SizedBox(width: 12),
                  Text(
                    'Leave Types',
                    style: textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: colorScheme.onSurface,
                      letterSpacing: -0.5,
                    ),
                  ),
                ],
              ),
              if (canCreate)
                ElevatedButton.icon(
                  onPressed: _openAddSheet,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: colorScheme.primary,
                    foregroundColor: colorScheme.onPrimary,
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  icon: const Icon(Icons.add_rounded, size: 20),
                  label: const Text('New Leave Type', style: TextStyle(fontWeight: FontWeight.w600)),
                ),
            ],
          ),
          const SizedBox(height: 20),

          // Search
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: colorScheme.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: colorScheme.outline.withValues(alpha: 0.5)),
            ),
            child: CustomTextField(
              hintText: 'Search leave types...',
              showLeadingIcon: true,
              leadingIcon: CupertinoIcons.search,
              autofocus: true,
              focusNode: _searchFocusNode,
              fillColor: colorScheme.primary.withValues(alpha: 0.05),
              onChanged: (value) => setState(() => _searchQuery = value),
            ),
          ),
          const SizedBox(height: 32),

          // List (Scrollable)
          Expanded(
            child: StreamBuilder<Map<String, dynamic>>(
              stream: _dataStream,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                final leaveTypes = (snapshot.data?['leaveTypes'] as List<LeaveType>?) ?? [];
                final pendingIds = (snapshot.data?['pendingIds'] as List<String>?) ?? [];

                if (leaveTypes.isEmpty) {
                  return const Padding(
                    padding: EdgeInsets.only(top: 80),
                    child: EmptyLeaveType(),
                  );
                }

                final filtered = leaveTypes.where((lt) {
                  return (lt.leaveName ?? '').toLowerCase().contains(_searchQuery.toLowerCase());
                }).toList();

                if (filtered.isEmpty && _searchQuery.isNotEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 64),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.search_off_rounded, size: 48,
                              color: colorScheme.onSurfaceVariant.withValues(alpha: 0.5)),
                          const SizedBox(height: 16),
                          Text('No leave types match your search',
                              style: textTheme.titleMedium?.copyWith(color: colorScheme.onSurfaceVariant)),
                        ],
                      ),
                    ),
                  );
                }

                return SingleChildScrollView(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                  int crossAxisCount = (constraints.maxWidth / 400).floor().clamp(1, 4);
                  final List<Widget> rows = [];
                  for (int i = 0; i < filtered.length; i += crossAxisCount) {
                    final end = (i + crossAxisCount).clamp(0, filtered.length);
                    final rowItems = filtered.sublist(i, end);
                    rows.add(
                      Padding(
                        padding: const EdgeInsets.only(bottom: 24),
                        child: IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (int j = 0; j < rowItems.length; j++) ...[
                                Expanded(
                                  child: LeaveTypeCard(
                                    rowId: rowItems[j].id,
                                    leaveTypeName: rowItems[j].leaveName ?? '',
                                    isPendingApproval: pendingIds.contains(rowItems[j].id),
                                    showEdit: canEdit,
                                    showDelete: canDelete,
                                    onEdit: () => _openEditSheet(rowItems[j]),
                                    onDelete: () => _delete(rowItems[j]),
                                  ),
                                ),
                                if (j < rowItems.length - 1) const SizedBox(width: 24),
                              ],
                              for (int k = 0; k < crossAxisCount - rowItems.length; k++) ...[
                                const SizedBox(width: 24),
                                const Expanded(child: SizedBox()),
                              ],
                            ],
                          ),
                        ),
                      ),
                    );
                  }
                  return Column(children: rows);
                },
              ),
            );
          },
        ),
      ),
    ],
  ),
);
  }
}
