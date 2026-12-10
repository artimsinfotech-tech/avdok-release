import 'dart:async';
import 'package:drift/drift.dart' hide Column;
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../database/database.dart';
import '../../../../services/globals.dart';
import '../../Accounts/Invoice/Common/cash_ledger.dart';
import '../Function/client_reports_excel.dart';
import '../Function/generate_sale_analysis_pdf.dart';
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

class SaleAnalysisReport extends StatefulWidget {
  const SaleAnalysisReport({super.key});

  @visibleForTesting
  static void resetMemory() => _SaleAnalysisReportState.resetMemory();

  @override
  State<SaleAnalysisReport> createState() => _SaleAnalysisReportState();
}

class _SaleAnalysisReportState extends State<SaleAnalysisReport>
    with LiveFirmReport<SaleAnalysisReport> {
  static final Map<String, List<String>> _memorySelectedClientsByFirm = {};

  @visibleForTesting
  static void resetMemory() {
    _memorySelectedClientsByFirm.clear();
  }

  /// Client ids, plus [CashLedger.pickerId] when the Cash Ledger (bills with
  /// no client, paid on the spot) is selected too.
  List<String> _selectedClientIds = [];

  bool get _cashSelected => _selectedClientIds.contains(CashLedger.pickerId);

  /// Every selectable id: the clients and the Cash Ledger.
  Set<String> get _selectableIds => {
    for (final c in _clients) c.id,
    CashLedger.pickerId,
  };

  /// Names of the selected clients (and the Cash Ledger) for exports.
  List<String> _selectedClientNames() => [
    for (final client in _clients)
      if (_selectedClientIds.contains(client.id)) _clientDisplayName(client),
    if (_cashSelected) CashLedger.name,
  ];

  bool _hasInitialized = false;
  String _selectedPeriod = 'Today';
  DateTime? _fromDate;
  DateTime? _toDate;

  List<Client> _clients = [];
  StreamSubscription? _clientsSub;

  // The invoice stream, re-created only when the clients or the date range
  // change — not on every rebuild.
  String? _invoiceStreamKey;
  Stream<List<Invoice>>? _invoiceStream;

  // Extra invoice columns chosen for the export in progress.
  List<ReportExtraColumn> _extraColumns = [];

  /// Asks which extra columns to add; false when the user cancels.
  Future<bool> _askExtraColumns() async {
    final picked = await showReportExtraColumnsDialog(context);
    if (picked == null) return false;
    _extraColumns = orderedExtraColumns(picked);
    return true;
  }

  final List<String> _periods = [
    'Today',
    'This Month',
    'Previous Month',
    'Custom',
  ];

  @override
  void initState() {
    super.initState();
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
    _selectedClientIds = [];
    _hasInitialized = false;
    _invoiceStreamKey = null;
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
          final clientIds = {
            for (final client in clients) client.id,
            CashLedger.pickerId,
          };

          if (!_hasInitialized) {
            _hasInitialized = true;
            final remembered = _memorySelectedClientsByFirm[firmId]
                ?.where(clientIds.contains)
                .toList();
            if (remembered != null && remembered.isNotEmpty) {
              _selectedClientIds = remembered;
            } else if (clients.isNotEmpty) {
              _selectedClientIds = [clients.first.id];
              _memorySelectedClientsByFirm[firmId] = _selectedClientIds;
            } else {
              _selectedClientIds = [];
            }
          } else {
            _selectedClientIds = _selectedClientIds
                .where(clientIds.contains)
                .toList();
            if (_selectedClientIds.isEmpty &&
                clients.isNotEmpty &&
                _memorySelectedClientsByFirm[firmId]?.isNotEmpty == true) {
              _selectedClientIds = [clients.first.id];
            }
            _memorySelectedClientsByFirm[firmId] = _selectedClientIds;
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

  DateTimeRange? _getDateRange() {
    final now = DateTime.now();
    switch (_selectedPeriod) {
      case 'Today':
        final today = DateTime(now.year, now.month, now.day);
        return DateTimeRange(
          start: today,
          end: today.add(const Duration(days: 1)),
        );
      case 'This Month':
        final start = DateTime(now.year, now.month, 1);
        final end = DateTime(now.year, now.month + 1, 0, 23, 59, 59);
        return DateTimeRange(start: start, end: end);
      case 'Previous Month':
        final start = DateTime(now.year, now.month - 1, 1);
        final end = DateTime(now.year, now.month, 0, 23, 59, 59);
        return DateTimeRange(start: start, end: end);
      case 'Custom':
        if (_fromDate != null && _toDate != null) {
          final from = DateTime(
            _fromDate!.year,
            _fromDate!.month,
            _fromDate!.day,
          );
          final to = DateTime(
            _toDate!.year,
            _toDate!.month,
            _toDate!.day,
            23,
            59,
            59,
          );
          return DateTimeRange(start: from, end: to);
        }
        return null;
      default:
        return null;
    }
  }

  String _payingStatus(Invoice invoice) {
    final total = invoice.grandTotal ?? 0;
    final received = invoice.receiptAmount ?? 0;
    if (received <= 0) return 'Unpaid';
    if (received >= total) return 'Paid';
    return 'Partial';
  }

  Future<void> _pickDate({required bool isFrom}) async {
    if (!isFrom && _fromDate == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select From date first')),
      );
      return;
    }

    final now = DateTime.now();
    final initial = isFrom
        ? _fromDate ?? now
        : (_toDate != null && _toDate!.isAfter(_fromDate!))
        ? _toDate!
        : _fromDate!;
    final firstDate = isFrom ? DateTime(2020) : _fromDate!;
    final lastDate = isFrom ? now : now;

    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: firstDate,
      lastDate: lastDate,
    );
    if (picked != null) {
      setState(() {
        if (isFrom) {
          _fromDate = picked;
          if (_toDate != null && _toDate!.isBefore(picked)) {
            _toDate = picked;
          }
        } else {
          _toDate = picked;
        }
      });
    }
  }

  String _formatDate(DateTime? date) {
    if (date == null) return 'Select Date';
    return '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
  }

  void _showMultiSelectClientDialog() async {
    final firmId = Globals.firmDetails?.id;
    final result = await showDialog<List<String>>(
      context: context,
      builder: (ctx) => _MultiSelectClientDialog(
        clients: _clients,
        selectedIds: _selectedClientIds,
        displayName: _clientDisplayName,
      ),
    );
    if (!mounted || Globals.firmDetails?.id != firmId) return;
    if (result != null) {
      setState(() {
        final clientIds = _selectableIds;
        _selectedClientIds = result.where(clientIds.contains).toList();
        if (firmId != null) {
          _memorySelectedClientsByFirm[firmId] = _selectedClientIds;
        }
      });
    }
  }

  String _selectedClientsLabel() {
    if (_selectedClientIds.isEmpty) return 'Select Clients';
    if (_selectedClientIds.length == _clients.length + 1) return 'All Clients';
    if (_selectedClientIds.length == 1) {
      if (_cashSelected) return CashLedger.name;
      final client = _clients
          .where((c) => c.id == _selectedClientIds.first)
          .firstOrNull;
      if (client != null) return _clientDisplayName(client);
      return '1 Client Selected';
    }
    return '${_selectedClientIds.length} Clients Selected';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    final dateRange = _getDateRange();
    final hasClients = _selectedClientIds.isNotEmpty;
    final hasValidDateRange = _selectedPeriod != 'Custom' || dateRange != null;

    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;

    final streamKey =
        '$firmId|${_selectedClientIds.join(',')}|${dateRange?.start}|${dateRange?.end}';
    if (_invoiceStreamKey != streamKey) {
      _invoiceStreamKey = streamKey;
      _invoiceStream =
          (db.select(db.invoices)
                ..where((t) {
                  final ids = _selectedClientIds
                      .where((id) => id != CashLedger.pickerId)
                      .toList();
                  final byClient = t.clientId.isIn(ids);
                  // Cash Ledger bills have no client row.
                  return _cashSelected
                      ? byClient |
                            (t.clientId.isNull() &
                                t.saleType.equals(CashLedger.saleType))
                      : byClient;
                })
                ..where((t) => t.firmId.equals(firmId ?? ''))
                ..where((t) => t.rowDeleted.equals(false))
                ..where(
                  (t) => t.invoiceDate.isBiggerOrEqualValue(
                    dateRange?.start ?? DateTime(2020),
                  ),
                )
                ..where(
                  (t) => t.invoiceDate.isSmallerOrEqualValue(
                    dateRange?.end ?? DateTime(2100),
                  ),
                )
                ..orderBy([(t) => OrderingTerm.desc(t.invoiceDate)]))
              .watch();
    }

    return StreamBuilder<List<Invoice>>(
      key: ValueKey(streamKey),
      stream: _invoiceStream,
      builder: (context, snapshot) {
        final isLoading =
            snapshot.connectionState == ConnectionState.waiting &&
            snapshot.data == null;
        final invoices = snapshot.data ?? [];

        double totalAmount = 0;
        for (final inv in invoices) {
          totalAmount += inv.grandTotal ?? 0;
        }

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
                      child: _buildMultiSelectClientField(colorScheme),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      flex: 2,
                      child: CustomDropdown<String>(
                        value: _selectedPeriod,
                        title: 'Period',
                        items: _periods.map((p) {
                          return DropdownMenuItem<String>(
                            value: p,
                            child: Text(p),
                          );
                        }).toList(),
                        onChanged: (val) {
                          if (val != null) {
                            setState(() {
                              _selectedPeriod = val;
                              _fromDate = null;
                              _toDate = val == 'Custom' ? DateTime.now() : null;
                            });
                          }
                        },
                        hintText: 'Period',
                        validate: false,
                        isRequired: false,
                      ),
                    ),
                    if (_selectedPeriod == 'Custom') ...[
                      const SizedBox(width: 16),
                      _buildCustomDatePickers(colorScheme, textTheme),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),

              if (!hasClients)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: SectionCard(
                    title: 'Sale Analysis',
                    icon: Icons.analytics_rounded,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 40),
                        child: _buildEmptyState(
                          icon: Icons.people_outline_rounded,
                          message:
                              'Select at least one client to view sale analysis',
                          colorScheme: colorScheme,
                          textTheme: textTheme,
                        ),
                      ),
                    ],
                  ),
                )
              else if (!hasValidDateRange)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: SectionCard(
                    title: 'Sale Analysis',
                    icon: Icons.analytics_rounded,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 40),
                        child: _buildEmptyState(
                          icon: Icons.date_range_rounded,
                          message: 'Please select From and To dates',
                          colorScheme: colorScheme,
                          textTheme: textTheme,
                        ),
                      ),
                    ],
                  ),
                )
              else if (isLoading)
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
                          label: 'Total Invoices',
                          count: invoices.length,
                          icon: Icons.receipt_long_rounded,
                          color: Colors.blue,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _SummaryMetricCard(
                          label: 'Total Amount',
                          amount: totalAmount,
                          icon: Icons.currency_rupee_rounded,
                          color: Colors.green,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                  child: SectionCard(
                    title: 'Sale Analysis',
                    icon: Icons.analytics_rounded,
                    headerActions: [
                      if (hasClients && hasValidDateRange)
                        ReportExcelButton(
                          beforeExport: _askExtraColumns,
                          fileName: reportExcelFileName(
                            'Sale Analysis',
                            subject: _selectedClientsLabel(),
                            period: _selectedPeriod == 'Custom'
                                ? '${_formatDate(_fromDate)} - ${_formatDate(_toDate)}'
                                : _selectedPeriod,
                          ),
                          buildBytes: () => buildSaleAnalysisXlsx(
                            entries: _reportEntries(invoices),
                            clientNames: _selectedClientNames(),
                            period: _selectedPeriod,
                            fromDate: dateRange?.start,
                            toDate: dateRange?.end,
                            firmName: Globals.firmDetails?.firmName ?? '',
                            extraColumns: _extraColumns,
                          ),
                        ),
                      if (hasClients && hasValidDateRange)
                        const SizedBox(width: 8),
                      if (hasClients && hasValidDateRange)
                        SectionCardActionButton(
                          icon: Icons.picture_as_pdf_rounded,
                          tooltip: 'Export PDF',
                          onPressed: () async {
                            if (!await _askExtraColumns()) return;
                            await _generatePdf(invoices);
                          },
                          color: Colors.red,
                        ),
                      if (hasClients && hasValidDateRange)
                        const SizedBox(width: 8),
                      if (hasClients && hasValidDateRange)
                        _emailButton(invoices, dateRange),
                    ],
                    children: [
                      invoices.isEmpty
                          ? Padding(
                              padding: const EdgeInsets.symmetric(vertical: 40),
                              child: _buildEmptyState(
                                icon: Icons.inbox_rounded,
                                message:
                                    'No invoices found for the selected period',
                                colorScheme: colorScheme,
                                textTheme: textTheme,
                              ),
                            )
                          : ListView.builder(
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              itemCount: invoices.length,
                              itemBuilder: (context, index) {
                                final inv = invoices[index];
                                return _InvoiceRow(
                                  invoice: inv,
                                  clientName: _getInvoiceClientName(inv),
                                  status: _payingStatus(inv),
                                  isLast: index == invoices.length - 1,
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
  }

  String _getInvoiceClientName(Invoice invoice) {
    if (CashLedger.isCashLedgerInvoice(invoice)) return CashLedger.name;
    final client = _clients
        .where((client) => client.id == invoice.clientId)
        .firstOrNull;
    return client == null ? 'Unknown Client' : _clientDisplayName(client);
  }

  Future<void> _generatePdf(List<Invoice> invoices) async {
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

    final entries = _reportEntries(invoices);

    if (mounted) {
      await openSaleAnalysisPdf(
        context: context,
        entries: entries,
        period: _pdfPeriodText(),
        firmDetails: firmRecord,
        extraColumns: _extraColumns,
      );
    }
  }

  /// Email button. With exactly one client selected it goes to that
  /// client (and shares the address remembered for their invoices).
  Widget _emailButton(List<Invoice> invoices, DateTimeRange? dateRange) {
    final soleClient = _selectedClientIds.length == 1
        ? _clients
              .where((c) => _selectedClientIds.contains(c.id))
              .firstOrNull
        : null;
    final periodText = _pdfPeriodText();

    return ReportEmailButton(
      beforeOpen: _askExtraColumns,
      reportTitle: 'Sale Analysis',
      periodLabel: periodText,
      rememberScope: soleClient == null
          ? EmailRecipientMemory.reportsScope
          : EmailRecipientMemory.clientScope(soleClient.id),
      defaultEmail: clientEmailOf(soleClient),
      recipientName: soleClient == null ? null : _clientDisplayName(soleClient),
      defaultPhone: clientPhoneOf(soleClient),
      pdfFileName: 'Sale Analysis ($periodText)',
      buildPdf: () async => generateSaleAnalysisPdf(
        entries: _reportEntries(invoices),
        period: periodText,
        firmDetails: await loadReportFirmRecord(),
        extraColumns: _extraColumns,
      ),
      excelFileName: reportExcelFileName(
        'Sale Analysis',
        subject: _selectedClientsLabel(),
        period: _selectedPeriod == 'Custom'
            ? '${_formatDate(_fromDate)} - ${_formatDate(_toDate)}'
            : _selectedPeriod,
      ),
      buildExcel: () => buildSaleAnalysisXlsx(
        entries: _reportEntries(invoices),
        clientNames: _selectedClientNames(),
        period: _selectedPeriod,
        fromDate: dateRange?.start,
        toDate: dateRange?.end,
        firmName: Globals.firmDetails?.firmName ?? '',
        extraColumns: _extraColumns,
      ),
    );
  }

  /// The selected period as dates, for the PDF and email.
  String _pdfPeriodText() {
    final now = DateTime.now();
    if (_selectedPeriod == 'Today') {
      return _formatDate(now);
    } else if (_selectedPeriod == 'This Month') {
      final firstDay = DateTime(now.year, now.month, 1);
      return '${_formatDate(firstDay)} - ${_formatDate(now)}';
    } else if (_selectedPeriod == 'Previous Month') {
      final firstDay = DateTime(now.year, now.month - 1, 1);
      final lastDay = DateTime(now.year, now.month, 0);
      return '${_formatDate(firstDay)} - ${_formatDate(lastDay)}';
    } else if (_selectedPeriod == 'Custom' &&
        _fromDate != null &&
        _toDate != null) {
      return '${_formatDate(_fromDate)} - ${_formatDate(_toDate)}';
    }
    return _selectedPeriod;
  }

  List<SaleAnalysisEntry> _reportEntries(List<Invoice> invoices) {
    return invoices.map((inv) {
      return SaleAnalysisEntry(
        date: inv.invoiceDate ?? DateTime.now(),
        invoiceNumber: inv.invoiceNumber ?? 'Draft',
        clientName: _getInvoiceClientName(inv),
        amount: inv.grandTotal ?? 0,
        paymentStatus: _payingStatus(inv),
        references: invoiceReferences(inv),
      );
    }).toList();
  }

  Widget _buildMultiSelectClientField(ColorScheme colorScheme) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        RichText(
          text: TextSpan(
            text: 'Clients',
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurface.withValues(alpha: 0.7),
            ),
          ),
        ),
        const SizedBox(height: 6),
        GestureDetector(
          onTap: _showMultiSelectClientDialog,
          child: Container(
            height: AppBreakpoints.isCompact(context) ? 40 : 35,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              color: colorScheme.primary.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: colorScheme.outline.withValues(alpha: 0.5),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.people_rounded,
                  size: 20,
                  color: colorScheme.onSurface.withValues(alpha: 0.6),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    _selectedClientsLabel(),
                    style: TextStyle(
                      fontSize: 14,
                      color: _selectedClientIds.isEmpty
                          ? colorScheme.onSurface.withValues(alpha: 0.5)
                          : colorScheme.onSurface,
                      fontWeight: FontWeight.w400,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Icon(
                  Icons.arrow_drop_down_rounded,
                  color: colorScheme.onSurface.withValues(alpha: 0.5),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCustomDatePickers(ColorScheme colorScheme, TextTheme textTheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Custom',
          style: TextStyle(
            fontSize: 12,
            color: colorScheme.onSurface.withValues(alpha: 0.5),
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 4),
        Container(
          height: AppBreakpoints.isCompact(context) ? 40 : 35,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          decoration: BoxDecoration(
            color: colorScheme.outline.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: colorScheme.outline.withValues(alpha: 0)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildDatePickerField(
                context: context,
                label: 'From : ',
                value: _formatDate(_fromDate),
                icon: Icons.calendar_today_rounded,
                onTap: () => _pickDate(isFrom: true),
                colorScheme: colorScheme,
              ),
              Container(
                width: 1.5,
                height: 20,
                margin: const EdgeInsets.symmetric(horizontal: 12),
                color: colorScheme.outline.withValues(alpha: 1),
              ),
              _buildDatePickerField(
                context: context,
                label: 'To : ',
                value: _formatDate(_toDate),
                icon: Icons.event_rounded,
                onTap: () => _pickDate(isFrom: false),
                colorScheme: colorScheme,
                enabled: _fromDate != null,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDatePickerField({
    required BuildContext context,
    required String label,
    required String value,
    required IconData icon,
    required VoidCallback onTap,
    required ColorScheme colorScheme,
    bool enabled = true,
  }) {
    final isPlaceholder = value == 'Select Date';
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: GestureDetector(
        onTap: onTap,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 16,
              color: enabled
                  ? colorScheme.primary
                  : colorScheme.onSurface.withValues(alpha: 0.3),
            ),
            const SizedBox(width: 10),
            Text(
              label,
              style: TextStyle(
                fontSize: 14,
                color: colorScheme.onSurface.withValues(
                  alpha: enabled ? 0.5 : 0.3,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                color: enabled
                    ? (isPlaceholder
                          ? colorScheme.onSurface.withValues(alpha: 0.5)
                          : colorScheme.onSurface)
                    : colorScheme.onSurface.withValues(alpha: 0.3),
              ),
            ),
          ],
        ),
      ),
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
}

// ---------------------------------------------------------------------------
// Multi-Select Client Dialog
// ---------------------------------------------------------------------------

class _MultiSelectClientDialog extends StatefulWidget {
  final List<Client> clients;
  final List<String> selectedIds;
  final String Function(Client) displayName;

  const _MultiSelectClientDialog({
    required this.clients,
    required this.selectedIds,
    required this.displayName,
  });

  @override
  State<_MultiSelectClientDialog> createState() =>
      _MultiSelectClientDialogState();
}

class _MultiSelectClientDialogState extends State<_MultiSelectClientDialog> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  late List<String> _tempSelected;

  @override
  void initState() {
    super.initState();
    _tempSelected = List.from(widget.selectedIds);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// Clients plus the Cash Ledger.
  int get _totalCount => widget.clients.length + 1;

  /// The Cash Ledger row (first in the list) shows unless a search excludes it.
  bool get _showCashRow =>
      _searchQuery.isEmpty ||
      CashLedger.name.toLowerCase().contains(_searchQuery.toLowerCase());

  List<Client> get _filteredClients {
    if (_searchQuery.isEmpty) return widget.clients;
    return widget.clients.where((c) {
      final name = (c.name ?? '').toLowerCase();
      final refFirm = (c.refFirmName ?? '').toLowerCase();
      return name.contains(_searchQuery.toLowerCase()) ||
          refFirm.contains(_searchQuery.toLowerCase());
    }).toList();
  }

  void _toggleAll() {
    setState(() {
      if (_tempSelected.length == _totalCount) {
        _tempSelected.clear();
      } else {
        _tempSelected = [
          CashLedger.pickerId,
          ...widget.clients.map((c) => c.id),
        ];
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final filtered = _filteredClients;

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: Container(
        width: 520,
        constraints: const BoxConstraints(maxHeight: 500),
        decoration: BoxDecoration(
          color: theme.scaffoldBackgroundColor,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colorScheme.outline.withValues(alpha: 0.5)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.2),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        clipBehavior: Clip.hardEdge,
        child: Material(
          color: Colors.transparent,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Header
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
                  border: Border(
                    bottom: BorderSide(
                      color: colorScheme.outline.withValues(alpha: 0.3),
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: colorScheme.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        Icons.people_rounded,
                        color: colorScheme.primary,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Select Clients',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${_tempSelected.length} of $_totalCount selected',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurface.withValues(alpha: 0.6),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton.icon(
                      onPressed: _toggleAll,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        minimumSize: const Size(0, 36),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        backgroundColor:
                            _tempSelected.length == _totalCount
                                ? colorScheme.primary.withValues(alpha: 0.1)
                                : colorScheme.surface,
                        foregroundColor: colorScheme.primary,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                          side: BorderSide(
                            color: colorScheme.primary.withValues(alpha: 0.25),
                          ),
                        ),
                      ),
                      icon: Icon(
                        _tempSelected.length == _totalCount
                            ? Icons.deselect_rounded
                            : Icons.select_all_rounded,
                        size: 16,
                      ),
                      label: Text(
                        _tempSelected.length == _totalCount
                            ? 'Deselect All'
                            : 'Select All',
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, size: 20),
                      tooltip: 'Close',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => Navigator.pop(context),
                      color: colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                  ],
                ),
              ),
              // Search
              Container(
                padding: const EdgeInsets.only(left: 16, top: 16, right: 16, bottom: 8,
                ),
                child: CustomTextField(
                  controller: _searchController,
                  hintText: 'Search clients...',
                  showLeadingIcon: true,
                  leadingIcon: Icons.search_rounded,
                  fillColor: colorScheme.primary.withValues(alpha: 0.05),
                  autofocus: true,
                  onChanged: (val) => setState(() => _searchQuery = val),
                ),
              ),
              // List
              Expanded(
                child: filtered.isEmpty && !_showCashRow
                    ? Center(
                        child: Text(
                          'No clients found',
                          style: TextStyle(
                            color: colorScheme.onSurface.withValues(alpha: 0.5),
                          ),
                        ),
                      )
                    : ListView.builder(
                        // Cash Ledger is the first row and scrolls with the
                        // clients.
                        itemCount: filtered.length + (_showCashRow ? 1 : 0),
                        itemBuilder: (ctx, listIndex) {
                          if (_showCashRow && listIndex == 0) {
                            final cashOn = _tempSelected.contains(
                              CashLedger.pickerId,
                            );
                            return CheckboxListTile(
                              value: cashOn,
                              onChanged: (val) => setState(() {
                                if (val == true) {
                                  _tempSelected.add(CashLedger.pickerId);
                                } else {
                                  _tempSelected.remove(CashLedger.pickerId);
                                }
                              }),
                              title: Text(
                                CashLedger.name,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: Text(
                                'Walk-in / cash sale, no client',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurface.withValues(
                                    alpha: 0.5,
                                  ),
                                ),
                              ),
                              secondary: Icon(
                                Icons.payments_rounded,
                                size: 20,
                                color: colorScheme.primary,
                              ),
                              tileColor: colorScheme.primary.withValues(
                                alpha: 0.04,
                              ),
                              controlAffinity: ListTileControlAffinity.leading,
                              activeColor: colorScheme.primary,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                            );
                          }
                          final index = _showCashRow ? listIndex - 1 : listIndex;
                          final client = filtered[index];
                          final isSelected = _tempSelected.contains(client.id);
                          final isReferred = client.clientSource == 'Referred';
                          final primaryName = widget.displayName(client);

                          return CheckboxListTile(
                            value: isSelected,
                            onChanged: (val) {
                              setState(() {
                                if (val == true) {
                                  _tempSelected.add(client.id);
                                } else {
                                  _tempSelected.remove(client.id);
                                }
                              });
                            },
                            title: Text(
                              primaryName,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: isSelected
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                              ),
                            ),
                            secondary: Icon(
                              isReferred
                                  ? Icons.handshake_outlined
                                  : Icons.person_rounded,
                              size: 20,
                              color: isSelected
                                  ? colorScheme.primary
                                  : colorScheme.onSurface.withValues(
                                      alpha: 0.5,
                                    ),
                            ),
                            controlAffinity: ListTileControlAffinity.leading,
                            activeColor: colorScheme.primary,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                            ),
                          );
                        },
                      ),
              ),
              // Footer
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHighest,
                  border: Border(
                    top: BorderSide(
                      color: colorScheme.outline.withValues(alpha: 0.5),
                    ),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: () => Navigator.pop(context, _tempSelected),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: colorScheme.primary,
                        foregroundColor: colorScheme.onPrimary,
                      ),
                      child: Text('Apply (${_tempSelected.length})'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Summary Metric Card
// ---------------------------------------------------------------------------

class _SummaryMetricCard extends StatelessWidget {
  final String label;
  final double? amount;
  final int? count;
  final IconData icon;
  final Color color;

  const _SummaryMetricCard({
    required this.label,
    this.amount,
    this.count,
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
                if (count != null)
                  Text(
                    '$count',
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: colorScheme.onSurface,
                    ),
                  )
                else
                  Text(
                    '\u20B9${NumberFormat('#,##,###.##').format(amount ?? 0)}',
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
// Invoice Row
// ---------------------------------------------------------------------------

class _InvoiceRow extends StatelessWidget {
  final Invoice invoice;
  final String clientName;
  final String status;
  final bool isLast;

  const _InvoiceRow({
    required this.invoice,
    required this.clientName,
    required this.status,
    this.isLast = false,
  });

  Color _statusColor(String status) {
    switch (status) {
      case 'Paid':
        return Colors.green;
      case 'Partial':
        return Colors.orange;
      default:
        return Colors.red;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final currency = NumberFormat('#,##,###.##');
    final dateStr = invoice.invoiceDate != null
        ? DateFormat('dd MMM yyyy').format(invoice.invoiceDate!)
        : '-';
    final amount = invoice.grandTotal ?? 0;
    final statusColor = _statusColor(status);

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
                    color: Colors.blue.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.receipt_long_rounded,
                    color: Colors.blue,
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
                      invoice.invoiceNumber ?? 'Draft',
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      clientName,
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.5),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '\u20B9${currency.format(amount)}',
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: Colors.blue,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: statusColor.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Text(
                      status,
                      style: textTheme.bodySmall?.copyWith(
                        color: statusColor,
                        fontWeight: FontWeight.w600,
                        fontSize: 11,
                      ),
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
