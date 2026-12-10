import 'package:avdok/Global/widgets/app_back_button.dart';
import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'dart:async';
import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:rxdart/rxdart.dart';
import 'package:uuid/uuid.dart';

import '../Common/service_card.dart';
import '../Common/add_or_edit_service.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../services/service_service.dart';
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../services/globals.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/functions/notification_recipients.dart';
import '../../../../services/approval_service.dart';

class ServicePhone extends StatefulWidget {
  const ServicePhone({super.key});

  @override
  State<ServicePhone> createState() => _ServicePhoneState();
}

class _ServicePhoneState extends State<ServicePhone> {
  String _searchQuery = '';
  late Stream<Map<String, dynamic>> _servicesDataStream;
  bool _isAdmin = false;
  Permission? _servicePermission;
  StreamSubscription<Permission>? _permissionSub;

  @override
  void initState() {
    super.initState();
    _isAdmin = Globals.userDetails?.admin == true;
    _setupPermissionStream();

    _servicesDataStream = Rx.combineLatest2(
      ServiceService.streamServices(),
      ApprovalService.watchPendingApprovalIds('services'),
      (services, pendingIds) => {
        'services': services,
        'pendingIds': pendingIds,
      },
    );
  }

  void _setupPermissionStream() {
    _permissionSub?.cancel();
    _permissionSub = watchUserPermission('services').listen((perm) {
      if (mounted) {
        setState(() {
          _servicePermission = perm;
        });
      }
    });
  }

  @override
  void dispose() {
    _permissionSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return PhoneScaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        leading: const AppBackButton(),
        backgroundColor: colorScheme.surface,
        elevation: 0,
        title: Align(
          alignment: Alignment.centerRight,
          child: Text(
            'Services',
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
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: CustomTextField(
                    hintText: 'Search services...',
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
              ],
            ),
            const SizedBox(height: 24),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: StreamBuilder<Map<String, dynamic>>(
                stream: _servicesDataStream,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator());
                  }

                  final data = snapshot.data;
                  final services =
                      (data?['services'] as List<Service>?) ?? [];
                  final pendingIds =
                      (data?['pendingIds'] as List<String>?) ?? [];

                  if (services.isEmpty) {
                    return Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(24),
                            decoration: BoxDecoration(
                              color: colorScheme.primary.withValues(alpha: 0.1),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.inventory_2_rounded,
                              size: 48,
                              color: colorScheme.primary.withValues(alpha: 0.5),
                            ),
                          ),
                          const SizedBox(height: 24),
                          Text(
                            'No Services Found',
                            style: textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: colorScheme.onSurface.withValues(alpha: 0.5),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'It seems you haven\'t added any services yet.\nAdd your first service to get started.',
                            textAlign: TextAlign.center,
                            style: textTheme.bodyLarge?.copyWith(
                              color: colorScheme.onSurfaceVariant.withValues(
                                alpha: 0.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  }

                  final filteredList = services.where((service) {
                    return (service.serviceName ?? '')
                        .toLowerCase()
                        .contains(_searchQuery);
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
                            'No services match your search',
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
                      final service = filteredList[index];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: ServiceCard(
                          rowId: service.id,
                          serviceName: service.serviceName ?? '',
                          amount: service.amount,
                          gst: service.gst,
                          isPendingApproval: pendingIds.contains(service.id),
                          showEdit:
                              _isAdmin ||
                              (_servicePermission?.canUpdate.contains(
                                    'services',
                                  ) ??
                                  false),
                          showDelete:
                              _isAdmin ||
                              (_servicePermission?.canDelete.contains(
                                    'services',
                                  ) ??
                                  false),
                          onEdit: () {
                            if (!Globals.checkInternetWithToast()) return;
                            _showAddServiceDrawer(
                              context,
                              service: service,
                            );
                          },
                          onDelete: () async {
                            if (!Globals.checkInternetWithToast()) return;
                            final confirm = await ConfirmationDialog.show(
                              context: context,
                              title: 'Delete Service',
                              message:
                                  'Are you sure you want to delete this service?',
                              confirmText: 'Delete',
                              isDestructive: true,
                              icon: Icons.delete_outline_rounded,
                              onConfirm: () {},
                            );

                            if (confirm == true) {
                              if (!context.mounted) return;

                              // ── Permission check ─────────────────────────────────
                              final permission = await userPermission(
                                'services',
                              );
                              final user = Globals.userDetails;
                              final isAdmin =
                                  user?.admin == true ||
                                  user?.adminAdvocate == true ||
                                  user?.designationId == null;

                              if (!context.mounted) return;

                              final bool canDelete =
                                  permission.hasCanDelete;
                              final bool deleteNeedsApproval =
                                  permission.hasDeleteNeedsApproval;

                              if (isAdmin ||
                                  (canDelete && !deleteNeedsApproval)) {
                                // ── Direct delete ──────────────────────────────────
                                await LocalToCloud.syncData(
                                  context: context,
                                  ops: [
                                    SyncOp(
                                      tableName: 'services',
                                      type: SyncType.delete,
                                      description:
                                          'Deleted service: ${service.serviceName}',
                                      data: {'id': service.id},
                                    ),
                                  ],
                                  popOnSuccess: false,
                                );
                                if (context.mounted) {
                                  ToastService.show(
                                    'Service deleted successfully',
                                  );
                                }
                              } else if (canDelete && deleteNeedsApproval) {
                                // ── Send for approval ──────────────────────────────
                                final approvalId = const Uuid().v4();
                                final firmId = Globals.firmDetails?.id ?? '';

                                final approvalOp = SyncOp(
                                  tableName: 'global_approval',
                                  type: SyncType.insert,
                                  description:
                                      'Sent service delete request for approval: ${service.serviceName}',
                                  data: {
                                    'id': approvalId,
                                    'description':
                                        'Service Delete Request: ${service.serviceName}',
                                    'approval_type': 'Delete',
                                    'status': 'Pending',
                                    'action_by': user!.id,
                                    'firm_id': firmId,
                                    'table_name': 'services',
                                    'update_or_delete_row_id': service.id,
                                    'old_data': jsonEncode({
                                      'id': service.id,
                                      'service_name': service.serviceName,
                                      'amount': service.amount,
                                      'firm_id': service.firmId,
                                    }),
                                  },
                                );

                                final recipientIds =
                                    await getApprovalRecipients('services');
                                if (context.mounted) {
                                  if (recipientIds.isNotEmpty) {
                                    final notificationOp = SyncOp(
                                      tableName: 'notifications',
                                      type: SyncType.insert,
                                      description:
                                          'Created approval notification for service delete',
                                      data: {
                                        'id': const Uuid().v4(),
                                        'title': 'Service Delete Request',
                                        'text':
                                            'A request to delete "${service.serviceName}" has been submitted by ${user.name ?? 'Employee'}.',
                                        'route_page': 'global_approval_phone',
                                        'send_to': jsonEncode(recipientIds),
                                      },
                                    );
                                    await LocalToCloud.syncData(
                                      context: context,
                                      ops: [approvalOp, notificationOp],
                                      popOnSuccess: false,
                                    );
                                  } else {
                                    await LocalToCloud.syncData(
                                      context: context,
                                      ops: [approvalOp],
                                      popOnSuccess: false,
                                    );
                                  }
                                  if (context.mounted) {
                                    ToastService.show(
                                      'Delete request sent for approval',
                                    );
                                  }
                                }
                              }
                            }
                          },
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
          : (_isAdmin ||
                (_servicePermission?.canCreate.contains('services') ?? false))
          ? FloatingActionButton.extended(
              onPressed: () {
                if (!Globals.checkInternetWithToast()) return;
                FocusManager.instance.primaryFocus?.unfocus();
                _showAddServiceDrawer(context);
              },
              backgroundColor: colorScheme.primary,
              foregroundColor: colorScheme.onPrimary,
              icon: const Icon(Icons.add),
              label: const Text('New Service'),
            )
          : null,
    );
  }

  void _showAddServiceDrawer(BuildContext context, {Service? service}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      builder: (context) => Center(
        child: AddOrEditService(
          edit: service != null,
          service: service,
          onCreated: () {
            Navigator.of(context).pop();
          },
        ),
      ),
    );
  }
}
