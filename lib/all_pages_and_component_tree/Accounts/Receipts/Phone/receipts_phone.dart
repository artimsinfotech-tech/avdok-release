import 'package:avdok/Global/widgets/app_back_button.dart';
import 'package:avdok/Global/widgets/phone_scaffold.dart';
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
import '../../../../Global/widgets/filter_chip_widget.dart';
import '../../../../services/globals.dart';
import '../../../../database/database.dart';
import '../../../../services/approval_service.dart';

class ReceiptsPhone extends StatefulWidget {
  const ReceiptsPhone({super.key});

  @override
  State<ReceiptsPhone> createState() => _ReceiptsPhoneState();
}

class _ReceiptsPhoneState extends State<ReceiptsPhone> {
  String _searchQuery = '';
  String _selectedFilter = 'All';
  late Stream<Map<String, dynamic>> _clientsDataStream;

  final List<String> _filterOptions = ['All', 'Individuals', 'Organizations'];

  @override
  void initState() {
    super.initState();
    _clientsDataStream = Rx.combineLatest2(
      _getClientsStream(),
      ApprovalService.watchPendingApprovalIds('receipt_payment'),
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

  List<Client> _filterClients(List<Client> clients) {
    final searchQuery = _searchQuery.toLowerCase();

    return clients.where((client) {
      if (_selectedFilter == 'Individuals' && client.org == true) return false;
      if (_selectedFilter == 'Organizations' && client.org == false) {
        return false;
      }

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

    return PhoneScaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        leading: const AppBackButton(),
        backgroundColor: colorScheme.surface,
        elevation: 0,
        title: Align(
          alignment: Alignment.centerRight,
          child: Text(
            'Receipts',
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
                // Search Bar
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

                // Filter Chips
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

            // Client Cards List
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: StreamBuilder<Map<String, dynamic>>(
                stream: _clientsDataStream,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator());
                  }

                  final data = snapshot.data;
                  final allClients =
                      (data?['clients'] as List<Client>?) ?? [];
                  final pendingIds =
                      (data?['pendingIds'] as List<String>?) ?? [];

                  final filteredClients = _filterClients(allClients);

                  final showCashEntry = _selectedFilter == 'All' &&
                      (_searchQuery.trim().isEmpty ||
                          CashLedger.name
                              .toLowerCase()
                              .contains(_searchQuery.trim().toLowerCase()));

                  if (filteredClients.isEmpty && !showCashEntry) {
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
                            _searchQuery.isNotEmpty ||
                                    _selectedFilter != 'All'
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

                  final offset = showCashEntry ? 1 : 0;
                  return ListView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    padding: const EdgeInsets.only(bottom: 16),
                    itemCount: filteredClients.length + offset,
                    itemBuilder: (context, index) {
                      if (showCashEntry && index == 0) {
                        return CashLedgerEntryCard(
                          isSelected: false,
                          onTap: () => _showCashLedgerBottomSheet(context),
                        );
                      }
                      final client = filteredClients[index - offset];
                      return ClientCard(
                        id: client.id,
                        name: client.name ?? 'Unknown',
                        email: client.email,
                        address: client.address,
                        state: client.state,
                        isOrganization: client.org,
                        clientSource: client.clientSource,
                        refFirmName: client.refFirmName,
                        refFirmAddress: client.refFirmAddress,
                        balance: client.balance,
                        showRefFirmHeader: true,
                        isSelected: false,
                        onTap: () {
                          _showClientLedgerBottomSheet(context, client);
                        },
                        showEdit: false,
                        showDelete: false,
                        showLogs: false,
                        isPendingApproval: pendingIds.contains(client.id),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showClientLedgerBottomSheet(BuildContext context, Client client) =>
      _showLedgerSheet(context, ClientLedger(client: client));

  void _showCashLedgerBottomSheet(BuildContext context) =>
      _showLedgerSheet(context, const CashLedgerView());

  void _showLedgerSheet(BuildContext context, Widget ledger) {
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
          child: Column(
            children: [
              // Drag Handle
              Container(
                margin: const EdgeInsets.only(top: 12),
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Theme.of(context)
                      .colorScheme
                      .outline
                      .withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              // Ledger Content
              Expanded(
                child: SingleChildScrollView(
                  controller: scrollController,
                  padding: const EdgeInsets.all(16),
                  child: ledger,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
