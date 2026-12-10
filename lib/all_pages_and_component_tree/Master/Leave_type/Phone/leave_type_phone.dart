import 'package:avdok/Global/widgets/app_back_button.dart';
import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'dart:async';
import 'dart:convert';
import 'package:drift/drift.dart' hide Column;
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxdart/rxdart.dart';
import 'package:uuid/uuid.dart';

import '../Common/add_or_edit_leave_type.dart';
import '../Common/empty_leave_type.dart';
import '../Common/leave_type_card.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../services/globals.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/functions/notification_recipients.dart';
import '../../../../services/approval_service.dart';

class LeaveTypePhone extends StatefulWidget {
  const LeaveTypePhone({super.key});

  @override
  State<LeaveTypePhone> createState() => _LeaveTypePhoneState();
}

class _LeaveTypePhoneState extends State<LeaveTypePhone> {
  String _searchQuery = '';
  late Stream<Map<String, dynamic>> _leaveTypesDataStream;
  bool _isAdmin = false;
  Permission? _leaveTypePermission;
  StreamSubscription<Permission>? _permissionSub;

  @override
  void initState() {
    super.initState();
    _isAdmin = Globals.userDetails?.admin == true;
    _setupPermissionStream();

    final firmId = Globals.firmDetails?.id ?? '';
    final db = AppDatabase.instance;

    _leaveTypesDataStream = Rx.combineLatest2(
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
  }

  void _setupPermissionStream() {
    _permissionSub?.cancel();
    _permissionSub = watchUserPermission('leave_type').listen((perm) {
      if (mounted) {
        setState(() {
          _leaveTypePermission = perm;
        });
      }
    });
  }

  @override
  void dispose() {
    _permissionSub?.cancel();
    super.dispose();
  }

  void _showAddLeaveTypeSheet({LeaveType? leaveType}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      builder: (context) => Center(
        child: AddOrEditLeaveType(
          edit: leaveType != null,
          leaveType: leaveType,
          onCreated: () {
            Navigator.of(context).pop();
          },
        ),
      ),
    );
  }

  Future<void> _delete(LeaveType item) async {
    if (!Globals.checkInternetWithToast()) return;

    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;

    // Leave applications that reference this leave type get removed with it.
    final affectedLeaves = await (db.select(db.leaves)
          ..where(
            (l) => l.leaveTypeId.equals(item.id) & l.rowDeleted.equals(false),
          ))
        .get();

    final leaveName = item.leaveName ?? 'this leave type';
    final String message;
    if (affectedLeaves.isEmpty) {
      message = 'Are you sure you want to delete "$leaveName"?';
    } else {
      final count = affectedLeaves.length;
      message =
          'Are you sure you want to delete "$leaveName"?\n\n'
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
    final isAdmin =
        user?.admin == true ||
        user?.adminAdvocate == true ||
        user?.designationId == null;

    if (!mounted) return;

    final bool canDelete = permission.hasCanDelete;
    final bool deleteNeedsApproval = permission.hasDeleteNeedsApproval;

    if (isAdmin || (canDelete && !deleteNeedsApproval)) {
      // ── Direct delete ────────────────────────────────────────────────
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
              description:
                  'Deleted leave application linked to leave type "${item.leaveName}"',
              data: {'id': leave.id, 'firm_id': firmId},
            ),
        ],
        popOnSuccess: false,
      );
      if (mounted) {
        ToastService.show('Leave type deleted', type: ToastType.success);
      }
    } else if (canDelete && deleteNeedsApproval) {
      // ── Send for approval ────────────────────────────────────────────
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
        ops.add(
          SyncOp(
            tableName: 'notifications',
            type: SyncType.insert,
            description: 'Created approval notification for leave type delete',
            data: {
              'id': const Uuid().v4(),
              'title': 'Leave Type Delete Request',
              'text':
                  'A request to delete "${item.leaveName}" was submitted by ${user.name ?? 'Employee'}.',
              'route_page': 'global_approval_phone',
              'send_to': jsonEncode(recipientIds),
            },
          ),
        );
      }

      if (mounted) {
        await LocalToCloud.syncData(
          context: context,
          ops: ops,
          popOnSuccess: false,
        );
        if (mounted) {
          ToastService.show(
            'Delete request sent for approval',
            type: ToastType.success,
          );
        }
      }
    } else {
      ToastService.show(
        'You do not have permission to delete leave types',
        type: ToastType.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    final canCreate =
        _isAdmin ||
        (_leaveTypePermission?.canCreate.contains('leave_type') ?? false);
    final canEdit =
        _isAdmin ||
        (_leaveTypePermission?.canUpdate.contains('leave_type') ?? false);
    final canDelete =
        _isAdmin ||
        (_leaveTypePermission?.canDelete.contains('leave_type') ?? false);

    return PhoneScaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        leading: const AppBackButton(),
        backgroundColor: colorScheme.surface,
        elevation: 0,
        title: Align(
          alignment: Alignment.centerRight,
          child: Text(
            'Leave Types',
            style: textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurface,
            ),
          ),
        ),
      ),
      body: GestureDetector(
        onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
        behavior: HitTestBehavior.opaque,
        child: ListView(
          padding: const EdgeInsets.only(top: 10, bottom: 100),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: CustomTextField(
                hintText: 'Search leave types...',
                showLeadingIcon: true,
                leadingIcon: CupertinoIcons.search,
                fillColor: colorScheme.primary.withValues(alpha: 0.05),
                onChanged: (value) {
                  setState(() {
                    _searchQuery = value.toLowerCase();
                  });
                },
              ),
            ),
            const SizedBox(height: 24),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: StreamBuilder<Map<String, dynamic>>(
                stream: _leaveTypesDataStream,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator());
                  }

                  final data = snapshot.data;
                  final leaveTypes =
                      (data?['leaveTypes'] as List<LeaveType>?) ?? [];
                  final pendingIds =
                      (data?['pendingIds'] as List<String>?) ?? [];

                  if (leaveTypes.isEmpty) {
                    return const EmptyLeaveType();
                  }

                  final filteredList = leaveTypes.where((leaveType) {
                    return (leaveType.leaveName ?? '').toLowerCase().contains(
                      _searchQuery,
                    );
                  }).toList();

                  if (filteredList.isEmpty && _searchQuery.isNotEmpty) {
                    return Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.search_off_rounded,
                            size: 48,
                            color: colorScheme.onSurfaceVariant.withValues(
                              alpha: 0.5,
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'No leave types match your search',
                            style: textTheme.titleMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    );
                  }

                  return ListView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    padding: const EdgeInsets.only(bottom: 16),
                    itemCount: filteredList.length,
                    itemBuilder: (context, index) {
                      final leaveType = filteredList[index];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: LeaveTypeCard(
                          rowId: leaveType.id,
                          leaveTypeName: leaveType.leaveName ?? '',
                          isPendingApproval: pendingIds.contains(leaveType.id),
                          showEdit: canEdit,
                          showDelete: canDelete,
                          onEdit: () {
                            if (!Globals.checkInternetWithToast()) return;
                            FocusManager.instance.primaryFocus?.unfocus();
                            _showAddLeaveTypeSheet(leaveType: leaveType);
                          },
                          onDelete: () => _delete(leaveType),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: MediaQuery.of(context).viewInsets.bottom > 0
          ? null
          : canCreate
          ? FloatingActionButton.extended(
              onPressed: () {
                if (!Globals.checkInternetWithToast()) return;
                FocusManager.instance.primaryFocus?.unfocus();
                _showAddLeaveTypeSheet();
              },
              backgroundColor: colorScheme.primary,
              foregroundColor: colorScheme.onPrimary,
              icon: const Icon(Icons.add),
              label: const Text('New Leave Type'),
            )
          : null,
    );
  }
}
