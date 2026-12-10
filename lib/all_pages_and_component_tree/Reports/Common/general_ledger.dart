import 'package:avdok/Global/functions/financial_year.dart';
import 'dart:async';
import 'dart:convert';
import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../database/database.dart';
import '../../../../services/globals.dart';
import '../../Accounts/Invoice/Common/cash_ledger.dart';
import '../../Accounts/Invoice/Common/client_picker_dialog.dart';
import '../Function/client_reports_excel.dart';
import '../Function/generate_ledger_pdf.dart';
import '../Function/report_excel.dart';
import '../../../../Global/functions/email_recipient_memory.dart';
import '../../Accounts/Invoice/Common/send_via_email_comp.dart'
    show clientEmailOf;
import '../../Accounts/Invoice/Common/send_via_whatsapp_comp.dart'
    show clientPhoneOf;
import 'report_email_button.dart';
import 'report_excel_button.dart';
import 'report_extra_columns_dialog.dart';
import 'report_live.dart';
import '../../../../Global/Components/section_card.dart';

class GeneralLedgerReport extends StatefulWidget {
  const GeneralLedgerReport({super.key});

  @override
  State<GeneralLedgerReport> createState() => _GeneralLedgerReportState();
}

class _GeneralLedgerReportState extends State<GeneralLedgerReport>
    with LiveFirmReport<GeneralLedgerReport> {
  static const String _allYears = 'all';

  /// A client id, or [CashLedger.pickerId] for the Cash Ledger (bills with no
  /// client: client_id empty and sale type Cash, paid on the spot).
  String? _selectedClientId;
  late String _selectedFy;

  bool get _cashSelected => _selectedClientId == CashLedger.pickerId;

  List<Client> _clients = [];
  StreamSubscription? _clientsSub;

  // The client's invoice / payment streams, created once per client instead
  // of on every rebuild.
  String? _streamsFor;
  Stream<List<Invoice>>? _invoiceStream;
  Stream<List<ReceiptPaymentData>>? _paymentStream;

  // Extra invoice columns chosen for the export in progress.
  List<ReportExtraColumn> _extraColumns = [];

  /// Asks which extra columns to add; false when the user cancels.
  Future<bool> _askExtraColumns() async {
    final picked = await showReportExtraColumnsDialog(context);
    if (picked == null) return false;
    _extraColumns = orderedExtraColumns(picked);
    return true;
  }

  @override
  void initState() {
    super.initState();
    _selectedFy = _currentFinancialYear();
    attachLiveFirm();
    _setupClientsStream();
  }

  @override
  void dispose() {
    detachLiveFirm();
    _clientsSub?.cancel();
    super.dispose();
  }

  @override
  void restartStreams() {
    _clients = [];
    _selectedClientId = null;
    _streamsFor = null;
    _setupClientsStream();
  }

  void _setupClientsStream() {
    _clientsSub?.cancel();
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;

    final query = db.select(db.clients)
      ..where((t) => t.rowDeleted.equals(false))
      ..where((t) => t.firmId.equals(firmId))
      ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]);

    _clientsSub = query.watch().listen((clients) {
      if (mounted && Globals.firmDetails?.id == firmId) {
        setState(() {
          _clients = clients;
          if (!_cashSelected &&
              !clients.any((client) => client.id == _selectedClientId)) {
            _selectedClientId = clients.firstOrNull?.id;
          }
        });
      }
    });
  }

  String _clientDisplayName(Client client) {
    final isReferred = client.clientSource == 'Referred';
    final primary = isReferred
        ? (client.refFirmName ?? client.name ?? 'Unknown')
        : (client.name ?? 'Unknown');
    final bracket = isReferred ? client.name : null;
    return bracket != null ? '$primary ($bracket)' : primary;
  }

  /// Organization financial years as short labels ("26-27", or "26" for a
  /// January start).
  static String _currentFinancialYear([DateTime? now]) {
    final fy = FinancialYear.current;
    return fy.shortLabel(fy.startYearOf(now ?? DateTime.now()));
  }

  String _financialYearOf(DateTime date) {
    final fy = FinancialYear.current;
    return fy.shortLabel(fy.startYearOf(date));
  }

  int _fyStartYear(String fy) {
    return 2000 + int.parse(fy.split('-').first);
  }

  List<String> _availableFinancialYears(
    List<Map<String, dynamic>> invoices,
    List<Map<String, dynamic>> payments,
  ) {
    final years = <String>{_currentFinancialYear()};
    for (final inv in invoices) {
      final d = _parseDate(inv['invoice_date']);
      if (d != null) years.add(_financialYearOf(d));
    }
    for (final p in payments) {
      final d = _parseDate(p['payment_date']);
      if (d != null) years.add(_financialYearOf(d));
    }
    final list = years.toList()..sort((a, b) => b.compareTo(a));
    return list;
  }

  static DateTime? _parseDate(dynamic v) {
    if (v == null) return null;
    if (v is DateTime) return v;
    return DateTime.tryParse(v.toString());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    if (_selectedClientId == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
            child: Row(
              children: [
                Expanded(
                  flex: 3,
                  child: _ClientDropdown(
                    clients: _clients,
                    selectedClientId: _selectedClientId,
                    onClientSelected: (id) {
                      setState(() {
                        _selectedClientId = id;
                        _selectedFy = _currentFinancialYear();
                      });
                    },
                    displayName: _clientDisplayName,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Expanded(
            child: _buildEmptyState(
              icon: Icons.person_search_rounded,
              message: 'Select a client to view accounts receivable',
              colorScheme: colorScheme,
              textTheme: textTheme,
            ),
          ),
        ],
      );
    }

    final clientId = _selectedClientId!;
    final selectedClient = _cashSelected
        ? CashLedger.placeholderClient()
        : _clients.where((client) => client.id == clientId).firstOrNull;

    // Drift streams - fetch from local database
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;
    final streamsFor = '$firmId|$clientId';

    if (_streamsFor != streamsFor) {
      _streamsFor = streamsFor;
      _invoiceStream =
          (db.select(db.invoices)
                ..where(
                  (t) => _cashSelected
                      ? t.clientId.isNull() &
                            t.saleType.equals(CashLedger.saleType)
                      : t.clientId.equals(clientId),
                )
                ..where((t) => t.firmId.equals(firmId ?? ''))
                ..where((t) => t.rowDeleted.equals(false))
                ..orderBy([(t) => OrderingTerm.desc(t.invoiceDate)]))
              .watch();
      // Cash Ledger bills are paid on the spot: there are no receipts.
      _paymentStream = _cashSelected
          ? Stream.value(const <ReceiptPaymentData>[])
          : (db.select(db.receiptPayment)
                  ..where((t) => t.clientId.equals(clientId))
                  ..where((t) => t.firmId.equals(firmId ?? ''))
                  ..where((t) => t.rowDeleted.equals(false))
                  ..orderBy([(t) => OrderingTerm.desc(t.paymentDate)]))
                .watch();
    }

    return StreamBuilder<List<Invoice>>(
      key: ValueKey(streamsFor),
      stream: _invoiceStream,
      builder: (context, invoiceSnap) {
        final invoicesLoading =
            invoiceSnap.connectionState == ConnectionState.waiting &&
            invoiceSnap.data == null;
        final invoiceRows = invoiceSnap.data ?? [];
        // Convert to Map format expected by existing code
        final invoices = invoiceRows
            .map(
              (inv) => {
                'id': inv.id,
                'invoice_number': inv.invoiceNumber,
                'invoice_date': inv.invoiceDate?.toIso8601String(),
                'client_id': inv.clientId,
                'grand_total': inv.grandTotal,
                'receipt_amount': inv.receiptAmount,
                'created_at': inv.createdAt.toIso8601String(),
                'row_deleted': inv.rowDeleted,
                'references': invoiceReferences(inv),
              },
            )
            .toList();

        return StreamBuilder<List<ReceiptPaymentData>>(
          stream: _paymentStream,
          builder: (context, paymentSnap) {
            final paymentsLoading =
                paymentSnap.connectionState == ConnectionState.waiting &&
                paymentSnap.data == null;
            final paymentRows = paymentSnap.data ?? [];
            // Convert to Map format expected by existing code
            final payments = paymentRows
                .map(
                  (p) => {
                    'id': p.id,
                    'payment_date': p.paymentDate?.toIso8601String(),
                    'transaction_type': p.transactionType,
                    'summary': p.summary,
                    'payment_amount': p.paymentAmount,
                    'payment_number': p.paymentNumber,
                    'client_id': p.clientId,
                    'per_invoice_payment': p.perInvoicePayment,
                    'created_at': p.createdAt.toIso8601String(),
                    'row_deleted': p.rowDeleted,
                  },
                )
                .toList();
            final isLoading = invoicesLoading || paymentsLoading;

            final availableFys = _availableFinancialYears(invoices, payments);
            if (_selectedFy != _allYears &&
                !availableFys.contains(_selectedFy)) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) {
                  setState(() {
                    final currentFy = _currentFinancialYear();
                    _selectedFy = availableFys.contains(currentFy)
                        ? currentFy
                        : (availableFys.isEmpty
                              ? _allYears
                              : availableFys.first);
                  });
                }
              });
            }

            final filteredInvoices = _selectedFy == _allYears
                ? invoices
                : invoices.where((inv) {
                    final d = _parseDate(inv['invoice_date']);
                    if (d == null) return false;
                    return _financialYearOf(d) == _selectedFy;
                  }).toList();

            final filteredPayments = _selectedFy == _allYears
                ? payments
                : payments.where((p) {
                    final d = _parseDate(p['payment_date']);
                    if (d == null) return false;
                    return _financialYearOf(d) == _selectedFy;
                  }).toList();

            final entries = _buildCombinedEntries(
              filteredInvoices,
              filteredPayments,
              invoices,
              payments,
            );

            double totalBilled = 0;
            for (final inv in filteredInvoices) {
              totalBilled += (inv['grand_total'] as num?)?.toDouble() ?? 0;
            }
            double totalReceived = 0;
            for (final p in filteredPayments) {
              totalReceived += (p['payment_amount'] as num?)?.toDouble() ?? 0;
            }

            if (_selectedFy != _allYears) {
              final selectedStartYear = _fyStartYear(_selectedFy);
              double priorBilled = 0;
              for (final inv in invoices) {
                final d = _parseDate(inv['invoice_date']);
                if (d == null) continue;
                if (_fyStartYear(_financialYearOf(d)) < selectedStartYear) {
                  priorBilled += (inv['grand_total'] as num?)?.toDouble() ?? 0;
                }
              }
              double priorReceived = 0;
              for (final p in payments) {
                final d = _parseDate(p['payment_date']);
                if (d == null) continue;
                if (_fyStartYear(_financialYearOf(d)) < selectedStartYear) {
                  priorReceived +=
                      (p['payment_amount'] as num?)?.toDouble() ?? 0;
                }
              }
              totalBilled += (priorBilled - priorReceived);
            }

            final outstanding = totalBilled - totalReceived;

            return SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
                    child: Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: _ClientDropdown(
                            clients: _clients,
                            selectedClientId: _selectedClientId,
                            onClientSelected: (id) {
                              setState(() {
                                _selectedClientId = id;
                                _selectedFy = _currentFinancialYear();
                              });
                            },
                            displayName: _clientDisplayName,
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          flex: 2,
                          child: _buildFyDropdown(
                            availableFys: availableFys,
                            colorScheme: colorScheme,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  if (isLoading)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 60),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Row(
                        children: [
                          Expanded(
                            child: _SummaryMetricCard(
                              label: 'Total Billed',
                              amount: totalBilled,
                              icon: Icons.receipt_long_rounded,
                              color: Colors.blue,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: _SummaryMetricCard(
                              label: 'Total Received',
                              amount: totalReceived,
                              icon: Icons.check_circle_outline_rounded,
                              color: Colors.green,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: _SummaryMetricCard(
                              label: 'Balance',
                              amount: outstanding,
                              icon: Icons.pending_actions_rounded,
                              color: outstanding > 0
                                  ? Colors.orange
                                  : Colors.green,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                      child: SectionCard(
                        title: 'Ledger',
                        icon: Icons.book_rounded,
                        headerActions: [
                          SectionCardActionButton(
                            icon: Icons.picture_as_pdf_rounded,
                            tooltip: 'Export PDF',
                            onPressed: () async {
                              if (!await _askExtraColumns()) return;
                              if (selectedClient != null) {
                                await _generatePdf(entries, selectedClient);
                              }
                            },
                            color: Colors.red,
                          ),
                          if (selectedClient != null) const SizedBox(width: 8),
                          if (selectedClient != null)
                            ReportExcelButton(
                              beforeExport: _askExtraColumns,
                              fileName: reportExcelFileName(
                                'General Ledger',
                                subject: _clientDisplayName(selectedClient),
                                period: _selectedFy == _allYears
                                    ? 'All Years'
                                    : 'FY $_selectedFy',
                              ),
                              buildBytes: () => buildGeneralLedgerXlsx(
                                entries: _reportEntries(entries),
                                clientName: _clientDisplayName(selectedClient),
                                financialYear: _selectedFy == _allYears
                                    ? 'All Years'
                                    : 'FY $_selectedFy',
                                firmName: Globals.firmDetails?.firmName ?? '',
                                extraColumns: _extraColumns,
                              ),
                            ),
                          if (selectedClient != null) const SizedBox(width: 8),
                          if (selectedClient != null)
                            ReportEmailButton(
                              beforeOpen: _askExtraColumns,
                              reportTitle: 'General Ledger',
                              periodLabel: _selectedFy == _allYears
                                  ? 'All Years'
                                  : 'FY $_selectedFy',
                              rememberScope: EmailRecipientMemory.clientScope(
                                _cashSelected
                                    ? CashLedger.pickerId
                                    : selectedClient.id,
                              ),
                              defaultEmail: clientEmailOf(selectedClient),
                              recipientName: _clientDisplayName(selectedClient),
                              defaultPhone: clientPhoneOf(selectedClient),
                              pdfFileName:
                                  '${selectedClient.name ?? 'Unknown'} - Ledger (${_selectedFy == _allYears ? 'All Years' : _selectedFy})',
                              buildPdf: () async => generateLedgerPdf(
                                client: selectedClient,
                                entries: _reportEntries(entries),
                                financialYear: _selectedFy == _allYears
                                    ? 'All Years'
                                    : _selectedFy,
                                firmDetails: await loadReportFirmRecord(),
                                extraColumns: _extraColumns,
                              ),
                              excelFileName: reportExcelFileName(
                                'General Ledger',
                                subject: _clientDisplayName(selectedClient),
                                period: _selectedFy == _allYears
                                    ? 'All Years'
                                    : 'FY $_selectedFy',
                              ),
                              buildExcel: () => buildGeneralLedgerXlsx(
                                entries: _reportEntries(entries),
                                clientName: _clientDisplayName(selectedClient),
                                financialYear: _selectedFy == _allYears
                                    ? 'All Years'
                                    : 'FY $_selectedFy',
                                firmName: Globals.firmDetails?.firmName ?? '',
                                extraColumns: _extraColumns,
                              ),
                            ),
                        ],
                        children: [
                          entries.isEmpty
                              ? Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 40,
                                  ),
                                  child: _buildEmptyState(
                                    icon: Icons.inbox_rounded,
                                    message:
                                        'No transactions found for the selected period',
                                    colorScheme: colorScheme,
                                    textTheme: textTheme,
                                  ),
                                )
                              : ListView.builder(
                                  shrinkWrap: true,
                                  physics: const NeverScrollableScrollPhysics(),
                                  itemCount: entries.length,
                                  itemBuilder: (context, index) {
                                    final entry = entries[index];
                                    return _LedgerEntryTile(
                                      entry: entry,
                                      isLast: index == entries.length - 1,
                                    );
                                  },
                                ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildEmptyState({
    required IconData icon,
    required String message,
    required ColorScheme colorScheme,
    required TextTheme textTheme,
  }) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            icon,
            size: 56,
            color: colorScheme.primary.withValues(alpha: 0.25),
          ),
          const SizedBox(height: 16),
          Text(
            message,
            style: textTheme.bodyLarge?.copyWith(
              color: colorScheme.onSurface.withValues(alpha: 0.4),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFyDropdown({
    required List<String> availableFys,
    required ColorScheme colorScheme,
  }) {
    final items = <DropdownMenuItem<String>>[
      const DropdownMenuItem<String>(
        value: _allYears,
        child: Text('All Years'),
      ),
      ...availableFys.map(
        (fy) => DropdownMenuItem<String>(value: fy, child: Text('FY $fy')),
      ),
    ];

    return CustomDropdown<String>(
      value: _selectedFy,
      title: 'Financial Year',
      items: items,
      onChanged: (val) {
        if (val != null) setState(() => _selectedFy = val);
      },
      hintText: 'Financial Year',
      validate: false,
      isRequired: false,
      menuMaxHeight: 280,
    );
  }

  List<_LedgerEntry> _buildCombinedEntries(
    List<Map<String, dynamic>> filteredInvoices,
    List<Map<String, dynamic>> filteredPayments,
    List<Map<String, dynamic>> allInvoices,
    List<Map<String, dynamic>> allPayments,
  ) {
    final invoiceMap = <String, Map<String, dynamic>>{};
    for (final inv in allInvoices) {
      invoiceMap[inv['id'] as String] = inv;
    }

    final entries = <_LedgerEntry>[];

    for (final inv in filteredInvoices) {
      final invoiceDate = _parseDate(inv['invoice_date']);
      final createdAt = _parseDate(inv['created_at']) ?? DateTime.now();
      entries.add(
        _LedgerEntry(
          date: invoiceDate ?? createdAt,
          type: _LedgerEntryType.invoice,
          invoiceNumber: (inv['invoice_number'] as String?) ?? 'Draft',
          amount: (inv['grand_total'] as num?)?.toDouble() ?? 0,
          receivedAmount: (inv['receipt_amount'] as num?)?.toDouble() ?? 0,
          references:
              (inv['references'] as Map<ReportExtraColumn, String>?) ??
              const {},
        ),
      );
    }

    for (final p in filteredPayments) {
      final paymentDate = _parseDate(p['payment_date']);
      final createdAt = _parseDate(p['created_at']) ?? DateTime.now();
      entries.add(
        _LedgerEntry(
          date: paymentDate ?? createdAt,
          type: _LedgerEntryType.payment,
          summary: p['summary'] as String?,
          transactionType: p['transaction_type'] as String?,
          paymentNumber: p['payment_number'] as String?,
          amount: (p['payment_amount'] as num?)?.toDouble() ?? 0,
          adjustedInvoiceNumbers: _adjustedInvoiceNumbers(
            p['per_invoice_payment'],
            invoiceMap,
          ),
        ),
      );
    }

    entries.sort((a, b) => b.date.compareTo(a.date));

    if (_selectedFy != _allYears) {
      final selectedStartYear = _fyStartYear(_selectedFy);
      double priorBilled = 0;
      for (final inv in allInvoices) {
        final d = _parseDate(inv['invoice_date']);
        if (d == null) continue;
        if (_fyStartYear(_financialYearOf(d)) < selectedStartYear) {
          priorBilled += (inv['grand_total'] as num?)?.toDouble() ?? 0;
        }
      }
      double priorReceived = 0;
      for (final p in allPayments) {
        final d = _parseDate(p['payment_date']);
        if (d == null) continue;
        if (_fyStartYear(_financialYearOf(d)) < selectedStartYear) {
          priorReceived += (p['payment_amount'] as num?)?.toDouble() ?? 0;
        }
      }
      final closing = priorBilled - priorReceived;
      if (closing != 0) {
        final fy = FinancialYear.current;
        final priorFyStartYear = selectedStartYear - 1;
        entries.add(
          _LedgerEntry(
            date: fy.lastDay(priorFyStartYear),
            type: _LedgerEntryType.previousYearClosing,
            summary: 'FY ${fy.shortLabel(priorFyStartYear)}',
            amount: closing,
          ),
        );
      }
    }

    return entries;
  }

  List<String> _adjustedInvoiceNumbers(
    dynamic perInvoicePayment,
    Map<String, Map<String, dynamic>> invoiceMap,
  ) {
    if (perInvoicePayment == null) return [];
    dynamic decoded;
    if (perInvoicePayment is String) {
      if (perInvoicePayment.isEmpty) return [];
      try {
        decoded = jsonDecode(perInvoicePayment);
      } catch (_) {
        return [];
      }
    } else {
      decoded = perInvoicePayment;
    }
    if (decoded is List) {
      return decoded.map((item) {
        if (item is Map) {
          final invoiceId = item['invoice_id'] as String?;
          return invoiceId != null
              ? (invoiceMap[invoiceId]?['invoice_number'] as String?) ??
                    'Unknown'
              : 'Unknown';
        }
        return 'Unknown';
      }).toList();
    } else if (decoded is Map) {
      return decoded.keys
          .map(
            (id) => (invoiceMap[id]?['invoice_number'] as String?) ?? 'Unknown',
          )
          .toList();
    }
    return [];
  }

  Future<void> _generatePdf(List<_LedgerEntry> entries, Client client) async {
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;
    Firm? firmRecord;

    if (firmId != null) {
      try {
        firmRecord = await (db.select(
          db.firms,
        )..where((t) => t.id.equals(firmId))).getSingleOrNull();
      } catch (e) {
        debugPrint('Error fetching firm details: $e');
      }
    }

    final pdfEntries = _reportEntries(entries);

    try {
      if (mounted) {
        await openLedgerPdf(
          context: context,
          client: client,
          entries: pdfEntries,
          financialYear: _selectedFy == _allYears ? 'All Years' : _selectedFy,
          firmDetails: firmRecord,
          extraColumns: _extraColumns,
        );
      }
    } catch (e) {
      debugPrint('Error generating PDF: $e');
    }
  }

  List<LedgerEntry> _reportEntries(List<_LedgerEntry> entries) {
    double runningBalance = 0;
    return entries.reversed.map((entry) {
      if (entry.type == _LedgerEntryType.invoice) {
        runningBalance += entry.amount;
      } else if (entry.type == _LedgerEntryType.payment) {
        runningBalance -= entry.amount;
      } else {
        runningBalance += entry.amount;
      }

      return LedgerEntry(
        date: entry.date,
        type: entry.type == _LedgerEntryType.invoice
            ? 'Invoice'
            : entry.type == _LedgerEntryType.payment
            ? 'Payment'
            : 'Opening',
        number: entry.type == _LedgerEntryType.invoice
            ? (entry.invoiceNumber ?? '')
            : (entry.paymentNumber ?? ''),
        paymentMode: entry.transactionType ?? '',
        invoiceAmount: entry.type == _LedgerEntryType.invoice
            ? entry.amount
            : 0,
        paymentAmount: entry.type == _LedgerEntryType.payment
            ? entry.amount
            : 0,
        balance: runningBalance,
        adjustedInvoice: entry.adjustedInvoiceNumbers.join(', '),
        references: entry.references,
      );
    }).toList();
  }
}

// ---------------------------------------------------------------------------
// Client Dropdown
// ---------------------------------------------------------------------------

class _ClientDropdown extends StatefulWidget {
  final List<Client> clients;
  final String? selectedClientId;
  final ValueChanged<String?> onClientSelected;
  final String Function(Client) displayName;

  const _ClientDropdown({
    required this.clients,
    required this.selectedClientId,
    required this.onClientSelected,
    required this.displayName,
  });

  @override
  State<_ClientDropdown> createState() => _ClientDropdownState();
}

class _ClientDropdownState extends State<_ClientDropdown> {
  final _controller = TextEditingController();

  @override
  void didUpdateWidget(covariant _ClientDropdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedClientId != widget.selectedClientId) {
      _updateClientName();
    }
  }

  void _updateClientName() {
    final selectedClient = widget.clients
        .where((c) => c.id == widget.selectedClientId)
        .toList();
    _controller.text = _cashSelected
        ? CashLedger.name
        : selectedClient.isNotEmpty
        ? widget.displayName(selectedClient.first)
        : '';
  }

  bool get _cashSelected => widget.selectedClientId == CashLedger.pickerId;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    final selectedClient = widget.clients
        .where((c) => c.id == widget.selectedClientId)
        .toList();

    final IconData? clientIcon = _cashSelected
        ? Icons.payments_rounded
        : selectedClient.isNotEmpty
        ? (selectedClient.first.clientSource == 'Referred'
              ? Icons.handshake_outlined
              : selectedClient.first.org == true
              ? Icons.business_rounded
              : Icons.person_rounded)
        : null;

    final clientName = _cashSelected
        ? CashLedger.name
        : selectedClient.isNotEmpty
        ? widget.displayName(selectedClient.first)
        : '';
    if (_controller.text != clientName) {
      _controller.text = clientName;
    }

    return CustomTextField(
      controller: _controller,
      hintText: 'Select Client',
      title: 'Client',
      isRequired: true,
      readOnly: true,
      showLeadingIcon: clientIcon != null,
      leadingIcon: clientIcon,
      onTap: () async {
        final selectedId = await ClientPickerDialog.show(
          context: context,
          selectedClientId: _cashSelected ? null : widget.selectedClientId,
          allowCashLedger: true,
          cashLedgerSelected: _cashSelected,
        );
        if (selectedId != null) {
          widget.onClientSelected(selectedId);
        }
      },
      showTrailingIcon: true,
      trailingIcon: Icons.arrow_drop_down_rounded,
      fillColor: colorScheme.primary.withValues(alpha: 0.05),
    );
  }
}

// ---------------------------------------------------------------------------
// Summary Metric Card
// ---------------------------------------------------------------------------

class _SummaryMetricCard extends StatelessWidget {
  final String label;
  final double amount;
  final IconData icon;
  final Color color;

  const _SummaryMetricCard({
    required this.label,
    required this.amount,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurface.withValues(alpha: 0.6),
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '\u20B9${NumberFormat('#,##,###.##').format(amount)}',
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onSurface,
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

// ---------------------------------------------------------------------------
// Ledger Entry
// ---------------------------------------------------------------------------

enum _LedgerEntryType { invoice, payment, previousYearClosing }

class _LedgerEntry {
  final DateTime date;
  final _LedgerEntryType type;
  final String? invoiceNumber;
  final String? summary;
  final String? transactionType;
  final String? paymentNumber;
  final double amount;
  final double receivedAmount;
  final List<String> adjustedInvoiceNumbers;
  final Map<ReportExtraColumn, String> references;

  _LedgerEntry({
    required this.date,
    required this.type,
    this.invoiceNumber,
    this.summary,
    this.transactionType,
    this.paymentNumber,
    this.amount = 0,
    this.receivedAmount = 0,
    this.adjustedInvoiceNumbers = const [],
    this.references = const {},
  });
}

// ---------------------------------------------------------------------------
// Ledger Entry Tile
// ---------------------------------------------------------------------------

class _LedgerEntryTile extends StatelessWidget {
  final _LedgerEntry entry;
  final bool isLast;

  const _LedgerEntryTile({required this.entry, this.isLast = false});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isInvoice = entry.type == _LedgerEntryType.invoice;
    final isPayment = entry.type == _LedgerEntryType.payment;
    final isClosing = entry.type == _LedgerEntryType.previousYearClosing;
    final currency = NumberFormat('#,##,###.##');

    if (isClosing) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Divider(
              color: colorScheme.outline.withValues(alpha: 0.4),
              height: 1,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.deepOrange.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.account_balance_wallet_rounded,
                    color: Colors.deepOrange,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Previous Year Closing',
                        style: textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: Colors.deepOrange,
                        ),
                      ),
                      if (entry.summary != null)
                        Text(
                          entry.summary!,
                          style: textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurface.withValues(alpha: 0.5),
                          ),
                        ),
                    ],
                  ),
                ),
                Text(
                  entry.amount >= 0
                      ? '\u20B9${currency.format(entry.amount)}'
                      : '- \u20B9${currency.format(entry.amount.abs())}',
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: Colors.deepOrange,
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    final dateStr = DateFormat('dd MMM yyyy').format(entry.date);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: isInvoice
                        ? Colors.blue.withValues(alpha: 0.1)
                        : Colors.green.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    isInvoice
                        ? Icons.receipt_long_rounded
                        : Icons.payments_rounded,
                    color: isInvoice ? Colors.blue : Colors.green,
                    size: 18,
                  ),
                ),
              ),
              const SizedBox(width: 12),

              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      dateStr,
                      style: textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onSurface.withValues(alpha: 0.7),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      isInvoice
                          ? 'Invoice ${entry.invoiceNumber ?? ''}'
                          : 'Payment${entry.paymentNumber != null ? ' #${entry.paymentNumber}' : ''}',
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (isPayment &&
                        entry.summary != null &&
                        entry.summary!.isNotEmpty)
                      Text(
                        entry.summary!,
                        style: textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurface.withValues(alpha: 0.5),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    if (isPayment && entry.transactionType != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.green.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            entry.transactionType!,
                            style: textTheme.bodySmall?.copyWith(
                              color: Colors.green,
                              fontWeight: FontWeight.w500,
                              fontSize: 10,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),

              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    isInvoice
                        ? '\u20B9${currency.format(entry.amount)}'
                        : '- \u20B9${currency.format(entry.amount)}',
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: isInvoice ? Colors.blue : Colors.green,
                    ),
                  ),
                  if (isInvoice && entry.receivedAmount > 0)
                    Text(
                      'Received: \u20B9${currency.format(entry.receivedAmount)}',
                      style: textTheme.bodySmall?.copyWith(color: Colors.green),
                    ),
                  if (isInvoice && (entry.amount - entry.receivedAmount) > 0)
                    Text(
                      'Pending: \u20B9${currency.format(entry.amount - entry.receivedAmount)}',
                      style: textTheme.bodySmall?.copyWith(
                        color: Colors.orange,
                      ),
                    ),
                  if (isPayment && entry.adjustedInvoiceNumbers.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 2,
                        alignment: WrapAlignment.end,
                        children: entry.adjustedInvoiceNumbers
                            .map(
                              (invNum) => Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.blue.withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(
                                    color: Colors.blue.withValues(alpha: 0.2),
                                  ),
                                ),
                                child: Text(
                                  invNum,
                                  style: textTheme.bodySmall?.copyWith(
                                    color: Colors.blue,
                                    fontWeight: FontWeight.w500,
                                    fontSize: 10,
                                  ),
                                ),
                              ),
                            )
                            .toList(),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        if (!isLast)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Divider(
              color: colorScheme.outline.withValues(alpha: 0.4),
              height: 1,
            ),
          ),
      ],
    );
  }
}
