import 'dart:async';
import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:rxdart/rxdart.dart';

import '../../../Master/Clients/Common/client_card.dart';
import '../Common/cash_ledger_view.dart';
import '../Common/client_ledger.dart';
import '../../Invoice/Common/cash_ledger.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../services/globals.dart';
import '../../../../Global/functions/home_tab_request.dart';
import '../../../../database/database.dart';

class ReceiptsWeb extends StatefulWidget {
  const ReceiptsWeb({super.key});

  @override
  State<ReceiptsWeb> createState() => _ReceiptsWebState();
}

class _ReceiptsWebState extends State<ReceiptsWeb> {
  final TextEditingController _searchController = TextEditingController();
  late FocusNode _searchFocusNode;
  final BehaviorSubject<String> _searchSubject = BehaviorSubject<String>.seeded(
    '',
  );

  String _selectedFilter = 'All';
  String? _selectedClientId;

  List<Client> _clients = [];
  bool _initialSelectionDone = false;
  String? _previousFirstClientId;

  StreamSubscription<List<Client>>? _clientsSub;
  final List<String> _filterOptions = ['All', 'Individuals', 'Organizations'];

  @override
  void initState() {
    super.initState();
    _searchFocusNode = FocusNode();
    _searchController.addListener(() {
      _searchSubject.add(_searchController.text);
    });

    _setupClientsStream();
    SectionFocusRequest.pending.addListener(_onFocusRequest);
    // Global search may have asked for a client before this page was built.
    _onFocusRequest();

    selectedTabId.addListener(_handleTabChange);
    if (selectedTabId.value == 'accounts_receipts') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _searchFocusNode.requestFocus();
      });
    }
  }

  @override
  void dispose() {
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
    final request = SectionFocusRequest.take('accounts_receipts');
    if (request != null) _focusClient(request.targetId);
  }

  /// Opens client [clientId] (its receipts ledger, picked in global search): shows all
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

  void _handleTabChange() {
    if (selectedTabId.value == 'accounts_receipts' && mounted) {
      Future.delayed(const Duration(milliseconds: 100), () {
        if (mounted && selectedTabId.value == 'accounts_receipts') {
          _searchFocusNode.requestFocus();
        }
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
          // Auto-select newly added client
          else if (isNewClientAdded && clients.isNotEmpty) {
            _selectedClientId = clients[0].id;
            _previousFirstClientId = clients[0].id;
          }
          // Reset selection if selected client no longer exists
          else if (_selectedClientId != null &&
              _selectedClientId != CashLedger.pickerId &&
              !clients.any((c) => c.id == _selectedClientId)) {
            _selectedClientId = clients.isNotEmpty ? clients[0].id : null;
            _previousFirstClientId = _selectedClientId;
          }
        });
      }
    });
  }

  /// The Cash Ledger entry shows for "All" types, and while a search text
  /// (if any) matches its name.
  bool get _showCashLedgerEntry {
    if (_selectedFilter != 'All') return false;
    final q = _searchSubject.value.trim().toLowerCase();
    return q.isEmpty || CashLedger.name.toLowerCase().contains(q);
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

    final filteredClients = _filterClients(_clients);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Row
          Row(
            children: [
              Icon(
                Icons.payments_rounded,
                size: 28,
                color: colorScheme.primary,
              ),
              const SizedBox(width: 12),
              Text(
                'Receipts',
                style: textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: colorScheme.onSurface,
                  letterSpacing: -0.5,
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),

          // Main View (Two Columns)
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Left Column: Clients List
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
                        // Search & Filter Dropdown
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
                        // Pinned Cash Ledger entry (bills without a client)
                        if (_showCashLedgerEntry)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
                            child: CashLedgerEntryCard(
                              isSelected:
                                  _selectedClientId == CashLedger.pickerId,
                              onTap: () => setState(
                                () => _selectedClientId = CashLedger.pickerId,
                              ),
                            ),
                          ),
                        const SizedBox(height: 10),

                        // Client Cards List
                        Expanded(
                          child: filteredClients.isEmpty
                              ? Center(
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
                                )
                              : ListView.builder(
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
                                        showRefFirmHeader: true,
                                        isSelected:
                                            _selectedClientId == client.id,
                                        onTap: () => setState(
                                          () => _selectedClientId = client.id,
                                        ),
                                        showEdit: false,
                                        showDelete: false,
                                        showLogs: false,
                                      ),
                                    );
                                  },
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 24),

                // Right Column: Details/Ledger View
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
                        // Ledger Title Header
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
                                Icons.receipt_long_rounded,
                                color: colorScheme.primary,
                                size: 20,
                              ),
                              const SizedBox(width: 12),
                              Text(
                                'Ledger',
                                style: textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),

                        // Ledger Details Content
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
                              : _selectedClientId == CashLedger.pickerId
                              ? const SingleChildScrollView(
                                  child: Padding(
                                    padding: EdgeInsets.all(24),
                                    child: CashLedgerView(),
                                  ),
                                )
                              : SingleChildScrollView(
                                  child: Padding(
                                    padding: const EdgeInsets.all(24),
                                    child: ClientLedger(
                                      client: _clients.firstWhere(
                                        (c) => c.id == _selectedClientId,
                                        orElse: () => Client(
                                          id: '',
                                          createdAt: DateTime.now(),
                                          name: null,
                                          org: false,
                                          rowDeleted: false,
                                        ),
                                      ),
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
}
