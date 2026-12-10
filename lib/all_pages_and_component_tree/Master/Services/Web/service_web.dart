import 'dart:async';
import 'dart:convert';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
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

class ServiceWeb extends StatefulWidget {
  const ServiceWeb({super.key});

  @override
  State<ServiceWeb> createState() => _ServiceWebState();
}

class _ServiceWebState extends State<ServiceWeb> {
  String _searchQuery = '';
  late FocusNode _searchFocusNode;
  late Stream<Map<String, dynamic>> _servicesDataStream;
  bool _isAdmin = false;
  Permission? _servicePermission;
  StreamSubscription<Permission>? _permissionSub;

  @override
  void initState() {
    super.initState();
    _isAdmin = Globals.userDetails?.admin == true;
    _setupPermissionStream();
    _searchFocusNode = FocusNode();

    _servicesDataStream = Rx.combineLatest2(
      ServiceService.streamServices(),
      ApprovalService.watchPendingApprovalIds('services'),
      (services, pendingIds) => {
        'services': services,
        'pendingIds': pendingIds,
      },
    );

    selectedTabId.addListener(_handleTabChange);

    if (selectedTabId.value == 'services') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _searchFocusNode.requestFocus();
      });
    }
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
    selectedTabId.removeListener(_handleTabChange);
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _handleTabChange() {
    if (selectedTabId.value == 'services' && mounted) {
      Future.delayed(const Duration(milliseconds: 100), () {
        if (mounted && selectedTabId.value == 'services') {
          FocusScope.of(context).requestFocus(_searchFocusNode);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Row: Title & Action
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.inventory_2_rounded,
                    size: 28,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'Services',
                    style: textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: colorScheme.onSurface,
                      letterSpacing: -0.5,
                    ),
                  ),
                ],
              ),
              if (_isAdmin ||
                  (_servicePermission?.canCreate.contains('services') ??
                      false))
                ElevatedButton.icon(
                  onPressed: () {
                    if (!Globals.checkInternetWithToast()) return;
                    showGeneralDialog(
                      context: context,
                      barrierColor: Colors.black54,
                      barrierDismissible: true,
                      barrierLabel: 'Add Service',
                      transitionDuration: const Duration(milliseconds: 300),
                      pageBuilder: (context, animation, secondaryAnimation) {
                        return Align(
                          alignment: Alignment.centerRight,
                          child: Material(
                            color: Colors.transparent,
                            child: AddOrEditService(
                              onCreated: () {
                                Navigator.pop(context);
                              },
                            ),
                          ),
                        );
                      },
                      transitionBuilder:
                          (context, animation, secondaryAnimation, child) {
                            return SlideTransition(
                              position:
                                  Tween<Offset>(
                                    begin: const Offset(1, 0),
                                    end: Offset.zero,
                                  ).animate(
                                    CurvedAnimation(
                                      parent: animation,
                                      curve: Curves.easeOutCubic,
                                    ),
                                  ),
                              child: child,
                            );
                          },
                    );
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: colorScheme.primary,
                    foregroundColor: colorScheme.onPrimary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 16,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.add_rounded, size: 20),
                  label: const Text(
                    'New Service',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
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
              border: Border.all(
                color: colorScheme.outline.withValues(alpha: 0.5),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: SizedBox(
                    child: CustomTextField(
                      hintText: 'Search services...',
                      showLeadingIcon: true,
                      leadingIcon: CupertinoIcons.search,
                      autofocus: true,
                      focusNode: _searchFocusNode,
                      fillColor: colorScheme.primary.withValues(alpha: 0.05),
                      onChanged: (value) {
                        setState(() {
                          _searchQuery = value;
                        });
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 32),

          // Services Grid (Scrollable)
          Expanded(
            child: StreamBuilder<Map<String, dynamic>>(
              stream: _servicesDataStream,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                final data = snapshot.data;
                final services = (data?['services'] as List<Service>?) ?? [];
                final pendingIds = (data?['pendingIds'] as List<String>?) ?? [];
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
                  final matchesSearch = (service.serviceName ?? '')
                      .toLowerCase()
                      .contains(_searchQuery.toLowerCase());
                  return matchesSearch;
                }).toList();

                if (filteredList.isEmpty && _searchQuery.isNotEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 64),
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
                    ),
                  );
                }

                return SingleChildScrollView(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                  int crossAxisCount = (constraints.maxWidth / 380).floor();
                  if (crossAxisCount < 1) crossAxisCount = 1;

                  final List<Widget> rows = [];
                  for (
                    int i = 0;
                    i < filteredList.length;
                    i += crossAxisCount
                  ) {
                    final int end = (i + crossAxisCount < filteredList.length)
                        ? i + crossAxisCount
                        : filteredList.length;
                    final List<Service> rowServices = filteredList.sublist(
                      i,
                      end,
                    );

                    rows.add(
                      Padding(
                        padding: const EdgeInsets.only(bottom: 24),
                        child: IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (int j = 0; j < rowServices.length; j++) ...[
                                Expanded(
                                  child: ServiceCard(
                                    rowId: rowServices[j].id,
                                    serviceName:
                                        rowServices[j].serviceName ?? '',
                                    amount: rowServices[j].amount,
                                    gst: rowServices[j].gst,
                                    isPendingApproval: pendingIds.contains(
                                      rowServices[j].id,
                                    ),
                                    showEdit:
                                        _isAdmin ||
                                        (_servicePermission?.canUpdate
                                                .contains('services') ??
                                            false),
                                    showDelete:
                                        _isAdmin ||
                                        (_servicePermission?.canDelete
                                                .contains('services') ??
                                            false),
                                    onEdit: () {
                                      if (!Globals.checkInternetWithToast()) {
                                        return;
                                      }
                                      showGeneralDialog(
                                        context: context,
                                        barrierColor: Colors.black54,
                                        barrierDismissible: true,
                                        barrierLabel: 'Edit Service',
                                        transitionDuration: const Duration(
                                          milliseconds: 300,
                                        ),
                                        pageBuilder:
                                            (
                                              context,
                                              animation,
                                              secondaryAnimation,
                                            ) {
                                              return Align(
                                                alignment:
                                                    Alignment.centerRight,
                                                child: Material(
                                                  color: Colors.transparent,
                                                  child: AddOrEditService(
                                                    service: rowServices[j],
                                                    edit: true,
                                                    onCreated: () {
                                                      Navigator.pop(context);
                                                    },
                                                  ),
                                                ),
                                              );
                                            },
                                        transitionBuilder:
                                            (
                                              context,
                                              animation,
                                              secondaryAnimation,
                                              child,
                                            ) {
                                              return SlideTransition(
                                                position:
                                                    Tween<Offset>(
                                                      begin: const Offset(1, 0),
                                                      end: Offset.zero,
                                                    ).animate(
                                                      CurvedAnimation(
                                                        parent: animation,
                                                        curve:
                                                            Curves.easeOutCubic,
                                                      ),
                                                    ),
                                                child: child,
                                              );
                                            },
                                      );
                                    },
                                    onDelete: () async {
                                      if (!Globals.checkInternetWithToast()) {
                                        return;
                                      }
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

                                        final service = rowServices[j];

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
                                            (canDelete &&
                                                !deleteNeedsApproval)) {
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
                                        } else if (canDelete &&
                                            deleteNeedsApproval) {
                                          // ── Send for approval ──────────────────────────────
                                          final approvalId = const Uuid().v4();
                                          final firmId =
                                              Globals.firmDetails?.id ?? '';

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
                                              'update_or_delete_row_id':
                                                  service.id,
                                              'old_data': jsonEncode({
                                                'id': service.id,
                                                'service_name':
                                                    service.serviceName,
                                                'amount': service.amount,
                                                'firm_id': service.firmId,
                                              }),
                                            },
                                          );

                                          final recipientIds =
                                              await getApprovalRecipients(
                                                'services',
                                              );
                                          if (context.mounted) {
                                            if (recipientIds.isNotEmpty) {
                                              final notificationOp = SyncOp(
                                                tableName: 'notifications',
                                                type: SyncType.insert,
                                                description:
                                                    'Created approval notification for service delete',
                                                data: {
                                                  'id': const Uuid().v4(),
                                                  'title':
                                                      'Service Delete Request',
                                                  'text':
                                                      'A request to delete "${service.serviceName}" has been submitted by ${user.name ?? 'Employee'}.',
                                                  'route_page':
                                                      'global_approval_phone',
                                                  'send_to': jsonEncode(
                                                    recipientIds,
                                                  ),
                                                },
                                              );
                                              await LocalToCloud.syncData(
                                                context: context,
                                                ops: [
                                                  approvalOp,
                                                  notificationOp,
                                                ],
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
                                ),
                                if (j < rowServices.length - 1)
                                  const SizedBox(width: 24),
                              ],
                              for (
                                int k = 0;
                                k < crossAxisCount - rowServices.length;
                                k++
                              ) ...[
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
