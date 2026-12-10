import 'dart:convert';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';
import 'package:drift/drift.dart' hide Column;
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../services/globals.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/functions/notification_recipients.dart';

class AddOrEditLeaveType extends StatefulWidget {
  final VoidCallback? onCreated;
  final LeaveType? leaveType;
  final bool edit;

  const AddOrEditLeaveType({
    super.key,
    this.onCreated,
    this.leaveType,
    this.edit = false,
  });

  @override
  State<AddOrEditLeaveType> createState() => _AddOrEditLeaveTypeState();
}

class _AddOrEditLeaveTypeState extends State<AddOrEditLeaveType> {
  final _formKey = GlobalKey<FormState>();
  final TextEditingController _nameController = TextEditingController();
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    if (widget.edit && widget.leaveType != null) {
      _nameController.text = widget.leaveType!.leaveName ?? '';
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  bool _checkHasChanges() {
    final initialName = widget.edit ? (widget.leaveType?.leaveName ?? '') : '';
    return _nameController.text.trim() != initialName;
  }

  Future<void> _handleSave() async {
    if (!Globals.checkInternetWithToast()) return;
    if (!_formKey.currentState!.validate()) return;

    if (widget.edit && !_checkHasChanges()) {
      Navigator.pop(context);
      return;
    }

    setState(() => _isSaving = true);

    try {
      final firmId = Globals.firmDetails?.id;
      if (firmId == null) throw Exception('Firm ID not found');

      final id = widget.leaveType?.id ?? const Uuid().v4();
      final name = _nameController.text.trim();

      // Uniqueness check
      final db = AppDatabase.instance;
      final existing =
          await (db.select(db.leaveTypes)
                ..where(
                  (t) =>
                      t.firmId.equals(firmId) &
                      t.leaveName.lower().equals(name.toLowerCase()) &
                      t.rowDeleted.equals(false),
                )
                ..limit(1))
              .getSingleOrNull();

      if (existing != null && existing.id != widget.leaveType?.id) {
        if (mounted) {
          ToastService.show('Same name already exists', type: ToastType.error);
          setState(() => _isSaving = false);
        }
        return;
      }

      final permission = await userPermission('leave_type');
      final user = Globals.userDetails;
      final isAdmin =
          user?.admin == true ||
          user?.adminAdvocate == true ||
          user?.designationId == null;

      if (!mounted) return;

      SyncOp op;

      if (widget.edit) {
        final bool canUpdate = permission.hasCanUpdate;
        final bool updateNeedsApproval = permission.hasUpdateNeedsApproval;

        if (isAdmin || (canUpdate && !updateNeedsApproval)) {
          op = SyncOp(
            tableName: 'leave_type',
            type: SyncType.update,
            description: 'Updated leave type: $name',
            data: {'id': id, 'leave_name': name, 'firm_id': firmId},
          );
          await LocalToCloud.syncData(
            context: context,
            ops: [op],
            onPop: () {
              ToastService.show(
                'Leave type updated successfully',
                type: ToastType.success,
              );
              widget.onCreated?.call();
            },
          );
        } else if (canUpdate && updateNeedsApproval) {
          final approvalId = const Uuid().v4();
          final oldName = widget.leaveType?.leaveName ?? name;
          op = SyncOp(
            tableName: 'global_approval',
            type: SyncType.insert,
            description:
                'Sent leave type update request for approval: $oldName',
            data: {
              'id': approvalId,
              'description': 'Leave Type Update Request: $oldName',
              'approval_type': 'Update',
              'status': 'Pending',
              'action_by': user!.id,
              'firm_id': firmId,
              'table_name': 'leave_type',
              'update_or_delete_row_id': id,
              'new_data': jsonEncode({
                'id': id,
                'leave_name': name,
                'firm_id': firmId,
              }),
              'old_data': jsonEncode({
                'id': widget.leaveType?.id,
                'leave_name': widget.leaveType?.leaveName,
                'firm_id': widget.leaveType?.firmId,
              }),
            },
          );
          final recipientIds = await getApprovalRecipients('leave_type');
          if (recipientIds.isNotEmpty) {
            final notificationOp = SyncOp(
              tableName: 'notifications',
              type: SyncType.insert,
              description:
                  'Created approval notification for leave type update',
              data: {
                'id': const Uuid().v4(),
                'title': 'Leave Type Update Request',
                'text':
                    'A request to update "$oldName" has been submitted by ${user.name ?? 'Employee'}.',
                'route_page': 'global_approval_phone',
                'send_to': jsonEncode(recipientIds),
              },
            );
            if (mounted) {
              await LocalToCloud.syncData(
                context: context,
                ops: [op, notificationOp],
                onPop: () {
                  ToastService.show(
                    'Update request sent for approval',
                    type: ToastType.success,
                  );
                  widget.onCreated?.call();
                },
              );
            }
            return;
          }
          if (mounted) {
            await LocalToCloud.syncData(
              context: context,
              ops: [op],
              onPop: () {
                ToastService.show(
                  'Update request sent for approval',
                  type: ToastType.success,
                );
                widget.onCreated?.call();
              },
            );
          }
        } else {
          ToastService.show(
            'You do not have permission to update leave types',
            type: ToastType.error,
          );
        }
      } else {
        bool needsApproval = false;
        if (!isAdmin &&
            permission.hasCanCreate &&
            permission.hasCreateNeedsApproval) {
          needsApproval = true;
        }

        if (needsApproval) {
          final approvalId = const Uuid().v4();
          op = SyncOp(
            tableName: 'global_approval',
            type: SyncType.insert,
            description:
                'Sent new leave type registration request for approval: $name',
            data: {
              'id': approvalId,
              'description': 'New Leave Type Registration Request: $name',
              'approval_type': 'Insert',
              'status': 'Pending',
              'action_by': user!.id,
              'firm_id': firmId,
              'table_name': 'leave_type',
              'new_data': jsonEncode({
                'id': id,
                'leave_name': name,
                'firm_id': firmId,
              }),
            },
          );
          final recipientIds = await getApprovalRecipients('leave_type');
          if (recipientIds.isNotEmpty) {
            final notificationOp = SyncOp(
              tableName: 'notifications',
              type: SyncType.insert,
              description: 'Created approval notification for leave type',
              data: {
                'id': const Uuid().v4(),
                'title': 'New Leave Type Registration Request',
                'text':
                    'A new registration request for "$name" has been initiated by ${user.name ?? 'Employee'}.',
                'route_page': 'global_approval_phone',
                'send_to': jsonEncode(recipientIds),
              },
            );
            if (mounted) {
              await LocalToCloud.syncData(
                context: context,
                ops: [op, notificationOp],
                onPop: () {
                  ToastService.show(
                    'Approval request sent successfully',
                    type: ToastType.success,
                  );
                  widget.onCreated?.call();
                },
              );
            }
            return;
          }
        } else {
          op = SyncOp(
            tableName: 'leave_type',
            type: SyncType.insert,
            description: 'Created new leave type: $name',
            data: {'id': id, 'leave_name': name, 'firm_id': firmId},
          );
        }

        if (!mounted) return;
        await LocalToCloud.syncData(
          context: context,
          ops: [op],
          onPop: () {
            ToastService.show(
              needsApproval
                  ? 'Approval request sent successfully'
                  : 'Leave type added successfully',
              type: ToastType.success,
            );
            widget.onCreated?.call();
          },
        );
      }
    } catch (e) {
      if (!mounted) return;
      ToastService.show('Failed to save leave type: $e', type: ToastType.error);
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final useSidePanel = !AppBreakpoints.isCompact(context);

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
          message:
              'Are you sure you want to discard this leave type? All entered data will be lost.',
          confirmText: 'Discard',
          isDestructive: true,
          icon: Icons.delete_outline_rounded,
          onConfirm: () => Navigator.pop(context),
        );
      },
      child: SafeArea(
        child: Container(
          width: useSidePanel ? 500 : double.infinity,
          constraints: BoxConstraints(
            maxWidth: useSidePanel ? 500 : double.infinity,
          ),
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: useSidePanel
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
                            widget.edit
                                ? Icons.edit_outlined
                                : Icons.add_circle_outline,
                            color: colorScheme.primary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          widget.edit ? 'Edit Leave Type' : 'New Leave Type',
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
                          message:
                              'Are you sure you want to discard this leave type? All entered data will be lost.',
                          confirmText: 'Discard',
                          isDestructive: true,
                          icon: Icons.delete_outline_rounded,
                          onConfirm: () => Navigator.pop(context),
                        );
                      },
                      icon: const Icon(Icons.close_rounded),
                      tooltip: 'Close',
                    ),
                  ],
                ),
              ),

              // Form
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CustomTextField(
                          controller: _nameController,
                          title: 'Leave Type Name',
                          hintText: 'Enter leave type name',
                          isRequired: true,
                          capitalization: TextCapitalization.words,
                          onChanged: (_) => setState(() {}),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Save button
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
                    onPressed:
                        (_isSaving || (widget.edit && !_checkHasChanges()))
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
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Text(
                            widget.edit
                                ? 'Update Leave Type'
                                : 'Add Leave Type',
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
