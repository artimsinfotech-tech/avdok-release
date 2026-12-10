import 'package:avdok/Global/widgets/app_back_button.dart';
import 'package:avdok/database/sync_to_drift_and_subscribe.dart'
    show SyncOnDemand;
import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'dart:async';
import 'dart:convert';
import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:rxdart/rxdart.dart';
import 'package:uuid/uuid.dart';

import '../Common/client_card.dart';
import '../Common/add_or_edit_client.dart';
import 'client_details_bottom_sheet.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/widgets/filter_chip_widget.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/Components/logs_view.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../services/globals.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/functions/notification_recipients.dart';
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../services/approval_service.dart';

class ClientsPhone extends StatefulWidget {
  const ClientsPhone({super.key});

  @override
  State<ClientsPhone> createState() => _ClientsPhoneState();
}

class _ClientsPhoneState extends State<ClientsPhone> {
  String _selectedFilter = 'All';
  String _searchQuery = '';
  late Stream<Map<String, dynamic>> _clientsDataStream;
  bool _isAdmin = false;
  Permission? _clientPermission;
  StreamSubscription<Permission>? _permissionSub;

  final List<String> _filterOptions = ['All', 'Individuals', 'Organizations'];

  @override
  void initState() {
    super.initState();
    _isAdmin = Globals.userDetails?.admin == true;
    _setupPermissionStream();

    _clientsDataStream = Rx.combineLatest2(
      _getClientsStream(),
      ApprovalService.watchPendingApprovalIds('clients'),
      (clients, pendingIds) => {'clients': clients, 'pendingIds': pendingIds},
    );
  }

  Stream<List<Client>> _getClientsStream() {
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;

    final query = db.select(db.clients)
      ..where((t) => t.rowDeleted.equals(false))
      ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]);

    if (firmId != null) {
      query.where((t) => t.firmId.equals(firmId));
    }

    return query.watch();
  }

  void _setupPermissionStream() {
    _permissionSub?.cancel();
    _permissionSub = watchUserPermission('clients').listen((perm) {
      if (mounted) {
        setState(() {
          _clientPermission = perm;
        });
      }
    });
  }

  @override
  void dispose() {
    _permissionSub?.cancel();
    super.dispose();
  }

  List<Client> _filterClients(List<Client> clients) {
    final searchQuery = _searchQuery.toLowerCase();

    return clients.where((client) {
      // Filter by type
      if (_selectedFilter == 'Individuals' && client.org == true) {
        return false;
      }
      if (_selectedFilter == 'Organizations' && client.org == false) {
        return false;
      }

      // Filter by search
      if (searchQuery.isNotEmpty) {
        final name = (client.name ?? '').toLowerCase();
        final email = (client.email ?? '').toLowerCase();
        final state = (client.state ?? '').toLowerCase();

        return name.contains(searchQuery) ||
            email.contains(searchQuery) ||
            state.contains(searchQuery);
      }

      return true;
    }).toList();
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
            'Clients',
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
                    hintText: 'Search clients...',
                    showLeadingIcon: true,
                    leadingIcon: CupertinoIcons.search,
                    fillColor: colorScheme.primary.withValues(alpha: 0.05),
                    onChanged: (value) {
                      setState(() {
                        _searchQuery = value;
                      });
                    },
                  ),
                ),
                const SizedBox(height: 12),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      const SizedBox(width: 20),
                      ..._filterOptions.map((filter) {
                        return Row(
                          children: [
                            FilterChipWidget(
                              label: filter,
                              isSelected: _selectedFilter == filter,
                              onTap: () {
                                setState(() => _selectedFilter = filter);
                              },
                            ),
                            const SizedBox(width: 8),
                          ],
                        );
                      }),
                      const SizedBox(width: 20),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: StreamBuilder<Map<String, dynamic>>(
                stream: _clientsDataStream,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator());
                  }

                  final data = snapshot.data;
                  final allClients = (data?['clients'] as List<Client>?) ?? [];
                  final pendingIds =
                      (data?['pendingIds'] as List<String>?) ?? [];

                  // Apply filtering
                  final filteredClients = _filterClients(allClients);

                  if (filteredClients.isEmpty) {
                    return Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            CupertinoIcons.person_2,
                            size: 48,
                            color: colorScheme.primary.withValues(alpha: 0.3),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            _searchQuery.isNotEmpty || _selectedFilter != 'All'
                                ? 'No clients match your filters'
                                : 'No clients found',
                            style: textTheme.titleMedium?.copyWith(
                              color: colorScheme.primary.withValues(alpha: 0.3),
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
                    itemCount: filteredClients.length,
                    itemBuilder: (context, index) {
                      final client = filteredClients[index];
                      return ClientCard(
                        id: client.id,
                        name: client.name ?? 'Unknown',
                        email: client.email,
                        state: client.state,
                        isOrganization: client.org,
                        clientSource: client.clientSource,
                        refFirmName: client.refFirmName,
                        refFirmAddress: client.refFirmAddress,
                        balance: client.balance,
                        isSelected: false,
                        onTap: () {
                          _showClientDetailsBottomSheet(context, client);
                        },
                        showEdit:
                            _isAdmin ||
                            (_clientPermission?.canUpdate.contains('clients') ??
                                false),
                        showDelete:
                            _isAdmin ||
                            (_clientPermission?.canDelete.contains('clients') ??
                                false),
                        showLogs: _isAdmin,
                        isPendingApproval: pendingIds.contains(client.id),
                        onViewLogs: () {
                          _showClientLogsBottomSheet(context, client);
                        },
                        onEdit: () {
                          if (!Globals.checkInternetWithToast()) return;
                          _showAddClientBottomSheet(context, client: client);
                        },
                        onDelete: () async {
                          if (!Globals.checkInternetWithToast()) return;

                          final confirmed = await ConfirmationDialog.show(
                            context: context,
                            title: 'Delete Client',
                            message:
                                'Are you sure you want to delete "${client.name}"? This action cannot be undone.',
                            confirmText: 'Delete',
                            isDestructive: true,
                            icon: Icons.delete_outline_rounded,
                            onConfirm: () {},
                          );

                          if (confirmed == true && context.mounted) {
                            final db = AppDatabase.instance;

                            // Partial sync: an old case of this client may not be on this device.
                            if (!await SyncOnDemand.ensureClientCases(
                              client.id,
                            )) {
                              if (context.mounted) {
                                ToastService.show(
                                  'Could not check this client\'s cases. Check your internet connection.',
                                  type: ToastType.error,
                                );
                              }
                              return;
                            }

                            // Check if client is used in cases as applicant
                            final caseAsApplicant =
                                await (db.select(db.cases)
                                      ..where(
                                        (t) => t.applicantClientId.equals(
                                          client.id,
                                        ),
                                      )
                                      ..limit(1))
                                    .getSingleOrNull();

                            if (caseAsApplicant != null) {
                              if (context.mounted) {
                                ToastService.show(
                                  'This client is currently in use as an applicant in cases and cannot be deleted.',
                                  type: ToastType.error,
                                );
                              }
                              return;
                            }

                            // Check if client is used in cases as respondent
                            final caseAsRespondent =
                                await (db.select(db.cases)
                                      ..where(
                                        (t) => t.respondentClientId.equals(
                                          client.id,
                                        ),
                                      )
                                      ..limit(1))
                                    .getSingleOrNull();

                            if (caseAsRespondent != null) {
                              if (context.mounted) {
                                ToastService.show(
                                  'This client is currently in use as a respondent in cases and cannot be deleted.',
                                  type: ToastType.error,
                                );
                              }
                              return;
                            }

                            // Permission check
                            final permission = await userPermission('clients');
                            final user = Globals.userDetails;
                            final isAdmin =
                                user?.admin == true ||
                                user?.adminAdvocate == true ||
                                user?.designationId == null;

                            if (!context.mounted) return;

                            final bool canDelete = permission.hasCanDelete;
                            final bool deleteNeedsApproval =
                                permission.hasDeleteNeedsApproval;

                            if (isAdmin ||
                                (canDelete && !deleteNeedsApproval)) {
                              // Direct delete
                              await LocalToCloud.syncData(
                                context: context,
                                ops: [
                                  SyncOp(
                                    tableName: 'clients',
                                    type: SyncType.delete,
                                    description:
                                        'Deleted client: ${client.name}',
                                    data: {'id': client.id},
                                  ),
                                ],
                                popOnSuccess: false,
                              );
                              if (context.mounted) {
                                ToastService.show(
                                  'Client deleted successfully',
                                );
                              }
                            } else if (canDelete && deleteNeedsApproval) {
                              // Send for approval
                              final approvalId = const Uuid().v4();
                              final firmId = Globals.firmDetails?.id ?? '';

                              final approvalOp = SyncOp(
                                tableName: 'global_approval',
                                type: SyncType.insert,
                                description:
                                    'Sent client delete request for approval: ${client.name}',
                                data: {
                                  'id': approvalId,
                                  'description':
                                      'Client Delete Request: ${client.name}',
                                  'approval_type': 'Delete',
                                  'status': 'Pending',
                                  'action_by': user!.id,
                                  'firm_id': firmId,
                                  'table_name': 'clients',
                                  'update_or_delete_row_id': client.id,
                                  'old_data': jsonEncode({
                                    'id': client.id,
                                    'name': client.name,
                                    'contact_number_1': client.contactNumber1,
                                    'contact_number_2': client.contactNumber2,
                                    'email': client.email,
                                    'address': client.address,
                                    'state': client.state,
                                    'pincode': client.pincode,
                                    'fathers_name': client.fathersName,
                                    'spouse_name': client.spouseName,
                                    'org': client.org,
                                    'contact_person_name_for_org':
                                        client.contactPersonNameForOrg,
                                    'contact_person_designation_for_org':
                                        client.contactPersonDesignationForOrg,
                                    'firm_id': firmId,
                                  }),
                                },
                              );

                              final recipientIds = await getApprovalRecipients(
                                'clients',
                              );
                              if (context.mounted) {
                                if (recipientIds.isNotEmpty) {
                                  final notificationOp = SyncOp(
                                    tableName: 'notifications',
                                    type: SyncType.insert,
                                    description:
                                        'Created approval notification for client delete',
                                    data: {
                                      'id': const Uuid().v4(),
                                      'title': 'Client Delete Request',
                                      'text':
                                          'A request to delete "${client.name}" has been submitted by ${user.name ?? 'Employee'}.',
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
                (_clientPermission?.canCreate.contains('clients') ?? false))
          ? FloatingActionButton.extended(
              onPressed: () {
                if (!Globals.checkInternetWithToast()) return;
                FocusManager.instance.primaryFocus?.unfocus();
                _showAddClientBottomSheet(context);
              },
              backgroundColor: colorScheme.primary,
              foregroundColor: colorScheme.onPrimary,
              icon: const Icon(Icons.add),
              label: const Text('New Client'),
            )
          : null,
    );
  }

  void _showClientDetailsBottomSheet(BuildContext context, Client client) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: true,
      enableDrag: true,
      backgroundColor: Colors.transparent,
      builder: (context) => ClientDetailsBottomSheet(
        client: client,
        onEdit: () {
          if (!Globals.checkInternetWithToast()) return;
          Navigator.of(context).pop();
          _showAddClientBottomSheet(context, client: client);
        },
      ),
    );
  }

  void _showClientLogsBottomSheet(BuildContext context, Client client) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: true,
      enableDrag: true,
      backgroundColor: Colors.transparent,
      builder: (context) => DraggableScrollableSheet(
        initialChildSize: 0.9,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        builder: (context, scrollController) => Container(
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: LogsView(title: client.name ?? 'Client', rowId: client.id),
        ),
      ),
    );
  }

  void _showAddClientBottomSheet(BuildContext context, {Client? client}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      builder: (context) => Center(
        child: AddOrEditClient(
          client: client,
          edit: client != null,
          onCreated: () {
            // Close the bottom sheet after successful operation
            Navigator.of(context).pop();
          },
        ),
      ),
    );
  }
}
