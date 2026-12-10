import 'package:avdok/Global/widgets/app_back_button.dart';
import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'dart:async';
import 'dart:convert';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:drift/drift.dart' hide Column;

import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/widgets/filter_chip_widget.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../database/database.dart';
import '../../../../services/globals.dart';
import '../../../../services/approval_service.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/functions/notification_recipients.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../Global/widgets/pdf_viewer.dart';
import '../../../Invoice_Layout/Function/generate_invoice_pdf.dart';
import '../Common/invoice_digital_signature.dart';
import '../Common/send_via_email_comp.dart';
import '../Common/send_via_whatsapp_comp.dart';
import 'package:uuid/uuid.dart';
import 'package:flutter/foundation.dart';
import '../Common/invoice_card.dart';
import 'bill_phone_bottomsheet.dart';
import '../Common/cash_ledger.dart';

class InvoicePhone extends StatefulWidget {
  const InvoicePhone({super.key});

  @override
  State<InvoicePhone> createState() => _InvoicePhoneState();
}

class _InvoicePhoneState extends State<InvoicePhone> {
  String _searchQuery = '';
  String _selectedPeriod = 'Recent';
  DateTime? _fromDate;
  DateTime? _toDate;
  final ScrollController _scrollController = ScrollController();

  List<Invoice> _invoices = [];
  List<Client> _clients = [];
  List<String> _pendingApprovalIds = [];
  StreamSubscription? _invoicesSub;
  StreamSubscription? _clientsSub;
  StreamSubscription? _pendingApprovalsSub;
  StreamSubscription<Permission>? _permissionSub;
  bool _canUpdate = true;
  bool _canDelete = true;
  bool _canCreate = true;

  final List<String> _periods = [
    'Recent',
    'This Month',
    'Previous Month',
    'Custom',
  ];

  @override
  void initState() {
    super.initState();
    _setupStreams();
    _setupPermissionStream();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _invoicesSub?.cancel();
    _clientsSub?.cancel();
    _pendingApprovalsSub?.cancel();
    _permissionSub?.cancel();
    super.dispose();
  }

  void _setupStreams() {
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;

    final invoiceQuery = db.select(db.invoices)
      ..where((t) => t.rowDeleted.equals(false));
    if (firmId != null) invoiceQuery.where((t) => t.firmId.equals(firmId));
    invoiceQuery.orderBy([
      (t) => OrderingTerm(expression: t.invoiceDate, mode: OrderingMode.desc),
    ]);
    _invoicesSub = invoiceQuery.watch().listen((v) {
      if (mounted) setState(() => _invoices = v);
    });

    final clientQuery = db.select(db.clients)
      ..where((t) => t.rowDeleted.equals(false));
    if (firmId != null) clientQuery.where((t) => t.firmId.equals(firmId));
    _clientsSub = clientQuery.watch().listen((v) {
      if (mounted) setState(() => _clients = v);
    });

    _pendingApprovalsSub = ApprovalService.watchPendingApprovalIds('invoice')
        .listen((ids) {
          if (mounted) setState(() => _pendingApprovalIds = ids);
        });
  }

  void _setupPermissionStream() {
    final user = Globals.userDetails;
    final isAdmin =
        user?.admin == true ||
        user?.adminAdvocate == true ||
        user?.designationId == null;
    if (isAdmin) return;
    _permissionSub = watchUserPermission('accounts_invoice').listen((perm) {
      if (mounted) {
        setState(() {
          _canUpdate = perm.hasCanUpdate;
          _canDelete = perm.hasCanDelete;
          _canCreate = perm.hasCanCreate;
        });
      }
    });
  }

  /// Name shown for [invoice]'s buyer ("Cash Ledger" for client-less cash bills).
  String _invoiceClientName(Invoice invoice) =>
      CashLedger.isCashLedgerInvoice(invoice)
          ? CashLedger.name
          : _clientName(invoice.clientId);

  /// Client for printing / e-mailing [invoice]; a stand-in for Cash Ledger bills.
  Client? _clientOf(Invoice invoice) =>
      CashLedger.isCashLedgerInvoice(invoice)
          ? CashLedger.placeholderClient()
          : _clients.where((c) => c.id == invoice.clientId).firstOrNull;

  String _clientName(String? clientId) {
    if (clientId == null) return 'Unknown';
    final client = _clients.where((c) => c.id == clientId).firstOrNull;
    if (client == null) return 'Unknown';
    final isReferred = client.clientSource == 'Referred';
    final primary = isReferred
        ? (client.refFirmName ?? client.name ?? 'Unknown')
        : (client.name ?? 'Unknown');
    final bracket = isReferred ? client.name : null;
    return bracket != null ? '$primary ($bracket)' : primary;
  }

  String _payingStatus(Invoice invoice) {
    final total = invoice.grandTotal ?? 0;
    final received = invoice.receiptAmount ?? 0;
    if (received <= 0) return 'Unpaid';
    if (received >= total) return 'Paid';
    return 'Partial';
  }

  int _serviceCount(Invoice invoice) {
    if (invoice.items == null || invoice.items!.isEmpty) return 0;
    try {
      return (jsonDecode(invoice.items!) as List).length;
    } catch (_) {
      return 0;
    }
  }

  List<Invoice> get _filtered {
    List<Invoice> list = _invoices;

    // Period filter
    final now = DateTime.now();
    if (_selectedPeriod == 'Recent') {
      list = list.take(20).toList();
    } else if (_selectedPeriod == 'This Month') {
      list = list.where((inv) {
        final d = inv.invoiceDate;
        return d != null && d.year == now.year && d.month == now.month;
      }).toList();
    } else if (_selectedPeriod == 'Previous Month') {
      final prev = DateTime(now.year, now.month - 1);
      list = list.where((inv) {
        final d = inv.invoiceDate;
        return d != null && d.year == prev.year && d.month == prev.month;
      }).toList();
    } else if (_selectedPeriod == 'Custom' &&
        _fromDate != null &&
        _toDate != null) {
      final from = DateTime(_fromDate!.year, _fromDate!.month, _fromDate!.day);
      final to = DateTime(
        _toDate!.year,
        _toDate!.month,
        _toDate!.day,
        23,
        59,
        59,
      );
      list = list.where((inv) {
        final d = inv.invoiceDate;
        return d != null && !d.isBefore(from) && !d.isAfter(to);
      }).toList();
    }

    // Search filter
    if (_searchQuery.isNotEmpty) {
      final q = _searchQuery.toLowerCase();
      list = list
          .where(
            (inv) =>
                (inv.invoiceNumber ?? '').toLowerCase().contains(q) ||
                _invoiceClientName(inv).toLowerCase().contains(q),
          )
          .toList();
    }

    return list;
  }

  Future<void> _pickDate({required bool isFrom}) async {
    if (!isFrom && _fromDate == null) return;
    final now = DateTime.now();
    final initial = isFrom ? (_fromDate ?? now) : (_toDate ?? _fromDate!);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: isFrom ? DateTime(2020) : _fromDate!,
      lastDate: DateTime(2100),
    );
    if (picked != null) {
      setState(() {
        if (isFrom) {
          _fromDate = picked;
          if (_toDate != null && _toDate!.isBefore(picked)) _toDate = picked;
        } else {
          _toDate = picked;
        }
      });
    }
  }

  String _formatDate(DateTime? date) {
    if (date == null) return 'Select';
    return DateFormat('dd/MM/yyyy').format(date);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final filtered = _filtered;

    return PhoneScaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        leading: const AppBackButton(),
        backgroundColor: colorScheme.surface,
        elevation: 0,
        title: Align(
          alignment: Alignment.centerRight,
          child: Text(
            'Invoices',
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
        child: Column(
          children: [
            // List
            Expanded(
              child: Stack(
                children: [
                  CustomScrollView(
                    controller: _scrollController,
                    slivers: [
                      _buildInvoiceListHeader(
                        colorScheme: colorScheme,
                        textTheme: textTheme,
                      ),
                      if (_invoices.isEmpty)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.receipt_long_rounded,
                                  size: 56,
                                  color: colorScheme.onSurface.withValues(
                                    alpha: 0.2,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                Text(
                                  'No invoices yet',
                                  style: textTheme.titleMedium?.copyWith(
                                    color: colorScheme.onSurface.withValues(
                                      alpha: 0.5,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      else if (filtered.isEmpty)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.search_off_rounded,
                                  size: 48,
                                  color: colorScheme.onSurface.withValues(
                                    alpha: 0.3,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  'No invoices match your filters',
                                  style: textTheme.titleMedium?.copyWith(
                                    color: colorScheme.onSurface.withValues(
                                      alpha: 0.5,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      else
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(
                            20,
                            0,
                            20,
                            130 + MediaQuery.of(context).padding.bottom,
                          ),
                          sliver: SliverList(
                            delegate: SliverChildBuilderDelegate((
                              context,
                              index,
                            ) {
                              if (index.isOdd) {
                                return const SizedBox(height: 12);
                              }
                              final invoice = filtered[index ~/ 2];
                              final date = invoice.invoiceDate != null
                                  ? DateFormat(
                                      'dd MMM yyyy',
                                    ).format(invoice.invoiceDate!)
                                  : '—';
                              return InvoiceCard(
                                invoiceId: invoice.id,
                                invoiceNumber: invoice.invoiceNumber ?? '—',
                                clientName: _invoiceClientName(invoice),
                                date: date,
                                amount:
                                    '₹${NumberFormat('#,##0.00').format(invoice.grandTotal ?? 0)}',
                                payingStatus: _payingStatus(invoice),
                                paymentMethod: invoice.saleType ?? 'Credit',
                                serviceCount: _serviceCount(invoice),
                                isPendingApproval: _pendingApprovalIds.contains(
                                  invoice.id,
                                ),
                                showEdit: _canUpdate,
                                showDelete: _canDelete,
                                onTap: () => BillPhoneBottomSheet.show(
                                  context: context,
                                  existingInvoice: invoice,
                                ),
                                onEdit: _canUpdate
                                    ? () => BillPhoneBottomSheet.show(
                                        context: context,
                                        existingInvoice: invoice,
                                        startInModifyMode: true,
                                      )
                                    : null,
                                onDelete: _canDelete
                                    ? () async {
                                        if (!Globals.checkInternetWithToast()) {
                                          return;
                                        }
                                        final confirm =
                                            await ConfirmationDialog.show(
                                              context: context,
                                              title: 'Delete Invoice',
                                              message:
                                                  'Are you sure you want to delete ${invoice.invoiceNumber}?',
                                              confirmText: 'Delete',
                                              isDestructive: true,
                                              icon:
                                                  Icons.delete_outline_rounded,
                                              onConfirm: () {},
                                            );
                                        if (confirm != true ||
                                            !context.mounted) {
                                          return;
                                        }

                                        final permission = await userPermission(
                                          'accounts_invoice',
                                        );
                                        final user = Globals.userDetails;
                                        final isAdmin =
                                            user?.admin == true ||
                                            user?.adminAdvocate == true ||
                                            user?.designationId == null;
                                        if (!context.mounted) return;

                                        final canDelete =
                                            permission.hasCanDelete;
                                        final deleteNeedsApproval =
                                            permission.hasDeleteNeedsApproval;

                                        if (isAdmin ||
                                            (canDelete &&
                                                !deleteNeedsApproval)) {
                                          await LocalToCloud.syncData(
                                            context: context,
                                            ops: [
                                              SyncOp(
                                                tableName: 'invoice',
                                                type: SyncType.delete,
                                                description:
                                                    'Deleted invoice: ${invoice.invoiceNumber}',
                                                data: {'id': invoice.id},
                                              ),
                                            ],
                                            popOnSuccess: false,
                                          );
                                          if (context.mounted) {
                                            ToastService.show(
                                              'Invoice deleted successfully',
                                            );
                                          }
                                        } else if (canDelete &&
                                            deleteNeedsApproval) {
                                          final approvalId = const Uuid().v4();
                                          final firmId =
                                              Globals.firmDetails?.id ?? '';
                                          final approvalOp = SyncOp(
                                            tableName: 'global_approval',
                                            type: SyncType.insert,
                                            description:
                                                'Sent invoice delete request for approval: ${invoice.invoiceNumber}',
                                            data: {
                                              'id': approvalId,
                                              'description':
                                                  'Invoice Delete Request: ${invoice.invoiceNumber}',
                                              'approval_type': 'Delete',
                                              'status': 'Pending',
                                              'action_by': user!.id,
                                              'firm_id': firmId,
                                              'table_name': 'invoice',
                                              'update_or_delete_row_id':
                                                  invoice.id,
                                              'old_data': jsonEncode({
                                                'id': invoice.id,
                                                'invoice_number':
                                                    invoice.invoiceNumber,
                                                'invoice_date': invoice
                                                    .invoiceDate
                                                    ?.toIso8601String(),
                                                'client_id': invoice.clientId,
                                                'items': invoice.items,
                                                'grand_total':
                                                    invoice.grandTotal,
                                                'tds_percentage':
                                                    invoice.tdsPercentage,
                                                'receipt_amount':
                                                    invoice.receiptAmount,
                                                'firm_id': invoice.firmId,
                                              }),
                                            },
                                          );
                                          final recipientIds =
                                              await getApprovalRecipients(
                                                'accounts_invoice',
                                              );
                                          if (!context.mounted) return;
                                          final ops = [approvalOp];
                                          if (recipientIds.isNotEmpty) {
                                            ops.add(
                                              SyncOp(
                                                tableName: 'notifications',
                                                type: SyncType.insert,
                                                description:
                                                    'Approval notification for invoice delete',
                                                data: {
                                                  'id': const Uuid().v4(),
                                                  'title':
                                                      'Invoice Delete Request',
                                                  'text':
                                                      'A request to delete "${invoice.invoiceNumber}" has been submitted by ${user.name ?? 'Employee'}.',
                                                  'route_page': 'notifications',
                                                  'send_to': jsonEncode(
                                                    recipientIds,
                                                  ),
                                                },
                                              ),
                                            );
                                          }
                                          await LocalToCloud.syncData(
                                            context: context,
                                            ops: ops,
                                            popOnSuccess: false,
                                          );
                                          if (context.mounted) {
                                            ToastService.show(
                                              'Delete request sent for approval',
                                            );
                                          }
                                        }
                                      }
                                    : null,
                                onPrint: () async {
                                  final client = _clientOf(invoice);
                                  if (client == null) {
                                    ToastService.show(
                                      'Client details not found.',
                                      type: ToastType.error,
                                    );
                                    return;
                                  }
                                  showDialog(
                                    context: context,
                                    barrierDismissible: false,
                                    builder: (_) => const Center(
                                      child: CircularProgressIndicator(),
                                    ),
                                  );
                                  try {
                                    final bytes = await generateInvoicePdf(
                                      invoice: invoice,
                                      client: client,
                                    );
                                    if (!context.mounted) return;
                                    Navigator.of(context).pop();
                                    final fileName =
                                        '${client.name ?? 'Unknown'} (${invoice.invoiceNumber ?? 'Draft'}).pdf'
                                            .replaceAll(
                                              RegExp(r'[\\/:*?"<>|]'),
                                              '_',
                                            );
                                    showDialog(
                                      context: context,
                                      builder: (_) => PdfViewerWidget(
                                        pdfBytes: bytes,
                                        title:
                                            'Invoice Preview - ${invoice.invoiceNumber ?? 'Draft'}',
                                        isInvoice: true,
                                        downloadFileName: fileName,
                                        onDigitalSign: invoiceDigitalSignAction(
                                          invoice: invoice,
                                          client: client,
                                        ),
                                      ),
                                    );
                                  } catch (e) {
                                    if (context.mounted) {
                                      Navigator.of(context).pop();
                                    }
                                    ToastService.show(
                                      'Error generating PDF: $e',
                                      type: ToastType.error,
                                    );
                                  }
                                },
                                onWhatsApp: () async {
                                  final client = _clientOf(invoice);
                                  Uint8List? pdfBytes;
                                  if (client != null) {
                                    try {
                                      pdfBytes = await generateInvoicePdf(
                                        invoice: invoice,
                                        client: client,
                                      );
                                    } catch (_) {}
                                  }
                                  if (!context.mounted) return;
                                  await SendViaWhatsAppComp.show(
                                    context: context,
                                    client: client,
                                    invoiceNumber: invoice.invoiceNumber,
                                    amount: NumberFormat(
                                      '#,##0.00',
                                    ).format(invoice.grandTotal ?? 0),
                                    pdfBytes: pdfBytes,
                                  );
                                },
                                onEmail: () async {
                                  final client = _clientOf(invoice);
                                  Uint8List? pdfBytes;
                                  if (client != null) {
                                    try {
                                      pdfBytes = await generateInvoicePdf(
                                        invoice: invoice,
                                        client: client,
                                      );
                                    } catch (_) {}
                                  }
                                  if (!context.mounted) return;
                                  await SendViaEmailComp.show(
                                    context: context,
                                    client: client,
                                    invoiceNumber: invoice.invoiceNumber,
                                    amount: NumberFormat(
                                      '#,##0.00',
                                    ).format(invoice.grandTotal ?? 0),
                                    pdfBytes: pdfBytes,
                                    signPdf: client == null
                                        ? null
                                        : invoiceDigitalSignAction(
                                            invoice: invoice,
                                            client: client,
                                          ),
                                  );
                                },
                              );
                            }, childCount: filtered.length * 2 - 1),
                          ),
                        ),
                    ],
                  ),
                  if (_selectedPeriod == 'Recent')
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: Container(
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: colorScheme.surface,
                          border: Border(
                            top: BorderSide(
                              color: colorScheme.outline.withValues(alpha: 0.4),
                            ),
                          ),
                        ),
                        padding: EdgeInsets.only(
                          top: 10,
                          bottom: 10 + MediaQuery.of(context).padding.bottom,
                        ),
                        child: Text(
                          'Showing recent 20 bills.',
                          textAlign: TextAlign.center,
                          style: textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurface.withValues(
                              alpha: 0.45,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: MediaQuery.of(context).viewInsets.bottom > 0
          ? null
          : _canCreate
          ? Padding(
              padding: EdgeInsets.only(
                bottom: 12 + MediaQuery.of(context).padding.bottom,
              ),
              child: FloatingActionButton.extended(
                onPressed: () {
                  if (!Globals.checkInternetWithToast()) return;
                  FocusManager.instance.primaryFocus?.unfocus();
                  BillPhoneBottomSheet.show(context: context);
                },
                backgroundColor: colorScheme.primary,
                foregroundColor: colorScheme.onPrimary,
                icon: const Icon(Icons.add),
                label: const Text('New Invoice'),
              ),
            )
          : null,
    );
  }

  Widget _buildInvoiceListHeader({
    required ColorScheme colorScheme,
    required TextTheme textTheme,
  }) {
    return SliverToBoxAdapter(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
            child: CustomTextField(
              hintText: 'Search invoices...',
              showLeadingIcon: true,
              leadingIcon: CupertinoIcons.search,
              fillColor: colorScheme.primary.withValues(alpha: 0.05),
              onChanged: (value) =>
                  setState(() => _searchQuery = value.toLowerCase()),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: _periods
                  .map(
                    (period) => Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: FilterChipWidget(
                        label: period,
                        isSelected: _selectedPeriod == period,
                        onTap: () => setState(() {
                          _selectedPeriod = period;
                          if (period != 'Custom') {
                            _fromDate = null;
                            _toDate = null;
                          }
                        }),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ),
          if (_selectedPeriod == 'Custom') ...[
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: colorScheme.outline.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: _dateField(
                        label: 'From',
                        value: _formatDate(_fromDate),
                        onTap: () => _pickDate(isFrom: true),
                        colorScheme: colorScheme,
                        textTheme: textTheme,
                      ),
                    ),
                    Container(
                      width: 1,
                      height: 20,
                      margin: const EdgeInsets.symmetric(horizontal: 12),
                      color: colorScheme.outline.withValues(alpha: 0.5),
                    ),
                    Expanded(
                      child: _dateField(
                        label: 'To',
                        value: _formatDate(_toDate),
                        onTap: () => _pickDate(isFrom: false),
                        colorScheme: colorScheme,
                        textTheme: textTheme,
                        enabled: _fromDate != null,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  Widget _dateField({
    required String label,
    required String value,
    required VoidCallback onTap,
    required ColorScheme colorScheme,
    required TextTheme textTheme,
    bool enabled = true,
  }) {
    return GestureDetector(
      onTap: enabled ? onTap : null,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.calendar_today_rounded,
            size: 14,
            color: enabled
                ? colorScheme.primary
                : colorScheme.onSurface.withValues(alpha: 0.3),
          ),
          const SizedBox(width: 6),
          Text(
            '$label: ',
            style: textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurface.withValues(
                alpha: enabled ? 0.5 : 0.3,
              ),
            ),
          ),
          Text(
            value,
            style: textTheme.bodySmall?.copyWith(
              color: enabled
                  ? colorScheme.onSurface
                  : colorScheme.onSurface.withValues(alpha: 0.3),
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
