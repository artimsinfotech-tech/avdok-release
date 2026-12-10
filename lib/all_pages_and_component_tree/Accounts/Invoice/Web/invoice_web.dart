import 'dart:async';
import 'dart:convert';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:uuid/uuid.dart';

import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/functions/home_tab_request.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../database/sync_to_drift_and_subscribe.dart';
import '../../../../services/globals.dart';
import '../../../../Global/functions/notification_recipients.dart';
import '../../../../services/approval_service.dart';
import '../../../../Global/widgets/pdf_viewer.dart';
import '../../../Invoice_Layout/Function/generate_invoice_pdf.dart';
import '../Common/invoice_card.dart';
import '../Common/invoice_case_tag_field.dart';
import '../Common/invoice_digital_signature.dart';
import '../Common/send_via_email_comp.dart';
import '../Common/send_via_whatsapp_comp.dart';
import '../Common/cash_ledger.dart';
import 'bill_web.dart';

class InvoiceWeb extends StatefulWidget {
  const InvoiceWeb({super.key});

  @override
  State<InvoiceWeb> createState() => _InvoiceWebState();
}

class _InvoiceWebState extends State<InvoiceWeb> {
  String _selectedPeriod = 'Recent';
  String _searchQuery = '';
  late FocusNode _searchFocusNode;
  DateTime? _fromDate;
  DateTime? _toDate;
  bool _showBilling = false;
  Invoice? _selectedInvoice;
  bool _startInModifyMode = false;
  bool _isBillingEditable = false;

  List<Invoice> _invoices = [];
  List<Client> _clients = [];

  /// Cases the listed invoices are tagged to (for the card's case block).
  Map<String, Case> _taggedCases = {};
  StreamSubscription? _casesSub;
  Set<String> _casesWatched = {};

  /// "By Case" period: the case whose invoices are listed (null = every
  /// invoice that is tagged to some case).
  String? _filterCaseId;
  List<String> _pendingApprovalIds = [];
  StreamSubscription? _invoicesSub;
  StreamSubscription? _clientsSub;
  StreamSubscription? _permissionSub;
  StreamSubscription? _pendingApprovalsSub;
  bool _canCreate = true;
  bool _canUpdate = true;
  bool _canDelete = true;

  /// Bills read from the local database per step. The list asks Drift for a
  /// window of this many (and 30 more each time the user nears the end), so
  /// a big firm never loads its whole invoice history into memory at once.
  static const _pageSize = 30;
  int _limit = _pageSize;
  bool _hasMore = false;
  bool _invoicesLoaded = false;
  bool _loadingMore = false;
  final ScrollController _scrollController = ScrollController();
  Timer? _searchDebounce;

  /// "Recent" shows only the newest bills (no lazy loading).
  static const _recentCount = 20;
  bool get _isRecent => _selectedPeriod == 'Recent';
  bool get _isByCase => _selectedPeriod == 'By Case';

  final List<String> _periods = [
    'Recent',
    'This Month',
    'Previous Month',
    'Custom',
    'By Case',
  ];

  @override
  void initState() {
    super.initState();
    _searchFocusNode = FocusNode();
    selectedTabId.addListener(_onTabChange);
    if (selectedTabId.value == 'accounts_invoice') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _focusSearchField();
      });
    }
    _scrollController.addListener(_maybeLoadMore);
    _setupClientsStream();
    _subscribeInvoices();
    _setupPermissionStream();
    _setupPendingApprovalsStream();
    SectionFocusRequest.pending.addListener(_onFocusRequest);
    // Global search may have asked for an invoice before this page was built.
    _onFocusRequest();
  }

  void _onFocusRequest() {
    if (!mounted) return;
    final request = SectionFocusRequest.take('accounts_invoice');
    if (request != null) _openInvoiceById(request.targetId);
  }

  /// Opens [invoiceId] (picked in global search) in the billing view.
  Future<void> _openInvoiceById(String invoiceId) async {
    if (_showBilling && _isBillingEditable) {
      ToastService.show(
        'Save or exit the invoice you are editing first.',
        type: ToastType.error,
      );
      return;
    }
    var invoice = _invoices.where((i) => i.id == invoiceId).firstOrNull;
    if (invoice == null) {
      final db = AppDatabase.instance;
      invoice =
          await (db.select(db.invoices)..where(
                (t) => t.id.equals(invoiceId) & t.rowDeleted.equals(false),
              ))
              .getSingleOrNull();
    }
    if (!mounted || invoice == null) return;
    setState(() {
      _selectedInvoice = invoice;
      _startInModifyMode = false;
      _showBilling = true;
      _isBillingEditable = false;
    });
  }

  @override
  void dispose() {
    _searchFocusNode.dispose();
    _searchDebounce?.cancel();
    _scrollController.dispose();
    _invoicesSub?.cancel();
    _clientsSub?.cancel();
    _casesSub?.cancel();
    _permissionSub?.cancel();
    _pendingApprovalsSub?.cancel();
    selectedTabId.removeListener(_onTabChange);
    SectionFocusRequest.pending.removeListener(_onFocusRequest);
    super.dispose();
  }

  void _setupClientsStream() {
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;
    final query = db.select(db.clients)
      ..where((t) => t.rowDeleted.equals(false));
    if (firmId != null) {
      query.where((t) => t.firmId.equals(firmId));
    }
    _clientsSub = query.watch().listen((clients) {
      if (!mounted) return;
      setState(() => _clients = clients);
      // A search on the client name is resolved to client ids in the query.
      if (_searchQuery.isNotEmpty) _subscribeInvoices();
    });
  }

  /// Calendar bounds ([from] inclusive, [to] exclusive) of the chosen period.
  ({DateTime? from, DateTime? to}) _periodRange() {
    final now = DateTime.now();
    switch (_selectedPeriod) {
      case 'This Month':
        return (
          from: DateTime(now.year, now.month),
          to: DateTime(now.year, now.month + 1),
        );
      case 'Previous Month':
        return (
          from: DateTime(now.year, now.month - 1),
          to: DateTime(now.year, now.month),
        );
      case 'Custom':
        if (_fromDate != null && _toDate != null) {
          return (
            from: DateTime(_fromDate!.year, _fromDate!.month, _fromDate!.day),
            to: DateTime(_toDate!.year, _toDate!.month, _toDate!.day + 1),
          );
        }
    }
    return (from: null, to: null);
  }

  /// SQL form of the search box: invoice number, buyer name or paid status
  /// contains the text (the same rules the list used to apply in memory).
  Expression<bool> _searchCondition($InvoicesTable t, String q) {
    final conds = <Expression<bool>>[t.invoiceNumber.contains(q)];

    final clientIds = [
      for (final c in _clients)
        if (_clientName(c.id).toLowerCase().contains(q)) c.id,
    ];
    if (clientIds.isNotEmpty) conds.add(t.clientId.isIn(clientIds));
    if (CashLedger.name.toLowerCase().contains(q)) {
      conds.add(t.clientId.isNull() & t.saleType.equals(CashLedger.saleType));
    }
    if ('unknown'.contains(q)) {
      conds.add(
        t.clientId.isNull() &
            (t.saleType.isNull() |
                t.saleType.equals(CashLedger.saleType).not()),
      );
    }

    final received = coalesce<double>([t.receiptAmount, const Constant(0.0)]);
    final total = coalesce<double>([t.grandTotal, const Constant(0.0)]);
    if ('unpaid'.contains(q)) conds.add(received.isSmallerOrEqualValue(0));
    if ('paid'.contains(q)) {
      conds.add(
        received.isBiggerThanValue(0) & received.isBiggerOrEqual(total),
      );
    }
    if ('partial'.contains(q)) {
      conds.add(received.isBiggerThanValue(0) & received.isSmallerThan(total));
    }
    return conds.reduce((a, b) => a | b);
  }

  /// (Re)starts the invoice list: the newest [_limit] bills of the chosen
  /// period / search, kept live from the local database.
  void _subscribeInvoices() {
    _invoicesSub?.cancel();
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;
    final query = db.select(db.invoices)
      ..where((t) => t.rowDeleted.equals(false));
    if (firmId != null) {
      query.where((t) => t.firmId.equals(firmId));
    }
    final range = _periodRange();
    if (range.from != null) {
      query.where((t) => t.invoiceDate.isBiggerOrEqualValue(range.from!));
    }
    if (range.to != null) {
      query.where((t) => t.invoiceDate.isSmallerThanValue(range.to!));
    }
    if (_isByCase) {
      final caseId = _filterCaseId;
      query.where(
        (t) => caseId != null ? t.caseId.equals(caseId) : t.caseId.isNotNull(),
      );
    }
    final q = _searchQuery.toLowerCase();
    if (q.isNotEmpty) {
      query.where((t) => _searchCondition(t, q));
    }
    query
      ..orderBy([
        (t) => OrderingTerm(expression: t.invoiceDate, mode: OrderingMode.desc),
        (t) => OrderingTerm(expression: t.createdAt, mode: OrderingMode.desc),
      ])
      // One extra row tells whether another page exists.
      ..limit((_isRecent ? _recentCount : _limit) + 1);
    _invoicesSub = query.watch().listen((invoices) {
      if (!mounted) return;
      final cap = _isRecent ? _recentCount : _limit;
      final more = !_isRecent && invoices.length > cap;
      setState(() {
        _invoices = invoices.length > cap ? invoices.sublist(0, cap) : invoices;
        _hasMore = more;
        _invoicesLoaded = true;
        _loadingMore = false;
      });
      _watchTaggedCases();
      // A short first page may not fill the screen: keep going until it does.
      WidgetsBinding.instance.addPostFrameCallback((_) => _maybeLoadMore());
    });
  }

  /// Keeps [_taggedCases] in step with the cases the listed invoices are
  /// tagged to. Under partial sync a case may not be on this device yet, so
  /// the missing ones are fetched; the watch then fills them in.
  void _watchTaggedCases() {
    final ids = {
      for (final i in _invoices)
        if (i.caseId != null && i.caseId!.isNotEmpty) i.caseId!,
    };
    if (setEquals(ids, _casesWatched)) return;
    _casesWatched = ids;
    _casesSub?.cancel();
    if (ids.isEmpty) {
      if (_taggedCases.isNotEmpty) setState(() => _taggedCases = {});
      return;
    }
    final db = AppDatabase.instance;
    _casesSub = (db.select(db.cases)..where((t) => t.id.isIn(ids)))
        .watch()
        .listen((cases) {
          if (!mounted) return;
          setState(() => _taggedCases = {for (final c in cases) c.id: c});
        });
    unawaited(SyncOnDemand.ensureRows('cases', ids));
  }

  /// The card's case block for [invoice] (null when it is not tagged, or its
  /// case is not on the device yet).
  InvoiceCardCase? _caseTagOf(Invoice invoice) {
    final id = invoice.caseId;
    if (id == null) return null;
    final c = _taggedCases[id];
    if (c == null) return null;
    String? applicant = c.applicantName;
    String? respondent = c.respondentName;
    if (c.courtProceeding == 'Applicant') {
      applicant = _clientNameOnly(c.applicantClientId) ?? applicant;
    } else if (c.courtProceeding == 'Respondent') {
      respondent = _clientNameOnly(c.respondentClientId) ?? respondent;
    }
    final caseNo = (c.caseNumber ?? '').trim();
    final diaryNo = (c.diaryNo ?? '').trim();
    return InvoiceCardCase(
      reference: caseNo.isNotEmpty
          ? 'Case No: $caseNo'
          : diaryNo.isNotEmpty
          ? 'Diary No: $diaryNo'
          : 'No case number',
      applicant: (applicant ?? '').trim().isEmpty ? 'N/A' : applicant!.trim(),
      respondent: (respondent ?? '').trim().isEmpty
          ? 'N/A'
          : respondent!.trim(),
      ourSide: c.courtProceeding,
    );
  }

  String? _clientNameOnly(String? id) {
    if (id == null) return null;
    final name = _clients.where((c) => c.id == id).firstOrNull?.name;
    return (name ?? '').trim().isEmpty ? null : name;
  }

  /// Search / period changed: back to the first page, scrolled to the top.
  void _applyFilters() {
    _limit = _pageSize;
    _loadingMore = false;
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    _subscribeInvoices();
  }

  /// Reads the next [_pageSize] bills once the user is near the list's end.
  void _maybeLoadMore() {
    if (!mounted || !_hasMore || _loadingMore) return;
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.maxScrollExtent - pos.pixels > 600) return;
    _loadingMore = true;
    _limit += _pageSize;
    _subscribeInvoices();
  }

  void _setupPendingApprovalsStream() {
    _pendingApprovalsSub = ApprovalService.watchPendingApprovalIds('invoice')
        .listen((ids) {
          if (mounted) {
            setState(() {
              _pendingApprovalIds = ids;
            });
          }
        });
  }

  void _setupPermissionStream() {
    final user = Globals.userDetails;
    final isAdmin =
        user?.admin == true ||
        user?.adminAdvocate == true ||
        user?.designationId == null;

    if (isAdmin) {
      setState(() {
        _canCreate = true;
        _canUpdate = true;
        _canDelete = true;
      });
      return;
    }

    _permissionSub = watchUserPermission('accounts_invoice').listen((perm) {
      if (mounted) {
        setState(() {
          _canCreate = perm.hasCanCreate;
          _canUpdate = perm.hasCanUpdate;
          _canDelete = perm.hasCanDelete;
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
  Client? _clientOf(Invoice invoice) => CashLedger.isCashLedgerInvoice(invoice)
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
      final list = jsonDecode(invoice.items!) as List;
      return list.length;
    } catch (_) {
      return 0;
    }
  }

  String? _pendingTabId;

  void _focusSearchField() {
    Future.delayed(const Duration(milliseconds: 100), () {
      if (mounted &&
          selectedTabId.value == 'accounts_invoice' &&
          !_showBilling) {
        FocusScope.of(context).requestFocus(_searchFocusNode);
      }
    });
  }

  void _onTabChange() {
    if (selectedTabId.value == 'accounts_invoice' && !_showBilling) {
      _focusSearchField();
      return;
    }
    if (!_showBilling) return;
    if (selectedTabId.value == 'accounts_invoice') return;

    // Intercept: store the pending tab and revert
    _pendingTabId = selectedTabId.value;
    selectedTabId.value = 'accounts_invoice';

    if (_isBillingEditable) {
      _showExitConfirmation();
    } else {
      _exitBillingWithoutConfirmation();
    }
  }

  void _exitBillingWithoutConfirmation() {
    setState(() {
      _showBilling = false;
      _selectedInvoice = null;
      _startInModifyMode = false;
    });
    // Re-focus the search field after returning from billing
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusSearchField();
    });
    // Navigate to the pending tab
    if (_pendingTabId != null) {
      selectedTabId.value = _pendingTabId!;
      _pendingTabId = null;
    }
  }

  Future<void> _showExitConfirmation() async {
    final confirmed = await ConfirmationDialog.show(
      context: context,
      title: 'Exit Billing',
      message: 'Are you sure you want to exit? Unsaved data will be lost.',
      confirmText: 'Exit',
      isDestructive: true,
      icon: Icons.exit_to_app_rounded,
      onConfirm: () {},
    );

    if (confirmed == true && mounted) {
      setState(() {
        _showBilling = false;
        _selectedInvoice = null;
        _startInModifyMode = false;
      });
      // Re-focus the search field after returning from billing
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _focusSearchField();
      });
      // Navigate to the pending tab
      if (_pendingTabId != null) {
        selectedTabId.value = _pendingTabId!;
        _pendingTabId = null;
      }
    } else {
      _pendingTabId = null;
    }
  }

  Future<void> _pickDate({required bool isFrom}) async {
    if (!isFrom && _fromDate == null) {
      ToastService.show('Please select From date first');
      return;
    }

    final now = DateTime.now();
    final initial = isFrom
        ? _fromDate ?? now
        : (_toDate != null && _toDate!.isAfter(_fromDate!))
        ? _toDate!
        : _fromDate!;
    final firstDate = isFrom ? DateTime(2020) : _fromDate!;
    final lastDate = DateTime(2100);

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
      _applyFilters();
    }
  }

  String _formatDate(DateTime? date) {
    if (date == null) return 'Select Date';
    return '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    if (_showBilling) {
      return BillWeb(
        // A different invoice opened from global search starts fresh.
        key: ValueKey(_selectedInvoice?.id),
        onExit: () {
          if (_isBillingEditable) {
            _showExitConfirmation();
          } else {
            _exitBillingWithoutConfirmation();
          }
        },
        onEditableChanged: (editable) {
          setState(() {
            _isBillingEditable = editable;
          });
        },
        existingInvoice: _selectedInvoice,
        startInModifyMode: _startInModifyMode,
      );
    }

    // The header (title, search, period) stays put; only the bill cards
    // scroll.
    final page = Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Row
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.receipt_long_rounded,
                    size: 28,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'Invoices',
                    style: textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: colorScheme.onSurface,
                      letterSpacing: -0.5,
                    ),
                  ),
                ],
              ),
              if (_canCreate)
                ElevatedButton.icon(
                  onPressed: () {
                    setState(() {
                      _selectedInvoice = null;
                      _startInModifyMode = false;
                      _showBilling = true;
                      _isBillingEditable = true;
                    });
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
                    'New Invoice',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 20),

          // Search & Period Filter Row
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
                  child: CustomTextField(
                    hintText: 'Search invoices...',
                    showLeadingIcon: true,
                    leadingIcon: CupertinoIcons.search,
                    autofocus: true,
                    focusNode: _searchFocusNode,
                    fillColor: colorScheme.primary.withValues(alpha: 0.05),
                    onChanged: (value) {
                      setState(() => _searchQuery = value);
                      _searchDebounce?.cancel();
                      _searchDebounce = Timer(
                        const Duration(milliseconds: 250),
                        () {
                          if (mounted) _applyFilters();
                        },
                      );
                    },
                  ),
                ),
                const SizedBox(width: 16),
                SizedBox(
                  width: 250,
                  child: CustomDropdown<String>(
                    value: _selectedPeriod,
                    items: _periods.map((period) {
                      return DropdownMenuItem<String>(
                        value: period,
                        child: Text(period),
                      );
                    }).toList(),
                    onChanged: (value) {
                      setState(() {
                        _selectedPeriod = value ?? 'Recent';
                        _fromDate = null;
                        _toDate = null;
                        _filterCaseId = null;
                      });
                      _applyFilters();
                    },
                    hintText: 'Filter by Period',
                    fillColor: colorScheme.primary.withValues(alpha: 0.05),
                    menuWidth: 250,
                  ),
                ),
                if (_isByCase) ...[
                  const SizedBox(width: 16),
                  SizedBox(
                    width: 320,
                    child: InvoiceCaseTagField(
                      caseId: _filterCaseId,
                      title: null,
                      clearTooltip: 'Clear case filter',
                      fillColor: colorScheme.primary.withValues(alpha: 0.05),
                      onChanged: (id) {
                        setState(() => _filterCaseId = id);
                        _applyFilters();
                      },
                    ),
                  ),
                ],
                if (_selectedPeriod == 'Custom') ...[
                  const SizedBox(width: 16),
                  Container(
                    height: !AppBreakpoints.isCompact(context) ? 35 : 40,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: colorScheme.outline.withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: colorScheme.outline.withValues(alpha: 0),
                      ),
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
                          textTheme: textTheme,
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
                          textTheme: textTheme,
                          enabled: _fromDate != null,
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 24),

          Expanded(child: _buildInvoiceGrid(context)),
        ],
      ),
    );

    if (!_isRecent) return page;
    return Column(
      children: [
        Expanded(child: page),
        Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: colorScheme.surface,
            border: Border(
              top: BorderSide(
                color: colorScheme.outline.withValues(alpha: 0.2),
              ),
            ),
          ),
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text(
            'Showing recent $_recentCount bills. To view all, change the filter.',
            textAlign: TextAlign.center,
            style: textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurface.withValues(alpha: 0.45),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildInvoiceGrid(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    // Period and search are applied by the database query.
    final filteredList = _invoices;

    if (!_invoicesLoaded) {
      return const Center(child: CircularProgressIndicator());
    }

    if (filteredList.isEmpty) {
      return Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.only(top: 64),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.search_off_rounded,
                size: 48,
                color: colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
              ),
              const SizedBox(height: 16),
              Text(
                'No invoices found',
                style: textTheme.titleMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        int crossAxisCount = (constraints.maxWidth / 340).floor();
        if (crossAxisCount < 1) crossAxisCount = 1;

        Widget buildRow(int i) {
          final int end = (i + crossAxisCount < filteredList.length)
              ? i + crossAxisCount
              : filteredList.length;
          final rowItems = filteredList.sublist(i, end);

          final double cardWidth =
              (constraints.maxWidth - 24 * (crossAxisCount - 1)) /
              crossAxisCount;

          return Padding(
            padding: const EdgeInsets.only(bottom: 24),
            // Every card in a row takes the height of the tallest one.
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (int j = 0; j < rowItems.length; j++) ...[
                    Expanded(
                      child: InvoiceCard(
                        fillHeight: true,
                        isWideCardOverride: cardWidth >= AppBreakpoints.compact,
                        date: rowItems[j].invoiceDate != null
                            ? DateFormat(
                                'dd MMM yyyy',
                              ).format(rowItems[j].invoiceDate!)
                            : '-',
                        invoiceNumber: rowItems[j].invoiceNumber ?? '-',
                        clientName: _invoiceClientName(rowItems[j]),
                        payingStatus: _payingStatus(rowItems[j]),
                        paymentMethod: rowItems[j].saleType ?? 'Cash',
                        amount:
                            '₹${NumberFormat('#,##0.00').format(rowItems[j].grandTotal ?? 0)}',
                        serviceCount: _serviceCount(rowItems[j]),
                        invoiceId: rowItems[j].id,
                        caseTag: _caseTagOf(rowItems[j]),
                        isPendingApproval: _pendingApprovalIds.contains(
                          rowItems[j].id,
                        ),
                        showEdit: _canUpdate,
                        showDelete: _canDelete,
                        onTap: () {
                          setState(() {
                            _selectedInvoice = rowItems[j];
                            _startInModifyMode = false;
                            _showBilling = true;
                            _isBillingEditable = false;
                          });
                        },
                        onPrint: () async {
                          final client = _clientOf(rowItems[j]);
                          if (client == null) {
                            ToastService.show(
                              'Client details not found for this invoice.',
                              type: ToastType.error,
                            );
                            return;
                          }

                          // Show loading indicator dialog
                          showDialog(
                            context: context,
                            barrierDismissible: false,
                            builder: (context) => const Center(
                              child: CircularProgressIndicator(),
                            ),
                          );

                          try {
                            final bytes = await generateInvoicePdf(
                              invoice: rowItems[j],
                              client: client,
                            );

                            if (context.mounted) {
                              // Pop the loading dialog
                              Navigator.of(context).pop();

                              // Format filename: Client Name (Invoice Number).pdf
                              final clientName = client.name ?? 'Unknown';
                              final invoiceNumber =
                                  rowItems[j].invoiceNumber ?? 'Draft';
                              final rawFileName =
                                  '$clientName ($invoiceNumber).pdf';
                              final sanitizedFileName = rawFileName.replaceAll(
                                RegExp(r'[\\/:*?"<>|]'),
                                '_',
                              );

                              // Show the PDF viewer dialog
                              showDialog(
                                context: context,
                                builder: (context) => PdfViewerWidget(
                                  pdfBytes: bytes,
                                  title: 'Invoice Preview - $invoiceNumber',
                                  isInvoice: true,
                                  downloadFileName: sanitizedFileName,
                                  onDigitalSign: invoiceDigitalSignAction(
                                    invoice: rowItems[j],
                                    client: client,
                                  ),
                                ),
                              );
                            }
                          } catch (e) {
                            if (context.mounted) {
                              Navigator.of(context).pop();
                            }
                            ToastService.show(
                              'Error generating invoice PDF: $e',
                              type: ToastType.error,
                            );
                          }
                        },
                        onWhatsApp: () async {
                          final client = _clientOf(rowItems[j]);
                          Uint8List? pdfBytes;
                          if (client != null) {
                            try {
                              pdfBytes = await generateInvoicePdf(
                                invoice: rowItems[j],
                                client: client,
                              );
                            } catch (_) {}
                          }
                          if (!context.mounted) return;
                          await SendViaWhatsAppComp.show(
                            context: context,
                            client: client,
                            invoiceNumber: rowItems[j].invoiceNumber,
                            amount: NumberFormat(
                              '#,##0.00',
                            ).format(rowItems[j].grandTotal ?? 0),
                            pdfBytes: pdfBytes,
                          );
                        },
                        onEmail: () async {
                          final client = _clientOf(rowItems[j]);
                          Uint8List? pdfBytes;
                          if (client != null) {
                            try {
                              pdfBytes = await generateInvoicePdf(
                                invoice: rowItems[j],
                                client: client,
                              );
                            } catch (_) {}
                          }
                          if (!context.mounted) return;
                          await SendViaEmailComp.show(
                            context: context,
                            client: client,
                            invoiceNumber: rowItems[j].invoiceNumber,
                            amount: NumberFormat(
                              '#,##0.00',
                            ).format(rowItems[j].grandTotal ?? 0),
                            pdfBytes: pdfBytes,
                            signPdf: client == null
                                ? null
                                : invoiceDigitalSignAction(
                                    invoice: rowItems[j],
                                    client: client,
                                  ),
                          );
                        },
                        onEdit: () {
                          setState(() {
                            _selectedInvoice = rowItems[j];
                            _startInModifyMode = true;
                            _showBilling = true;
                            _isBillingEditable = true;
                          });
                        },
                        onDelete: () async {
                          if (!Globals.checkInternetWithToast()) {
                            return;
                          }
                          final confirm = await ConfirmationDialog.show(
                            context: context,
                            title: 'Delete Invoice',
                            message:
                                'Are you sure you want to delete ${rowItems[j].invoiceNumber}?',
                            confirmText: 'Delete',
                            isDestructive: true,
                            icon: Icons.delete_outline_rounded,
                            onConfirm: () {},
                          );
                          if (confirm == true) {
                            if (!context.mounted) return;

                            final invoice = rowItems[j];

                            final permission = await userPermission(
                              'accounts_invoice',
                            );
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
                            } else if (canDelete && deleteNeedsApproval) {
                              final approvalId = const Uuid().v4();
                              final firmId = Globals.firmDetails?.id ?? '';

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
                                  'update_or_delete_row_id': invoice.id,
                                  'old_data': jsonEncode({
                                    'id': invoice.id,
                                    'invoice_number': invoice.invoiceNumber,
                                    'invoice_date': invoice.invoiceDate
                                        ?.toIso8601String(),
                                    'client_id': invoice.clientId,
                                    'items': invoice.items,
                                    'grand_total': invoice.grandTotal,
                                    'tds_percentage': invoice.tdsPercentage,
                                    'receipt_amount': invoice.receiptAmount,
                                    'firm_id': invoice.firmId,
                                  }),
                                },
                              );

                              final recipientIds = await getApprovalRecipients(
                                'accounts_invoice',
                              );
                              if (context.mounted) {
                                if (recipientIds.isNotEmpty) {
                                  final notificationOp = SyncOp(
                                    tableName: 'notifications',
                                    type: SyncType.insert,
                                    description:
                                        'Created approval notification for invoice delete',
                                    data: {
                                      'id': const Uuid().v4(),
                                      'title': 'Invoice Delete Request',
                                      'text':
                                          'A request to delete "${invoice.invoiceNumber}" has been submitted by ${user.name ?? 'Employee'}.',
                                      'route_page': 'notifications',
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
                    ),
                    if (j < rowItems.length - 1) const SizedBox(width: 24),
                  ],
                  for (
                    int k = 0;
                    k < crossAxisCount - rowItems.length;
                    k++
                  ) ...[
                    const SizedBox(width: 24),
                    const Expanded(child: SizedBox()),
                  ],
                ],
              ),
            ),
          );
        }

        final rowCount = (filteredList.length / crossAxisCount).ceil();
        return ListView.builder(
          controller: _scrollController,
          padding: const EdgeInsets.only(bottom: 8),
          itemCount: rowCount + (_hasMore ? 1 : 0),
          itemBuilder: (context, index) {
            if (index >= rowCount) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(
                  child: SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  ),
                ),
              );
            }
            return buildRow(index * crossAxisCount);
          },
        );
      },
    );
  }

  Widget _buildDatePickerField({
    required BuildContext context,
    required String label,
    required String value,
    required IconData icon,
    required VoidCallback onTap,
    required ColorScheme colorScheme,
    required TextTheme textTheme,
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
                fontWeight: FontWeight.w400,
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
                fontWeight: FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
