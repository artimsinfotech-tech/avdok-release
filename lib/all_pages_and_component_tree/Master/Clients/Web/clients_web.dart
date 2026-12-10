import 'dart:async';
import 'package:avdok/database/sync_to_drift_and_subscribe.dart'
    show SyncOnDemand;
import 'dart:convert';
import 'package:drift/drift.dart' hide Column;
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:rxdart/rxdart.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../Common/client_card.dart';
import '../Common/add_or_edit_client.dart';
import '../../../../Global/Components/section_card.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/Components/logs_view.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../services/globals.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/functions/home_tab_request.dart';
import '../../../../Global/functions/notification_recipients.dart';
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../services/approval_service.dart';

class ClientsWeb extends StatefulWidget {
  const ClientsWeb({super.key});

  @override
  State<ClientsWeb> createState() => _ClientsWebState();
}

class _ClientsWebState extends State<ClientsWeb> {
  bool _isValid(String? value) {
    if (value == null) return false;
    final trimmed = value.trim();
    if (trimmed.isEmpty) return false;
    if (trimmed.toUpperCase() == 'N/A') return false;
    return true;
  }

  final TextEditingController _searchController = TextEditingController();
  late FocusNode _searchFocusNode;
  final BehaviorSubject<String> _searchSubject = BehaviorSubject<String>.seeded(
    '',
  );
  String _selectedFilter = 'All';
  String? _selectedClientId;
  bool _isAdmin = false;
  Permission? _clientPermission;
  StreamSubscription<Permission>? _permissionSub;
  StreamSubscription<List<Client>>? _clientsSub;
  List<Client> _clients = [];
  bool _initialSelectionDone = false;
  String? _previousFirstClientId;
  late Stream<Map<String, dynamic>> _clientsDataStream;

  final List<String> _filterOptions = ['All', 'Individuals', 'Organizations'];

  @override
  void initState() {
    super.initState();
    _isAdmin = Globals.userDetails?.admin == true;
    _setupPermissionStream();
    _setupClientsStream();
    _searchFocusNode = FocusNode();
    _searchController.addListener(() {
      _searchSubject.add(_searchController.text);
    });

    // Combining Clients with Pending Approvals
    _clientsDataStream = Rx.combineLatest2(
      _getClientsStream(),
      ApprovalService.watchPendingApprovalIds('clients'),
      (clients, pendingIds) => {'clients': clients, 'pendingIds': pendingIds},
    );

    selectedTabId.addListener(_handleTabChange);
    SectionFocusRequest.pending.addListener(_onFocusRequest);
    // Global search may have asked for a client before this page was built.
    _onFocusRequest();

    if (selectedTabId.value == 'clients') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _searchFocusNode.requestFocus();
      });
    }
  }

  void _setupClientsStream() {
    _clientsSub?.cancel();
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;

    final query = db.select(db.clients)
      ..where((t) => t.rowDeleted.equals(false))
      ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]);

    if (firmId != null) {
      query.where((t) => t.firmId.equals(firmId));
    }

    _clientsSub = query.watch().listen((clients) {
      if (mounted) {
        setState(() {
          // Check if a new client was added (new first client that wasn't there before)
          final newFirstClient = clients.isNotEmpty ? clients[0].id : null;
          final isNewClientAdded =
              newFirstClient != null &&
              newFirstClient != _previousFirstClientId &&
              _clients.isNotEmpty;

          _clients = clients;

          // Auto-select first client on initial load
          if (!_initialSelectionDone && clients.isNotEmpty) {
            _selectedClientId = clients[0].id;
            _initialSelectionDone = true;
            _previousFirstClientId = clients[0].id;
          }
          // Auto-select newly added client (if it appears at the top due to desc ordering)
          else if (isNewClientAdded && clients.isNotEmpty) {
            _selectedClientId = clients[0].id;
            _previousFirstClientId = clients[0].id;
          }
          // Reset selection if selected client no longer exists in the list
          else if (_selectedClientId != null &&
              !clients.any((c) => c.id == _selectedClientId)) {
            _selectedClientId = clients.isNotEmpty ? clients[0].id : null;
            _previousFirstClientId = _selectedClientId;
          }
        });
      }
    });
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

  void _handleTabChange() {
    if (selectedTabId.value == 'clients' && mounted) {
      Future.delayed(const Duration(milliseconds: 100), () {
        if (mounted && selectedTabId.value == 'clients') {
          _searchFocusNode.requestFocus();
        }
      });
    }
  }

  void _handleEditClient(Client clientObj) {
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Edit Client',
      barrierColor: Colors.black.withValues(alpha: 0.5),
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (context, animation, secondaryAnimation) {
        return Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: Colors.transparent,
            child: SizedBox(
              width: 500,
              height: double.infinity,
              child: AddOrEditClient(
                client: clientObj,
                edit: true,
                onCreated: () {
                  Navigator.pop(context);
                  setState(() {});
                },
              ),
            ),
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        return SlideTransition(
          position:
              Tween<Offset>(
                begin: const Offset(1.0, 0.0),
                end: Offset.zero,
              ).animate(
                CurvedAnimation(
                  parent: animation,
                  curve: Curves.easeInOutCubic,
                ),
              ),
          child: child,
        );
      },
    );
  }

  Future<void> _handleDeleteClient(Client client) async {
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

    if (confirmed == true && mounted) {
      final db = AppDatabase.instance;

      // Partial sync: an old case of this client may not be on this device.
      if (!await SyncOnDemand.ensureClientCases(client.id)) {
        if (mounted) {
          ToastService.show(
            'Could not check this client\'s cases. Check your internet connection.',
            type: ToastType.error,
          );
        }
        return;
      }

      // ── Check if client is used in cases as applicant ──────────────────────
      final caseAsApplicant =
          await (db.select(db.cases)
                ..where((t) => t.applicantClientId.equals(client.id))
                ..limit(1))
              .getSingleOrNull();

      if (caseAsApplicant != null) {
        if (mounted) {
          ToastService.show(
            'This client is currently in use as an applicant in cases and cannot be deleted.',
            type: ToastType.error,
          );
        }
        return;
      }

      // ── Check if client is used in cases as respondent ─────────────────────
      final caseAsRespondent =
          await (db.select(db.cases)
                ..where((t) => t.respondentClientId.equals(client.id))
                ..limit(1))
              .getSingleOrNull();

      if (caseAsRespondent != null) {
        if (mounted) {
          ToastService.show(
            'This client is currently in use as a respondent in cases and cannot be deleted.',
            type: ToastType.error,
          );
        }
        return;
      }

      // ── Permission check ─────────────────────────────────
      final permission = await userPermission('clients');
      final user = Globals.userDetails;
      final isAdmin =
          user?.admin == true ||
          user?.adminAdvocate == true ||
          user?.designationId == null;

      if (!mounted) return;

      final bool canDelete = permission.hasCanDelete;
      final bool deleteNeedsApproval = permission.hasDeleteNeedsApproval;

      if (isAdmin || (canDelete && !deleteNeedsApproval)) {
        // ── Direct delete ──────────────────────────────────
        await LocalToCloud.syncData(
          context: context,
          ops: [
            SyncOp(
              tableName: 'clients',
              type: SyncType.delete,
              description: 'Deleted client: ${client.name}',
              data: {'id': client.id},
            ),
          ],
          popOnSuccess: false,
        );
        if (mounted) {
          ToastService.show('Client deleted successfully');
          setState(() {
            _selectedClientId = null;
          });
        }
      } else if (canDelete && deleteNeedsApproval) {
        // ── Send for approval ──────────────────────────────
        final approvalId = const Uuid().v4();
        final firmId = Globals.firmDetails?.id ?? '';

        final approvalOp = SyncOp(
          tableName: 'global_approval',
          type: SyncType.insert,
          description:
              'Sent client delete request for approval: ${client.name}',
          data: {
            'id': approvalId,
            'description': 'Client Delete Request: ${client.name}',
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
              'contact_person_name_for_org': client.contactPersonNameForOrg,
              'contact_person_designation_for_org':
                  client.contactPersonDesignationForOrg,
              'client_source': client.clientSource,
              'ref_firm_name': client.refFirmName,
              'firm_contact_number': client.firmContactNumber,
              'ref_firm_contact_person_name': client.refFirmContactPersonName,
              'ref_firm_address': client.refFirmAddress,
              'balance': client.balance,
              'gst_number': client.gstNumber,
              'ref_firm_email': client.refFirmEmail,
              'firm_id': firmId,
            }),
          },
        );

        final recipientIds = await getApprovalRecipients('clients');
        if (mounted) {
          if (recipientIds.isNotEmpty) {
            final notificationOp = SyncOp(
              tableName: 'notifications',
              type: SyncType.insert,
              description: 'Created approval notification for client delete',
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
          if (mounted) {
            ToastService.show('Delete request sent for approval');
          }
        }
      }
    }
  }

  void _handleViewLogs(Client client) {
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'View Logs',
      barrierColor: Colors.black.withValues(alpha: 0.5),
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (context, animation, secondaryAnimation) {
        return Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: Colors.transparent,
            child: SizedBox(
              width: 500,
              height: double.infinity,
              child: LogsView(title: client.name ?? 'Client', rowId: client.id),
            ),
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        return SlideTransition(
          position:
              Tween<Offset>(
                begin: const Offset(1.0, 0.0),
                end: Offset.zero,
              ).animate(
                CurvedAnimation(
                  parent: animation,
                  curve: Curves.easeInOutCubic,
                ),
              ),
          child: child,
        );
      },
    );
  }

  @override
  void dispose() {
    _permissionSub?.cancel();
    _clientsSub?.cancel();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _searchSubject.close();
    SectionFocusRequest.pending.removeListener(_onFocusRequest);
    selectedTabId.removeListener(_handleTabChange);
    super.dispose();
  }

  void _onFocusRequest() {
    if (!mounted) return;
    final request = SectionFocusRequest.take('clients');
    if (request != null) _focusClient(request.targetId);
  }

  /// Opens client [clientId] (its details, picked in global search): shows all
  /// client types, narrows the list to its name and selects it.
  Future<void> _focusClient(String clientId) async {
    var client = _clients.where((c) => c.id == clientId).firstOrNull;
    if (client == null) {
      final db = AppDatabase.instance;
      client =
          await (db.select(db.clients)..where(
                (t) => t.id.equals(clientId) & t.rowDeleted.equals(false),
              ))
              .getSingleOrNull();
    }
    if (!mounted || client == null) return;
    final name = (client.name ?? client.refFirmName ?? '').trim();
    _searchController.text = name;
    _searchSubject.add(name);
    setState(() {
      _selectedFilter = 'All';
      _selectedClientId = clientId;
    });
  }

  List<Client> _filterClients(List<Client> clients) {
    final searchQuery = _searchSubject.value.toLowerCase();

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
        final refFirm = (client.refFirmName ?? '').toLowerCase();

        return name.contains(searchQuery) ||
            email.contains(searchQuery) ||
            state.contains(searchQuery) ||
            refFirm.contains(searchQuery);
      }

      return true;
    }).toList();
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
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.person_pin_rounded,
                    size: 28,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'Clients',
                    style: textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: colorScheme.onSurface,
                      letterSpacing: -0.5,
                    ),
                  ),
                ],
              ),
              if (_isAdmin ||
                  (_clientPermission?.canCreate.contains('clients') ?? false))
                ElevatedButton.icon(
                  onPressed: () {
                    if (!Globals.checkInternetWithToast()) return;
                    showGeneralDialog(
                      context: context,
                      barrierDismissible: true,
                      barrierLabel: 'Add Client',
                      barrierColor: Colors.black.withValues(alpha: 0.5),
                      transitionDuration: const Duration(milliseconds: 300),
                      pageBuilder: (context, animation, secondaryAnimation) {
                        return Align(
                          alignment: Alignment.centerRight,
                          child: Material(
                            color: Colors.transparent,
                            child: SizedBox(
                              width: 500,
                              height: double.infinity,
                              child: AddOrEditClient(
                                onCreated: () {
                                  Navigator.pop(context);
                                  setState(() {});
                                },
                              ),
                            ),
                          ),
                        );
                      },
                      transitionBuilder:
                          (context, animation, secondaryAnimation, child) {
                            return SlideTransition(
                              position:
                                  Tween<Offset>(
                                    begin: const Offset(1.0, 0.0),
                                    end: Offset.zero,
                                  ).animate(
                                    CurvedAnimation(
                                      parent: animation,
                                      curve: Curves.easeInOutCubic,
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
                  icon: const Icon(Icons.add, size: 20),
                  label: const Text(
                    'New Client',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 20),

          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  flex: 1,
                  child: Container(
                    decoration: BoxDecoration(
                      color: colorScheme.outline.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: colorScheme.outline.withValues(alpha: 0.8),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Search + Filter
                        Padding(
                          padding: const EdgeInsets.all(16),
                          child: Row(
                            children: [
                              Expanded(
                                child: CustomTextField(
                                  controller: _searchController,
                                  focusNode: _searchFocusNode,
                                  hintText: 'Search clients...',
                                  showLeadingIcon: true,
                                  leadingIcon: CupertinoIcons.search,
                                  fillColor: colorScheme.primary.withValues(
                                    alpha: 0.05,
                                  ),
                                  onChanged: (val) {
                                    setState(() {});
                                  },
                                ),
                              ),
                              const SizedBox(width: 12),
                              SizedBox(
                                width: 150,
                                child: CustomDropdown<String>(
                                  value: _selectedFilter,
                                  hintText: 'Type',
                                  items: _filterOptions
                                      .map(
                                        (e) => DropdownMenuItem(
                                          value: e,
                                          child: Text(e),
                                        ),
                                      )
                                      .toList(),
                                  onChanged: (val) {
                                    if (val != null) {
                                      setState(() => _selectedFilter = val);
                                    }
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),

                        // Client List
                        Expanded(
                          child: StreamBuilder<Map<String, dynamic>>(
                            stream: _clientsDataStream,
                            builder: (context, snapshot) {
                              if (snapshot.connectionState ==
                                  ConnectionState.waiting) {
                                return const Center(
                                  child: CircularProgressIndicator(),
                                );
                              }

                              final data = snapshot.data;
                              final allClients =
                                  (data?['clients'] as List<Client>?) ?? [];
                              final pendingIds =
                                  (data?['pendingIds'] as List<String>?) ?? [];

                              // Apply filtering
                              final filteredClients = _filterClients(
                                allClients,
                              );

                              if (filteredClients.isEmpty) {
                                return Center(
                                  child: Padding(
                                    padding: const EdgeInsets.only(top: 40),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          CupertinoIcons.person_2,
                                          size: 48,
                                          color: colorScheme.primary.withValues(
                                            alpha: 0.3,
                                          ),
                                        ),
                                        const SizedBox(height: 16),
                                        Text(
                                          'No clients found',
                                          style: textTheme.bodyMedium?.copyWith(
                                            color: colorScheme.primary
                                                .withValues(alpha: 0.3),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              }

                              // Auto-select first client when list changes (filter/search)
                              if (_selectedClientId == null &&
                                  filteredClients.isNotEmpty) {
                                WidgetsBinding.instance.addPostFrameCallback((
                                  _,
                                ) {
                                  if (mounted) {
                                    setState(() {
                                      _selectedClientId = filteredClients[0].id;
                                    });
                                  }
                                });
                              }

                              return ListView.builder(
                                padding: const EdgeInsets.only(
                                  left: 16,
                                  right: 16,
                                  bottom: 16,
                                ),
                                itemCount: filteredClients.length,
                                itemBuilder: (context, index) {
                                  final client = filteredClients[index];
                                  return InkWell(
                                    key: ValueKey(client.id),
                                    onTap: () {
                                      setState(
                                        () => _selectedClientId = client.id,
                                      );
                                    },
                                    mouseCursor: SystemMouseCursors.click,
                                    hoverColor: Colors.transparent,
                                    splashColor: Colors.transparent,
                                    highlightColor: Colors.transparent,
                                    borderRadius: BorderRadius.circular(16),
                                    child: ClientCard(
                                      id: client.id,
                                      name: client.name ?? 'Unknown',
                                      email: client.email ?? 'N/A',
                                      address: client.address,
                                      state: client.state ?? 'N/A',
                                      isOrganization: client.org,
                                      clientSource: client.clientSource,
                                      refFirmName: client.refFirmName,
                                      refFirmAddress: client.refFirmAddress,
                                      balance: client.balance,
                                      isSelected:
                                          _selectedClientId == client.id,
                                      onTap: () => setState(
                                        () => _selectedClientId = client.id,
                                      ),
                                      showEdit:
                                          _isAdmin ||
                                          (_clientPermission?.canUpdate
                                                  .contains('clients') ??
                                              false),
                                      showDelete:
                                          _isAdmin ||
                                          (_clientPermission?.canDelete
                                                  .contains('clients') ??
                                              false),
                                      showLogs: _isAdmin,
                                      isPendingApproval: pendingIds.contains(
                                        client.id,
                                      ),
                                      onViewLogs: () {
                                        setState(
                                          () => _selectedClientId = client.id,
                                        );
                                        _handleViewLogs(client);
                                      },
                                      onEdit: () {
                                        if (!Globals.checkInternetWithToast()) {
                                          return;
                                        }
                                        setState(
                                          () => _selectedClientId = client.id,
                                        );
                                        _handleEditClient(client);
                                      },
                                      onDelete: () {
                                        if (!Globals.checkInternetWithToast()) {
                                          return;
                                        }
                                        setState(
                                          () => _selectedClientId = client.id,
                                        );
                                        _handleDeleteClient(client);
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
                ),
                const SizedBox(width: 24),
                Expanded(
                  flex: 1,
                  child: Container(
                    decoration: BoxDecoration(
                      color: colorScheme.outline.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: colorScheme.outline.withValues(alpha: 0.8),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(
                                color: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                              ),
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.person_outline_rounded,
                                color: colorScheme.primary,
                                size: 20,
                              ),
                              const SizedBox(width: 12),
                              Text(
                                'Client Details',
                                style: textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: _selectedClientId == null
                              ? Center(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        Icons.ads_click_outlined,
                                        size: 48,
                                        color: colorScheme.primary.withValues(
                                          alpha: 0.3,
                                        ),
                                      ),
                                      const SizedBox(height: 16),
                                      Text(
                                        'No client selected',
                                        style: textTheme.bodyLarge?.copyWith(
                                          color: colorScheme.primary.withValues(
                                            alpha: 0.3,
                                          ),
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              : SingleChildScrollView(
                                  child: Padding(
                                    padding: const EdgeInsets.all(24),
                                    child: _buildClientDetails(
                                      context,
                                      theme,
                                      colorScheme,
                                    ),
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
        ],
      ),
    );
  }

  Widget _buildClientDetails(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    final client = _clients.firstWhere(
      (c) => c.id == _selectedClientId,
      orElse: () => Client(
        id: '',
        createdAt: DateTime.now(),
        name: null,
        contactNumber1: null,
        contactNumber2: null,
        email: null,
        address: null,
        state: null,
        pincode: null,
        firmId: null,
        fathersName: null,
        spouseName: null,
        org: false,
        contactPersonNameForOrg: null,
        updatedAt: null,
        rowDeleted: false,
      ),
    );

    if (client.id.isEmpty) {
      return const Center(child: Text('Client detail not found'));
    }

    final isOrganization = client.org;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Detail Header
        Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: colorScheme.primaryContainer.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: colorScheme.outline.withValues(alpha: 0.8),
            ),
          ),
          child: Row(
            children: [
              CircleAvatar(
                radius: 36,
                backgroundColor: colorScheme.primary.withValues(alpha: 0.1),
                child: Icon(
                  isOrganization
                      ? Icons.business_rounded
                      : Icons.person_rounded,
                  color: colorScheme.primary,
                  size: 36,
                ),
              ),
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      client.name ?? 'Unknown',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    if (_isValid(client.email))
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              client.email!,
                              style: theme.textTheme.titleSmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          InkWell(
                            onTap: () async {
                              await Clipboard.setData(
                                ClipboardData(text: client.email!),
                              );
                              if (!mounted) return;
                              ToastService.show('Email copied to clipboard');
                            },
                            mouseCursor: SystemMouseCursors.click,
                            child: Icon(
                              Icons.copy_outlined,
                              size: 16,
                              color: colorScheme.primary,
                            ),
                          ),
                        ],
                      ),
                    if (!isOrganization && _isValid(client.contactNumber1)) ...[
                      const SizedBox(height: 2),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              client.contactNumber1!,
                              style: theme.textTheme.titleSmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          InkWell(
                            onTap: () async {
                              final Uri launchUri = Uri(
                                scheme: 'tel',
                                path: client.contactNumber1,
                              );
                              if (await canLaunchUrl(launchUri)) {
                                await launchUrl(launchUri);
                              } else {
                                if (!mounted) return;
                                ToastService.show(
                                  'Could not open dialer',
                                  type: ToastType.error,
                                );
                              }
                            },
                            mouseCursor: SystemMouseCursors.click,
                            child: Icon(
                              Icons.phone_outlined,
                              size: 16,
                              color: colorScheme.primary,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: isOrganization
                          ? Colors.blue.withValues(alpha: 0.1)
                          : Colors.green.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: isOrganization
                            ? Colors.blue.withValues(alpha: 0.3)
                            : Colors.green.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Text(
                      isOrganization ? 'ORGANIZATION' : 'INDIVIDUAL',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: isOrganization ? Colors.blue : Colors.green,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  if (_isValid(client.clientSource) &&
                      client.clientSource == 'Referred') ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.orange.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: Colors.orange.withValues(alpha: 0.3),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.handshake_outlined,
                            size: 14,
                            color: Colors.orange.shade700,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'REFERRED',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: Colors.orange.shade700,
                              fontWeight: FontWeight.bold,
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
        ),
        const SizedBox(height: 24),

        // ── Outstanding Card ──────────────────────────────────────────
        if (_isValid(client.balance) &&
            (double.tryParse(client.balance!) ?? 0) != 0) ...[
          Builder(
            builder: (context) {
              final balance = double.tryParse(client.balance!) ?? 0;
              final isNegative = balance < 0;
              return Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                decoration: BoxDecoration(
                  color: isNegative
                      ? colorScheme.error.withValues(alpha: 0.08)
                      : Colors.green.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isNegative
                        ? colorScheme.error.withValues(alpha: 0.3)
                        : Colors.green.withValues(alpha: 0.3),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      isNegative
                          ? Icons.arrow_upward_rounded
                          : Icons.arrow_downward_rounded,
                      size: 20,
                      color: isNegative ? colorScheme.error : Colors.green,
                    ),
                    const SizedBox(width: 12),
                    Text(
                      'Outstanding',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '₹${NumberFormat('#,##0.00').format(balance.abs())}',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: isNegative ? colorScheme.error : Colors.green,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 24),
        ],

        // ── Referral Details Card ─────────────────────────────────────
        if (client.clientSource == 'Referred' &&
            (_isValid(client.refFirmName) ||
                _isValid(client.refFirmAddress) ||
                _isValid(client.refFirmEmail))) ...[
          SectionCard(
            title: 'Referral Details',
            icon: Icons.handshake_rounded,
            children: [
              if (_isValid(client.refFirmName))
                _buildDetailRow(
                  Icons.business_center_outlined,
                  'Firm Name',
                  client.refFirmName,
                ),
              if (_isValid(client.refFirmAddress))
                _buildDetailRow(
                  Icons.location_on_outlined,
                  'Firm Address',
                  client.refFirmAddress,
                ),
              if (_isValid(client.refFirmEmail))
                _buildDetailRow(
                  Icons.email_outlined,
                  'Firm Email',
                  client.refFirmEmail,
                ),
            ],
          ),
          const SizedBox(height: 24),
        ],

        // Basic Details Card (Organization only)
        if (isOrganization &&
            (_isValid(client.contactNumber1) ||
                _isValid(client.contactNumber2) ||
                _isValid(client.contactPersonNameForOrg) ||
                _isValid(client.contactPersonDesignationForOrg))) ...[
          SectionCard(
            title: 'Basic Details',
            icon: CupertinoIcons.person_crop_circle_fill,
            children: [
              _buildDetailRow(
                Icons.phone_outlined,
                'Phone',
                client.contactNumber1,
              ),
              _buildDetailRow(
                Icons.phone_android_outlined,
                'Optional Phone',
                client.contactNumber2,
              ),
              _buildDetailRow(
                Icons.person_outline,
                'Contact Person',
                client.contactPersonNameForOrg,
              ),
              _buildDetailRow(
                Icons.badge_outlined,
                'Contact Person Designation',
                client.contactPersonDesignationForOrg,
              ),
            ],
          ),
          const SizedBox(height: 24),
        ],

        // Address Card
        if (_isValid(client.address) ||
            _isValid(client.state) ||
            _isValid(client.pincode)) ...[
          SectionCard(
            title: 'Address',
            icon: CupertinoIcons.location_solid,
            children: [
              _buildDetailRow(
                Icons.location_on_outlined,
                'Full Address',
                client.address,
              ),
              _buildDetailRow(
                Icons.location_city_outlined,
                'State',
                client.state,
              ),
              _buildDetailRow(Icons.pin_outlined, 'Pincode', client.pincode),
            ],
          ),
          const SizedBox(height: 24),
        ],

        // GST Card
        if (_isValid(client.gstNumber)) ...[
          SectionCard(
            title: 'GST Details',
            icon: CupertinoIcons.doc_text_fill,
            children: [
              _buildDetailRow(
                Icons.receipt_long_outlined,
                'GSTIN',
                client.gstNumber,
              ),
            ],
          ),
          const SizedBox(height: 24),
        ],

        // Extra Contacts Card (Individual only)
        if (!isOrganization &&
            (_isValid(client.fathersName) ||
                _isValid(client.contactNumber2) ||
                _isValid(client.spouseName))) ...[
          SectionCard(
            title: 'Extra Contacts',
            icon: CupertinoIcons.person_2,
            children: [
              _buildDetailRow(
                Icons.person_outline,
                "Father's Name",
                client.fathersName,
              ),
              _buildDetailRow(
                Icons.phone_outlined,
                "Father's Phone",
                client.contactNumber2,
              ),
              _buildDetailRow(
                Icons.favorite_outline,
                "Spouse's Name",
                client.spouseName,
              ),
            ],
          ),
          const SizedBox(height: 24),
        ],
      ],
    );
  }

  Widget _buildDetailRow(IconData icon, String label, String? value) {
    if (!_isValid(value)) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: colorScheme.onSurfaceVariant),
          const SizedBox(width: 12),
          SizedBox(
            width: 120,
            child: Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value!,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
