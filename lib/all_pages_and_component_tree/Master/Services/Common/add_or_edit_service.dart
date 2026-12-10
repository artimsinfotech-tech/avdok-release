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
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/functions/notification_recipients.dart';

class AddOrEditService extends StatefulWidget {
  final VoidCallback? onCreated;

  /// Called with the new service right after it is saved (direct create
  /// only, not when the request goes for approval), before [onCreated].
  /// The invoice form uses it to put the service into the item row.
  final ValueChanged<Service>? onServiceAdded;
  final Service? service;
  final bool edit;

  const AddOrEditService({
    super.key,
    this.onCreated,
    this.onServiceAdded,
    this.service,
    this.edit = false,
  });

  @override
  State<AddOrEditService> createState() => _AddOrEditServiceState();
}

class _AddOrEditServiceState extends State<AddOrEditService> {
  final _formKey = GlobalKey<FormState>();
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _amountController = TextEditingController();

  /// GST configurations loaded from the local `gst` table for this firm.
  List<GstData> _gstEntries = [];

  /// Selected GST percentage (matches the `gst` column on the service).
  int? _selectedGstPercentage;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    if (widget.edit && widget.service != null) {
      _nameController.text = widget.service!.serviceName ?? '';
      _amountController.text = widget.service!.amount?.toStringAsFixed(2) ?? '';
    }
    _loadGstEntries();
  }

  /// Loads the firm's GST configs from the `gst` table and selects the
  /// entry matching the service's current GST (or 0% for a new service).
  Future<void> _loadGstEntries() async {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;

    final db = AppDatabase.instance;
    // Include the firm's own rows AND firm-wide `apply_to_all` rows
    // (those are stored with firm_id = null in Supabase).
    final rows =
        await (db.select(db.gst)..where(
              (t) =>
                  (t.firmId.equals(firmId) | t.firmId.isNull()) &
                  t.rowDeleted.equals(false),
            ))
            .get();

    if (!mounted) return;

    // Dropdown options are the distinct `gst_percentage` values from the
    // table (first row wins when duplicates exist), sorted ascending.
    final byPercentage = <int, GstData>{};
    for (final row in rows) {
      byPercentage.putIfAbsent(row.gstPercentage ?? 0, () => row);
    }
    final entries = byPercentage.values.toList()
      ..sort((a, b) => (a.gstPercentage ?? 0).compareTo(b.gstPercentage ?? 0));

    final current = widget.edit ? (widget.service?.gst ?? 0) : 0;
    setState(() {
      _gstEntries = entries;
      _selectedGstPercentage = entries.any((e) => e.gstPercentage == current)
          ? current
          : (entries.isNotEmpty ? (entries.first.gstPercentage ?? 0) : 0);
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _amountController.dispose();
    super.dispose();
  }

  bool _checkHasChanges() {
    final initialName = widget.edit ? (widget.service?.serviceName ?? '') : '';
    final initialAmount = widget.edit
        ? (widget.service?.amount?.toStringAsFixed(2) ?? '')
        : '';
    final initialGst = widget.edit ? (widget.service?.gst ?? 0) : 0;

    if (_nameController.text.trim() != initialName) return true;
    if (_amountController.text.trim() != initialAmount) return true;
    if ((_selectedGstPercentage ?? 0) != initialGst) return true;

    return false;
  }

  Future<void> _handleSave() async {
    if (!Globals.checkInternetWithToast()) return;
    if (!_formKey.currentState!.validate()) return;

    final amountText = _amountController.text.trim();
    final amount = double.tryParse(amountText);
    if (amount == null) {
      ToastService.show('Please enter a valid amount', type: ToastType.error);
      return;
    }

    // ── Edit mode: no changes → just close ──────────────────────────────────
    if (widget.edit && !_checkHasChanges()) {
      Navigator.pop(context);
      return;
    }

    setState(() {
      _isSaving = true;
    });

    try {
      final firmId = Globals.firmDetails?.id;
      if (firmId == null) {
        throw Exception('Firm ID not found');
      }

      final id = widget.service?.id ?? const Uuid().v4();
      final name = _nameController.text.trim();
      final gstValue = _selectedGstPercentage ?? 0;

      // Check for uniqueness
      final db = AppDatabase.instance;
      final existing =
          await (db.select(db.services)
                ..where(
                  (t) =>
                      t.firmId.equals(firmId) &
                      t.serviceName.lower().equals(name.toLowerCase()) &
                      t.rowDeleted.equals(false),
                )
                ..limit(1))
              .getSingleOrNull();

      if (existing != null && existing.id != widget.service?.id) {
        if (mounted) {
          ToastService.show(
            'A service with this name already exists',
            type: ToastType.error,
          );
          setState(() => _isSaving = false);
        }
        return;
      }

      // Permission Check
      final permission = await userPermission('services');
      final user = Globals.userDetails;
      final isAdmin =
          user?.admin == true ||
          user?.adminAdvocate == true ||
          user?.designationId == null;

      if (!mounted) return;

      SyncOp op;

      if (widget.edit) {
        // ── UPDATE flow ─────────────────────────────────────────────────────
        final bool canUpdate = permission.hasCanUpdate;
        final bool updateNeedsApproval = permission.hasUpdateNeedsApproval;

        if (isAdmin || (canUpdate && !updateNeedsApproval)) {
          // Direct update
          op = SyncOp(
            tableName: 'services',
            type: SyncType.update,
            description: 'Updated service: $name',
            data: {
              'id': id,
              'service_name': name,
              'amount': amount,
              'gst': gstValue,
              'firm_id': firmId,
            },
          );

          await LocalToCloud.syncData(
            context: context,
            ops: [op],
            onPop: () {
              ToastService.show(
                'Service updated successfully',
                type: ToastType.success,
              );
              widget.onCreated?.call();
            },
          );
        } else if (canUpdate && updateNeedsApproval) {
          // Send for approval
          final approvalId = const Uuid().v4();
          final oldName = widget.service?.serviceName ?? name;

          op = SyncOp(
            tableName: 'global_approval',
            type: SyncType.insert,
            description: 'Sent service update request for approval: $oldName',
            data: {
              'id': approvalId,
              'description': 'Service Update Request: $oldName',
              'approval_type': 'Update',
              'status': 'Pending',
              'action_by': user!.id,
              'firm_id': firmId,
              'table_name': 'services',
              'update_or_delete_row_id': id,
              'new_data': jsonEncode({
                'id': id,
                'service_name': name,
                'amount': amount,
                'gst': gstValue,
                'firm_id': firmId,
              }),
              'old_data': jsonEncode({
                'id': widget.service?.id,
                'service_name': widget.service?.serviceName,
                'amount': widget.service?.amount,
                'gst': widget.service?.gst,
                'firm_id': widget.service?.firmId,
              }),
            },
          );

          // Get recipients for notification
          final recipientIds = await getApprovalRecipients('services');
          if (recipientIds.isNotEmpty) {
            final notificationOp = SyncOp(
              tableName: 'notifications',
              type: SyncType.insert,
              description: 'Created approval notification for service update',
              data: {
                'id': const Uuid().v4(),
                'title': 'Service Update Request',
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
            return; // Exit early as syncData is handled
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
        }
      } else {
        // ── INSERT flow ─────────────────────────────────────────────────────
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
                'Sent new service registration request for approval: $name',
            data: {
              'id': approvalId,
              'description': 'New Service Registration Request: $name',
              'approval_type': 'Insert',
              'status': 'Pending',
              'action_by': user!.id,
              'firm_id': firmId,
              'table_name': 'services',
              'new_data': jsonEncode({
                'id': id,
                'service_name': name,
                'amount': amount,
                'gst': gstValue,
                'firm_id': firmId,
              }),
            },
          );

          // Get recipients for notification
          final recipientIds = await getApprovalRecipients('services');
          if (recipientIds.isNotEmpty) {
            final notificationOp = SyncOp(
              tableName: 'notifications',
              type: SyncType.insert,
              description: 'Created approval notification for service',
              data: {
                'id': const Uuid().v4(),
                'title': 'New Service Registration Request',
                'text':
                    'A new registration request for "$name" has been initiated by ${user.name ?? 'Employee'}.',
                'route_page': 'global_approval_phone',
                'send_to': jsonEncode(recipientIds),
              },
            );
            // Pass both ops to syncData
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
            return; // Exit early as syncData is handled
          }
        } else {
          op = SyncOp(
            tableName: 'services',
            type: SyncType.insert,
            description: 'Created new service: $name',
            data: {
              'id': id,
              'service_name': name,
              'amount': amount,
              'gst': gstValue,
              'firm_id': firmId,
            },
          );
        }

        if (!mounted) return;
        await LocalToCloud.syncData(
          context: context,
          ops: [op],
          onPop: () async {
            ToastService.show(
              needsApproval
                  ? 'Approval request sent successfully'
                  : 'Service added successfully',
              type: ToastType.success,
            );
            if (!needsApproval && widget.onServiceAdded != null) {
              // syncData has already written the row to Drift.
              final created = await (db.select(db.services)
                    ..where((t) => t.id.equals(id)))
                  .getSingleOrNull();
              if (created != null) widget.onServiceAdded!(created);
            }
            widget.onCreated?.call();
          },
        );
      }
    } catch (e) {
      if (!mounted) return;
      ToastService.show('Failed to save service: $e', type: ToastType.error);
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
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
              'Are you sure you want to discard this service? All entered data will be lost.',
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
                                : Icons.add_rounded,
                            color: colorScheme.primary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          widget.edit ? 'Edit Service' : 'New Service',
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
                              'Are you sure you want to discard this service? All entered data will be lost.',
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
                          title: 'Service Name',
                          hintText: 'Enter service name',
                          isRequired: true,
                          capitalization: TextCapitalization.words,
                          onChanged: (_) => setState(() {}),
                        ),
                        const SizedBox(height: 16),
                        CustomTextField(
                          controller: _amountController,
                          title: 'Amount',
                          hintText: 'Enter amount',
                          isRequired: true,
                          onChanged: (_) => setState(() {}),
                        ),
                        const SizedBox(height: 16),
                        CustomDropdown<int>(
                          value: _selectedGstPercentage,
                          title: 'GST',
                          hintText: _gstEntries.isEmpty
                              ? 'No GST configured'
                              : 'Select GST',
                          isRequired: true,
                          items: _gstEntries.map((entry) {
                            return DropdownMenuItem<int>(
                              value: entry.gstPercentage ?? 0,
                              child: Text('${entry.gstPercentage ?? 0}%'),
                            );
                          }).toList(),
                          onChanged: (val) {
                            if (val != null) {
                              setState(() {
                                _selectedGstPercentage = val;
                              });
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Action Buttons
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
                            widget.edit ? 'Update Service' : 'Add Service',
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
