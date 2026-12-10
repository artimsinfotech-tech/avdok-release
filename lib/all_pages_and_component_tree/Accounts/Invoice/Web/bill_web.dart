import 'package:avdok/Global/functions/financial_year.dart';
import 'dart:async';
import 'dart:convert';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../database/local_to_cloud.dart';

import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../database/database.dart';
import '../../../../services/globals.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/functions/notification_recipients.dart';
import '../../../../services/approval_service.dart';
import '../Common/cash_ledger.dart';
import '../Common/client_picker_dialog.dart';
import '../Common/invoice_case_tag_field.dart';
import '../Common/invoice_reference_details.dart';
import '../Common/invoice_digital_signature.dart';
import '../Common/send_via_email_comp.dart';
import '../Common/send_via_whatsapp_comp.dart';
import '../../../../Global/widgets/send_whatsapp_dialog.dart' show kWhatsAppIcon;
import '../../../Master/Services/Common/add_or_edit_service.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/widgets/pdf_viewer.dart';
import '../../../Invoice_Layout/Function/generate_invoice_pdf.dart';
import '../../../Invoice_Layout/Function/invoice_bank_details.dart';
import '../../../Invoice_Layout/Function/invoice_pan_choice.dart';
import '../../../Invoice_Layout/Common/invoice_number_format.dart';
import 'package:avdok/services/subscription_guard.dart';

// ---------------------------------------------------------------------------
// Data models
// ---------------------------------------------------------------------------

class _BillItemRow {
  final String id;
  final TextEditingController nameCtrl;
  final FocusNode nameFocusNode;
  final TextEditingController qtyCtrl;
  final TextEditingController rateCtrl;
  final TextEditingController discountCtrl;
  double width = 300;
  final ValueNotifier<int> highlightedIndex = ValueNotifier<int>(0);
  final ScrollController scrollController = ScrollController();
  void Function(Service)? onSelectedCallback;
  String? selectedServiceId;
  int gstPercentage = 0;
  String hsnCode = '';

  /// What the user last typed in the name field (the autocomplete overwrites
  /// the field before onSelected runs, so this is what a cancelled
  /// "already added" prompt restores).
  String typedText = '';

  _BillItemRow()
      : id = const Uuid().v4(),
        nameCtrl = TextEditingController(),
        nameFocusNode = FocusNode(),
        qtyCtrl = TextEditingController(text: '1'),
        rateCtrl = TextEditingController(),
        discountCtrl = TextEditingController() {
    nameFocusNode.addListener(() {
      if (nameFocusNode.hasFocus) {
        highlightedIndex.value = 0;
      }
    });
  }

  void dispose() {
    nameCtrl.dispose();
    nameFocusNode.dispose();
    qtyCtrl.dispose();
    rateCtrl.dispose();
    discountCtrl.dispose();
    highlightedIndex.dispose();
    scrollController.dispose();
  }

  double get qty => double.tryParse(qtyCtrl.text) ?? 0;
  double get rate => double.tryParse(rateCtrl.text) ?? 0;
  double get discount => double.tryParse(discountCtrl.text) ?? 0;
  double get lineTotal => (qty * rate) - ((qty * rate) * discount / 100);
  bool get _gstEnabled =>
      Globals.firmDetails?.gstNumber?.trim().isNotEmpty == true;
  double get gstAmount => _gstEnabled ? lineTotal * gstPercentage / 100 : 0;
  double get totalWithGst => lineTotal + gstAmount;
}

class _BillData {
  final TextEditingController invoiceNumberCtrl;
  final TextEditingController tdsPercentageCtrl;
  final TextEditingController dateCtrl;
  final TextEditingController clientNameCtrl;
  final ScrollController itemsScrollCtrl;
  DateTime? invoiceDate;
  String? selectedClientId;
  List<_BillItemRow> items;
  bool tdsEnabled;
  double clientOutstanding;
  bool isGenerated;
  bool isModifyMode;
  bool isSaving;
  bool isPrinting;
  bool isEmailing;
  String? existingInvoiceId;
  String saleType;

  /// Bill is for the Cash Ledger (no client; [selectedClientId] stays null).
  bool cashLedger = false;

  /// File number, loan account, sourcing person, phones (one or more cards).
  final InvoiceReferenceControllers reference = InvoiceReferenceControllers();

  /// Optional case the bill is tagged to.
  String? caseId;

  _BillData({String? initialInvoiceNumber, String? initialSaleType})
      : invoiceNumberCtrl =
            TextEditingController(text: initialInvoiceNumber ?? ''),
        saleType = initialSaleType ?? 'Credit',
        tdsPercentageCtrl = TextEditingController(text: '10'),
        dateCtrl = TextEditingController(
            text: DateFormat('dd/MM/yyyy').format(DateTime.now())),
        clientNameCtrl = TextEditingController(),
        itemsScrollCtrl = ScrollController(),
        invoiceDate = DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day),
        selectedClientId = null,
        items = [_BillItemRow()],
        tdsEnabled = false,
        clientOutstanding = 0,
        isGenerated = false,
        isModifyMode = false,
        isSaving = false,
        isPrinting = false,
        isEmailing = false;

  void dispose() {
    invoiceNumberCtrl.dispose();
    tdsPercentageCtrl.dispose();
    dateCtrl.dispose();
    clientNameCtrl.dispose();
    itemsScrollCtrl.dispose();
    reference.dispose();
    for (final item in items) {
      item.dispose();
    }
  }

  void updateClientName(Client? client) {
    if (client == null) {
      clientNameCtrl.text = '';
      return;
    }
    final isReferred = client.clientSource == 'Referred';
    final primary = isReferred
        ? (client.refFirmName ?? client.name ?? 'Unknown')
        : (client.name ?? 'Unknown');
    final bracket = isReferred ? client.name : null;
    clientNameCtrl.text = bracket != null ? '$primary ($bracket)' : primary;
  }

  /// Picks the Cash Ledger: no client, always a Cash sale.
  void selectCashLedger() {
    cashLedger = true;
    selectedClientId = null;
    saleType = CashLedger.saleType;
    clientOutstanding = 0;
    clientNameCtrl.text = CashLedger.name;
  }

  bool get isEditable => !isGenerated || isModifyMode;

  double get subTotal =>
      items.fold(0.0, (sum, item) => sum + (item.qty * item.rate));
  double get totalDiscount =>
      items.fold(0.0, (sum, item) => sum + ((item.qty * item.rate) * item.discount / 100));
  double get afterDiscount => subTotal - totalDiscount;
  double get totalGst => items.fold(0.0, (sum, item) => sum + item.gstAmount);
  double get taxableTotal => afterDiscount + totalGst;
  double get tdsPercentage => double.tryParse(tdsPercentageCtrl.text) ?? 0;
  double get tdsAmount => tdsEnabled ? taxableTotal * tdsPercentage / 100 : 0;
  double get grandTotal => (taxableTotal - tdsAmount).roundToDouble();
}

String _formatNumberString(String valStr) {
  final numVal = double.tryParse(valStr);
  if (numVal == null) return valStr;
  if (numVal == numVal.toInt()) {
    return numVal.toInt().toString();
  }
  String s = numVal.toString();
  if (s.contains('.')) {
    s = s.replaceAll(RegExp(r'0+$'), '');
    if (s.endsWith('.')) {
      s = s.substring(0, s.length - 1);
    }
  }
  return s;
}

// ---------------------------------------------------------------------------
// Main widget
// ---------------------------------------------------------------------------

class BillWeb extends StatefulWidget {
  final VoidCallback? onExit;
  final ValueChanged<bool>? onEditableChanged;
  final Invoice? existingInvoice;
  final bool startInModifyMode;

  const BillWeb({
    super.key,
    this.onExit,
    this.onEditableChanged,
    this.existingInvoice,
    this.startInModifyMode = false,
  });

  @override
  State<BillWeb> createState() => _BillWebState();
}

class _BillWebState extends State<BillWeb> with TickerProviderStateMixin {
  late TabController _tabController;
  final List<_BillData> _bills = [];

  List<Client> _clients = [];
  List<String> _pendingApprovalIds = [];
  StreamSubscription? _clientsSub;
  StreamSubscription? _invoiceNumSub;
  StreamSubscription? _invoiceDeleteSub;
  StreamSubscription? _pendingApprovalsSub;
  List<Service> _services = [];
  StreamSubscription? _servicesSub;

  Permission? _invoicePermission;
  StreamSubscription<Permission>? _permissionSub;
  bool _canModify = true;
  bool _canDelete = true;
  bool _canCreateService = false;

  int _nextInvoiceNum = 1;
  DateTime _currentFyDate = DateTime.now();

  /// Invoice number format from Invoice Settings (loaded in [_init]).
  InvoiceNumberFormat _numberFormat = const InvoiceNumberFormat();

  String _formatInvoiceNumber(DateTime date, int num) =>
      _numberFormat.format(date, num);

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 0,
      vsync: this,
      animationDuration: Duration.zero,
    );
    _setupPermissionStream();
    _setupPendingApprovalsStream();
    _init();
  }

  void _setupPermissionStream() {
    _permissionSub?.cancel();

    final user = Globals.userDetails;
    final isAdmin = user?.admin == true ||
        user?.adminAdvocate == true ||
        user?.designationId == null;

    if (isAdmin) {
      setState(() {
        _canModify = true;
        _canDelete = true;
        // Admins bypass permission checks in _saveBill
      });
      return;
    }

    _permissionSub = watchUserPermission('accounts_invoice').listen((perm) {
      if (mounted) {
        setState(() {
          _invoicePermission = perm;
          _canModify = perm.hasCanUpdate;
          _canDelete = perm.hasCanDelete;
        });
      }
    });
  }

  void _updateAllInvoiceNumbers() {
    for (final bill in _bills) {
      if (bill.isGenerated || bill.existingInvoiceId != null) continue;
      bill.invoiceNumberCtrl.text =
          _formatInvoiceNumber(_currentFyDate, _nextInvoiceNum);
    }
  }

  bool get _isAnyBillEditable => _bills.any((bill) => !bill.isGenerated || bill.isModifyMode);

  void _notifyEditableChanged() {
    if (widget.onEditableChanged != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          widget.onEditableChanged!(_isAnyBillEditable);
        }
      });
    }
  }

  Future<void> _init() async {
    _numberFormat = await InvoiceNumberFormat.load(Globals.firmDetails?.id);

    // Fetch services first so they are available when _billDataFromInvoice is called
    try {
      final db = AppDatabase.instance;
      final firmId = Globals.firmDetails?.id;
      final query = db.select(db.services)..where((t) => t.rowDeleted.equals(false));
      if (firmId != null) {
        query.where((t) => t.firmId.equals(firmId));
      }
      _services = await query.get();
    } catch (_) {}

    if (widget.existingInvoice != null) {
      _bills.add(_billDataFromInvoice(widget.existingInvoice!));
    } else {
      await _fetchNextInvoiceNumber();
      _bills.add(_BillData(initialInvoiceNumber: _formatInvoiceNumber(DateTime.now(), _nextInvoiceNum)));
    }

    // Check service creation permission
    try {
      final user = Globals.userDetails;
      final isAdmin = user?.admin == true || user?.adminAdvocate == true || user?.designationId == null;
      if (isAdmin) {
        _canCreateService = true;
      } else {
        final perm = await userPermission('services');
        _canCreateService = perm.hasCanCreate;
      }
    } catch (_) {}

    _rebuildTabController(newIndex: 0);
    _setupClientsStream();
    _setupInvoiceNumberStream();
    _setupServicesStream();
    _setupInvoiceDeleteWatcher();
    _notifyEditableChanged();
  }

  _BillData _billDataFromInvoice(Invoice invoice) {
    final bill = _BillData(
      initialInvoiceNumber: invoice.invoiceNumber ?? '',
      initialSaleType: invoice.saleType ?? 'Credit',
    );
    bill.isGenerated = true;
    bill.isModifyMode = widget.startInModifyMode;
    bill.invoiceDate = invoice.invoiceDate != null ? DateTime(invoice.invoiceDate!.year, invoice.invoiceDate!.month, invoice.invoiceDate!.day) : null;
    bill.dateCtrl.text = invoice.invoiceDate != null
        ? DateFormat('dd/MM/yyyy').format(invoice.invoiceDate!)
        : '';
    bill.selectedClientId = invoice.clientId;
    if (CashLedger.isCashLedgerInvoice(invoice)) bill.selectCashLedger();
    bill.existingInvoiceId = invoice.id;
    bill.reference.loadFrom(invoice);
    bill.caseId = invoice.caseId;
    bill.tdsEnabled = invoice.tdsPercentage != null;
    if (invoice.tdsPercentage != null) {
      bill.tdsPercentageCtrl.text = invoice.tdsPercentage.toString();
    }

    // Parse items JSON
    if (invoice.items != null && invoice.items!.isNotEmpty) {
      try {
        final list = jsonDecode(invoice.items!) as List;
        bill.items.clear();
        for (final item in list) {
          final row = _BillItemRow();
          row.selectedServiceId = item['id'];

          // GST & HSN are shown from the stored invoice fields (edit/view
          // mode); the service record is only a fallback for older invoices
          // that were saved before GST was stored per item.
          final storedGst = (item['gst'] as num?)?.toInt() ??
              (item['gst_percentage'] as num?)?.toInt();
          final storedHsn = item['hsn'] as String?;

          if (row.selectedServiceId != null) {
            final match = _services.firstWhere(
              (s) => s.id == row.selectedServiceId,
              orElse: () => Service(
                id: '',
                createdAt: DateTime.now(),
                serviceName: null,
                amount: null,
                firmId: null,
                updatedAt: null,
                rowDeleted: false,
                gst: null,
              ),
            );
            row.nameCtrl.text = match.serviceName ?? item['name'] ?? '';
            row.gstPercentage = storedGst ?? match.gst ?? 0;
            row.hsnCode = storedHsn ?? '998212';
          } else {
            row.nameCtrl.text = item['name'] ?? '';
            row.gstPercentage = storedGst ?? 0;
            row.hsnCode = storedHsn ?? '998212';
          }

          row.typedText = row.nameCtrl.text;
          row.qtyCtrl.text = _formatNumberString((item['qty'] ?? 1).toString());
          row.rateCtrl.text = _formatNumberString((item['rate'] ?? 0).toString());
          // Recover discount from total
          final qty = (item['qty'] ?? 1).toDouble();
          final rate = (item['rate'] ?? 0).toDouble();
          final total = (item['total'] ?? qty * rate).toDouble();
          if (qty * rate > 0) {
            final discountPct = (1 - total / (qty * rate)) * 100;
            final roundedDiscount = double.parse(discountPct.toStringAsFixed(2));
            row.discountCtrl.text = roundedDiscount > 0.01 ? _formatNumberString(roundedDiscount.toString()) : '0';
          }
          bill.items.add(row);
        }
      } catch (_) {}
    }

    return bill;
  }

  Future<void> _fetchNextInvoiceNumber() async {
    try {
      _nextInvoiceNum = await InvoiceNumberFormat.nextSequence(
        AppDatabase.instance,
        Globals.firmDetails?.id,
      );
    } catch (_) {
      _nextInvoiceNum = 1;
    }
  }

  @override
  void dispose() {
    _permissionSub?.cancel();
    _pendingApprovalsSub?.cancel();
    _tabController.dispose();
    _clientsSub?.cancel();
    _invoiceNumSub?.cancel();
    _invoiceDeleteSub?.cancel();
    _servicesSub?.cancel();
    for (final bill in _bills) {
      bill.dispose();
    }
    super.dispose();
  }

  void _setupPendingApprovalsStream() {
    _pendingApprovalsSub = ApprovalService.watchPendingApprovalIds('invoice').listen((ids) {
      if (mounted) {
        setState(() {
          _pendingApprovalIds = ids;
        });
      }
    });
  }

  void _setupClientsStream() {
    _clientsSub?.cancel();
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;

    final query = db.select(db.clients)
      ..where((t) => t.rowDeleted.equals(false));
    if (firmId != null) {
      query.where((t) => t.firmId.equals(firmId));
    }

    _clientsSub = query.watch().listen((clients) {
      if (mounted) {
        setState(() {
          _clients = clients;
          for (final bill in _bills) {
            _updateClientOutstanding(bill);
          }
        });
      }
    });
  }

  void _setupServicesStream() {
    _servicesSub?.cancel();
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;

    final query = db.select(db.services)
      ..where((t) => t.rowDeleted.equals(false));
    if (firmId != null) {
      query.where((t) => t.firmId.equals(firmId));
    }

    _servicesSub = query.watch().listen((services) {
      if (mounted) {
        setState(() {
          _services = services;

          // Resolve service names for existing invoices if they haven't been resolved yet
          for (final bill in _bills) {
            for (final item in bill.items) {
              if (item.selectedServiceId != null && item.nameCtrl.text.isEmpty) {
                final match = services.firstWhere(
                  (s) => s.id == item.selectedServiceId,
                  orElse: () => Service(
                    id: '',
                    createdAt: DateTime.now(),
                    serviceName: null,
                    amount: null,
                    firmId: null,
                    updatedAt: null,
                    rowDeleted: false,
                  ),
                );
                if (match.serviceName != null) {
                  item.nameCtrl.text = match.serviceName!;
                }
              }
            }
          }
        });
      }
    });
  }

  void _setupInvoiceNumberStream() {
    _invoiceNumSub?.cancel();
    final query = InvoiceNumberFormat.seriesQuery(
      AppDatabase.instance,
      Globals.firmDetails?.id,
    );

    _invoiceNumSub = query.watch().listen((results) {
      if (!mounted) return;
      final nextNum =
          InvoiceNumberFormat.maxSequence(results.map((r) => r.invoiceNumber)) + 1;
      if (nextNum > _nextInvoiceNum) {
        setState(() {
          _nextInvoiceNum = nextNum;
          _updateAllInvoiceNumbers();
        });
      }
    });
  }

  void _setupInvoiceDeleteWatcher() {
    _invoiceDeleteSub?.cancel();
    final existingId = widget.existingInvoice?.id;
    if (existingId == null) return;

    final db = AppDatabase.instance;
    final query = db.select(db.invoices)
      ..where((t) => t.id.equals(existingId));

    _invoiceDeleteSub = query.watch().listen((results) {
      if (!mounted) return;
      final invoice = results.isNotEmpty ? results.first : null;

      // Invoice deleted
      if (invoice == null || invoice.rowDeleted) {
        _invoiceDeleteSub?.cancel();
        _showDeletedDialog();
        return;
      }

      // Skip sync if the user is currently editing
      final billIdx = _bills.indexWhere((b) => b.existingInvoiceId == existingId);
      if (billIdx == -1) return;
      final bill = _bills[billIdx];
      if (bill.isEditable) return;

      // Sync all fields from remote
      setState(() {
        // Invoice number
        if (invoice.invoiceNumber != null) {
          bill.invoiceNumberCtrl.text = invoice.invoiceNumber!;
        }

        // Invoice date
        if (invoice.invoiceDate != null) {
          bill.invoiceDate = DateTime(invoice.invoiceDate!.year, invoice.invoiceDate!.month, invoice.invoiceDate!.day);
          bill.dateCtrl.text = DateFormat('dd/MM/yyyy').format(invoice.invoiceDate!);
        }

        // Client
        if (invoice.clientId != bill.selectedClientId) {
          bill.selectedClientId = invoice.clientId;
          _updateClientOutstanding(bill);
        }

        // TDS
        bill.tdsEnabled = invoice.tdsPercentage != null;
        if (invoice.tdsPercentage != null) {
          bill.tdsPercentageCtrl.text = invoice.tdsPercentage.toString();
        }

        // Reference details
        bill.reference.loadFrom(invoice);
        bill.caseId = invoice.caseId;

        // Items
        _syncItemsFromJson(bill, invoice.items);
      });
    });
  }

  void _syncItemsFromJson(_BillData bill, String? itemsJson) {
    if (itemsJson == null || itemsJson.isEmpty) return;
    try {
      final list = jsonDecode(itemsJson) as List;

      // Dispose old rows
      for (final item in bill.items) {
        item.dispose();
      }
      bill.items.clear();

      for (final item in list) {
        final row = _BillItemRow();
        row.selectedServiceId = item['id'];

        // GST & HSN are shown from the stored invoice fields (edit/view
        // mode); the service record is only a fallback for older invoices.
        final storedGst = (item['gst'] as num?)?.toInt() ??
            (item['gst_percentage'] as num?)?.toInt();
        final storedHsn = item['hsn'] as String?;

        if (row.selectedServiceId != null) {
          final match = _services.firstWhere(
            (s) => s.id == row.selectedServiceId,
            orElse: () => Service(
              id: '', createdAt: DateTime.now(), serviceName: null,
              amount: null, firmId: null, updatedAt: null, rowDeleted: false,
              gst: null,
            ),
          );
          row.nameCtrl.text = match.serviceName ?? item['name'] ?? '';
          row.gstPercentage = storedGst ?? match.gst ?? 0;
          row.hsnCode = storedHsn ?? '998212';
        } else {
          row.nameCtrl.text = item['name'] ?? '';
          row.gstPercentage = storedGst ?? 0;
          row.hsnCode = storedHsn ?? '998212';
        }

        row.typedText = row.nameCtrl.text;
        row.qtyCtrl.text = _formatNumberString((item['qty'] ?? 1).toString());
        row.rateCtrl.text = _formatNumberString((item['rate'] ?? 0).toString());

        final qty = (item['qty'] ?? 1).toDouble();
        final rate = (item['rate'] ?? 0).toDouble();
        final total = (item['total'] ?? qty * rate).toDouble();
        if (qty * rate > 0) {
          final discountPct = (1 - total / (qty * rate)) * 100;
          final roundedDiscount = double.parse(discountPct.toStringAsFixed(2));
          row.discountCtrl.text = roundedDiscount > 0.01
              ? _formatNumberString(roundedDiscount.toString())
              : '0';
        }
        bill.items.add(row);
      }
    } catch (_) {}
  }

  void _showDeletedDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PopScope(
        canPop: false,
        child: AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          icon: Icon(Icons.delete_forever_rounded, size: 48, color: Theme.of(ctx).colorScheme.error),
          title: const Text('Invoice Deleted'),
          content: const Text('This invoice has been deleted by another user.'),
          actions: [
            ElevatedButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                if (widget.onExit != null) {
                  widget.onExit!();
                } else {
                  Navigator.of(context).pop();
                }
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Theme.of(ctx).colorScheme.primary,
                foregroundColor: Theme.of(ctx).colorScheme.onPrimary,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: const Text('OK'),
            ),
          ],
        ),
      ),
    );
  }

  // -- Tab management -------------------------------------------------------

  void _rebuildTabController({int? newIndex}) {
    final oldIndex = newIndex ?? _tabController.index;
    _tabController.dispose();
    _tabController = TabController(
      length: _bills.length,
      vsync: this,
      initialIndex: oldIndex.clamp(0, _bills.length - 1),
      animationDuration: Duration.zero,
    );
  }

  void _addBill() {
    setState(() {
      _bills.add(_BillData(initialInvoiceNumber: _formatInvoiceNumber(DateTime.now(), _nextInvoiceNum)));
      _rebuildTabController(newIndex: _bills.length - 1);
    });
    _notifyEditableChanged();
  }

  void _closeBill(int index) async {
    if (_bills.length <= 1) return;

    final confirmed = await ConfirmationDialog.show(
      context: context,
      title: 'Close Bill',
      message:
          'Are you sure you want to close this bill? Unsaved data will be lost.',
      confirmText: 'Close',
      isDestructive: true,
      icon: Icons.close_rounded,
      onConfirm: () {},
    );

    if (confirmed == true && mounted) {
      setState(() {
        _bills[index].dispose();
        _bills.removeAt(index);
        _rebuildTabController();
      });
      _notifyEditableChanged();
    }
  }

  // -- Client Outstanding ---------------------------------------------------

  void _updateClientOutstanding(_BillData bill) {
    if (bill.selectedClientId == null) {
      bill.clientOutstanding = 0;
      return;
    }

    final client = _clients.firstWhere(
      (c) => c.id == bill.selectedClientId,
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

    bill.clientOutstanding = double.tryParse(client.balance ?? '0') ?? 0;
    bill.updateClientName(client);
  }

  Future<void> _deleteBill(_BillData bill) async {
    if (!Globals.checkInternetWithToast()) return;
    if (bill.existingInvoiceId == null) return;

    final confirm = await ConfirmationDialog.show(
      context: context,
      title: 'Delete Invoice',
      message:
          'Are you sure you want to delete ${bill.invoiceNumberCtrl.text}?',
      confirmText: 'Delete',
      isDestructive: true,
      icon: Icons.delete_outline_rounded,
      onConfirm: () {},
    );

    if (confirm == true) {
      if (!mounted) return;

      final permission = await userPermission('accounts_invoice');
      final user = Globals.userDetails;
      final isAdmin =
          user?.admin == true ||
          user?.adminAdvocate == true ||
          user?.designationId == null;

      if (!mounted) return;

      final bool canDelete = permission.hasCanDelete;
      final bool deleteNeedsApproval = permission.hasDeleteNeedsApproval;

      if (isAdmin || (canDelete && !deleteNeedsApproval)) {
        _invoiceDeleteSub?.cancel();
        await LocalToCloud.syncData(
          context: context,
          ops: [
            SyncOp(
              tableName: 'invoice',
              type: SyncType.delete,
              description: 'Deleted invoice: ${bill.invoiceNumberCtrl.text}',
              data: {'id': bill.existingInvoiceId!},
            ),
          ],
          popOnSuccess: false,
        );
        if (mounted) {
          ToastService.show('Invoice deleted successfully');
          widget.onExit?.call();
        }
      } else if (canDelete && deleteNeedsApproval) {
        final approvalId = const Uuid().v4();
        final firmId = Globals.firmDetails?.id ?? '';

        final db = AppDatabase.instance;
        final dbInvoice = await (db.select(db.invoices)
              ..where((t) => t.id.equals(bill.existingInvoiceId!)))
            .getSingleOrNull();

        if (dbInvoice == null) return;

        final approvalOp = SyncOp(
          tableName: 'global_approval',
          type: SyncType.insert,
          description:
              'Sent invoice delete request for approval: ${bill.invoiceNumberCtrl.text}',
          data: {
            'id': approvalId,
            'description':
                'Invoice Delete Request: ${bill.invoiceNumberCtrl.text}',
            'approval_type': 'Delete',
            'status': 'Pending',
            'action_by': user!.id,
            'firm_id': firmId,
            'table_name': 'invoice',
            'update_or_delete_row_id': bill.existingInvoiceId!,
            'old_data': jsonEncode({
              'id': dbInvoice.id,
              'invoice_number': dbInvoice.invoiceNumber,
              'invoice_date': dbInvoice.invoiceDate?.toIso8601String(),
              'client_id': dbInvoice.clientId,
              'items': dbInvoice.items,
              'grand_total': dbInvoice.grandTotal,
              'tds_percentage': dbInvoice.tdsPercentage,
              'receipt_amount': dbInvoice.receiptAmount,
              'firm_id': dbInvoice.firmId,
              'sale_type': dbInvoice.saleType,
              ...InvoiceReferenceControllers.payloadOf(dbInvoice),
            }),
          },
        );

        final recipientIds = await getApprovalRecipients('accounts_invoice');
        if (mounted) {
          if (recipientIds.isNotEmpty) {
            final notificationOp = SyncOp(
              tableName: 'notifications',
              type: SyncType.insert,
              description: 'Created approval notification for invoice delete',
              data: {
                'id': const Uuid().v4(),
                'title': 'Invoice Delete Request',
                'text':
                    'A request to delete "${bill.invoiceNumberCtrl.text}" has been submitted by ${user.name ?? 'Employee'}.',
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
          if (mounted) {
            ToastService.show('Delete request sent for approval');
            widget.onExit?.call();
          }
        }
      }
    }
  }

  // -- Save logic -----------------------------------------------------------

  Future<void> _saveBill(_BillData bill) async {
    if (bill.isSaving) return;
    // Validate
    if (bill.selectedClientId == null && !bill.cashLedger) {
      ToastService.show('Please select a client', type: ToastType.error);
      return;
    }
    if (bill.items.isEmpty ||
        bill.items.every((item) => item.nameCtrl.text.trim().isEmpty)) {
      ToastService.show('Please add at least one item', type: ToastType.error);
      return;
    }

    // Check internet
    if (!Globals.checkInternetWithToast()) return;

    final bool isUpdate = bill.existingInvoiceId != null;

    // Subscription limit check (only for new invoices)
    if (!isUpdate) {
      if (!await SubscriptionGuard.ensureCanAddInvoice(date: bill.invoiceDate)) {
        return;
      }
    }

    // Permission check
    final user = Globals.userDetails;
    final isAdmin = user?.admin == true ||
        user?.adminAdvocate == true ||
        user?.designationId == null;

    final bool canCreate = _invoicePermission?.hasCanCreate ?? false;
    final bool createNeedsApproval =
        _invoicePermission?.hasCreateNeedsApproval ?? false;
    final bool canUpdate = _invoicePermission?.hasCanUpdate ?? false;
    final bool updateNeedsApproval =
        _invoicePermission?.hasUpdateNeedsApproval ?? false;

    // Determine if this user can proceed directly, needs approval, or is blocked
    final bool canProceedDirect = isAdmin ||
        (isUpdate
            ? (canUpdate && !updateNeedsApproval)
            : (canCreate && !createNeedsApproval));
    final bool needsApproval = !isAdmin &&
        (isUpdate
            ? (canUpdate && updateNeedsApproval)
            : (canCreate && createNeedsApproval));

    if (!canProceedDirect && !needsApproval) {
      ToastService.show(
        isUpdate
            ? 'You do not have permission to edit invoices'
            : 'You do not have permission to create invoices',
        type: ToastType.error,
      );
      return;
    }

    // Which bank account does this bill show? Asks the user when the layout is
    // set to "select bank account while creating invoice"; the chosen account
    // is stored on the invoice (frozen copy) in the bank_details column.
    if (!mounted) return;
    final bankChoice = await chooseInvoiceBankDetails(
      context,
      firmId: Globals.firmDetails?.id ?? '',
      invoiceId: bill.existingInvoiceId,
    );
    if (bankChoice.cancelled || !mounted) return;

    // Show the PAN number on this bill? Only asked when the layout is set to
    // "ask while creating invoice"; the answer is stored in show_pan_number.
    final panChoice = await chooseInvoicePanVisibility(
      context,
      firmId: Globals.firmDetails?.id ?? '',
      invoiceId: bill.existingInvoiceId,
    );
    if (panChoice.cancelled || !mounted) return;

    // --- Approval path -------------------------------------------------------
    if (needsApproval) {
      setState(() => bill.isSaving = true);
      try {
        final firmId = Globals.firmDetails?.id ?? '';
        final approvalId = const Uuid().v4();
        final dateStr = bill.invoiceDate != null
            ? DateFormat('yyyy-MM-dd 00:00:00').format(bill.invoiceDate!)
            : null;
        final itemsJson = bill.items
            .where((item) => item.nameCtrl.text.trim().isNotEmpty)
            .map((item) {
              final name = item.nameCtrl.text.trim();
              final base = {
                'rate': item.rate,
                'qty': item.qty,
                'total': item.lineTotal,
                'gst': item.gstPercentage,
                'gst_amount': item.gstAmount,
                'total_with_gst': item.totalWithGst,
                'hsn': item.hsnCode,
              };
              return item.selectedServiceId != null
                  ? {'id': item.selectedServiceId, ...base}
                  : {'name': name, ...base};
            })
            .toList();

        final newData = {
          'id': bill.existingInvoiceId ?? const Uuid().v4(),
          'invoice_number': bill.invoiceNumberCtrl.text.trim(),
          'invoice_date': dateStr,
          'client_id': bill.selectedClientId,
          'items': jsonEncode(itemsJson),
          'grand_total': bill.grandTotal,
          'tds_percentage':
              bill.tdsEnabled ? bill.tdsPercentage.toInt() : null,
          'firm_id': firmId,
          'sale_type': bill.saleType,
          'receipt_amount': bill.saleType == 'Cash' ? bill.grandTotal : null,
          if (bankChoice.snapshotJson != null)
            'bank_details': bankChoice.snapshotJson,
          if (panChoice.show != null) 'show_pan_number': panChoice.show,
          ...bill.reference.toPayload(),
          // Only sent when used (or being cleared), so a bill without a case tag saves as before.
          if (bill.caseId != null || widget.existingInvoice?.caseId != null)
            'case_id': bill.caseId,
        };

        // Build old_data with same field names as new_data
        Map<String, dynamic>? oldData;
        if (isUpdate && widget.existingInvoice != null) {
          final existingInv = widget.existingInvoice!;
          
          oldData = {
            'id': existingInv.id,
            'invoice_number': existingInv.invoiceNumber,
            'invoice_date': existingInv.invoiceDate != null
                ? DateFormat('yyyy-MM-dd 00:00:00').format(existingInv.invoiceDate!)
                : null,
            'client_id': existingInv.clientId,
            'items': existingInv.items,
            'grand_total': existingInv.grandTotal,
            'tds_percentage': existingInv.tdsPercentage,
            'firm_id': existingInv.firmId,
            'sale_type': existingInv.saleType,
            'receipt_amount': existingInv.receiptAmount,
            ...InvoiceReferenceControllers.payloadOf(existingInv),
          };
        }

        final approvalOp = SyncOp(
          tableName: 'global_approval',
          type: SyncType.insert,
          description: isUpdate
              ? 'Sent invoice update request for approval: ${bill.invoiceNumberCtrl.text}'
              : 'Sent invoice create request for approval: ${bill.invoiceNumberCtrl.text}',
          data: {
            'id': approvalId,
            'description': isUpdate
                ? 'Invoice Update Request: ${bill.invoiceNumberCtrl.text}'
                : 'Invoice Create Request: ${bill.invoiceNumberCtrl.text}',
            'approval_type': isUpdate ? 'Update' : 'Insert',
            'status': 'Pending',
            'action_by': user!.id,
            'firm_id': firmId,
            'table_name': 'invoice',
            if (isUpdate) ...{
              'update_or_delete_row_id': bill.existingInvoiceId,
              if (oldData != null) 'old_data': jsonEncode(oldData),
            },
            'new_data': jsonEncode(newData),
          },
        );

        final recipientIds =
            await getApprovalRecipients('accounts_invoice');
        if (!mounted) return;

        if (recipientIds.isNotEmpty) {
          final notificationOp = SyncOp(
            tableName: 'notifications',
            type: SyncType.insert,
            description: 'Created approval notification for invoice',
            data: {
              'id': const Uuid().v4(),
              'title': isUpdate
                  ? 'Invoice Update Request'
                  : 'Invoice Create Request',
              'text': isUpdate
                  ? 'A request to update invoice "${bill.invoiceNumberCtrl.text}" has been submitted by ${user.name ?? 'Employee'}.'
                  : 'A request to create invoice "${bill.invoiceNumberCtrl.text}" has been submitted by ${user.name ?? 'Employee'}.',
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
        if (mounted) {
          setState(() => bill.isSaving = false);
          ToastService.show(
            isUpdate
                ? 'Invoice update request sent for approval'
                : 'Invoice create request sent for approval',
          );
          // Signal that the bill is no longer in an editable/dirty state so
          // that the parent (invoice_web) won't show the exit-confirmation
          // dialog, then navigate back to the invoice list.
          widget.onEditableChanged?.call(false);
          widget.onExit?.call();
        }
      } catch (e) {
        if (mounted) {
          setState(() => bill.isSaving = false);
          ToastService.show('Failed to submit approval request',
              type: ToastType.error);
        }
      }
      return;
    }
    // --- End approval path ---------------------------------------------------

    setState(() => bill.isSaving = true);

    // Build items JSON
    final itemsJson = bill.items
        .where((item) => item.nameCtrl.text.trim().isNotEmpty)
        .map((item) {
          final name = item.nameCtrl.text.trim();
          final base = {
            'rate': item.rate,
            'qty': item.qty,
            'total': item.lineTotal,
            'gst': item.gstPercentage,
            'gst_amount': item.gstAmount,
            'total_with_gst': item.totalWithGst,
            'hsn': item.hsnCode,
          };
          if (item.selectedServiceId != null) {
            return {'id': item.selectedServiceId, ...base};
          } else {
            return {'name': name, ...base};
          }
        })
        .toList();

    try {
      final firmId = Globals.firmDetails?.id;
      final id = isUpdate ? bill.existingInvoiceId! : const Uuid().v4();

      final dateStr = bill.invoiceDate != null
          ? DateFormat('yyyy-MM-dd 00:00:00').format(bill.invoiceDate!)
          : null;

      // Guard against FK violation: if the selected client was created locally
      // but has not yet synced to Supabase, upsert it now so that the invoice's
      // foreign-key constraint is satisfied. We do this as a direct idempotent
      // upsert (not through LocalToCloud) because the client is already saved
      // locally — we only need to ensure it's present in the cloud.
      if (bill.selectedClientId != null) {
        final existsInCloud = await _clientExistsInSupabase(
          bill.selectedClientId!,
        );
        if (!existsInCloud) {
          final db = AppDatabase.instance;
          final localClient = await (db.select(db.clients)
                ..where((c) => c.id.equals(bill.selectedClientId!)))
              .getSingleOrNull();
          if (localClient != null) {
            await Supabase.instance.client.from('clients').upsert({
              'id': localClient.id,
              'created_at': localClient.createdAt.toIso8601String(),
              if (localClient.updatedAt != null)
                'updated_at': localClient.updatedAt!.toIso8601String(),
              'name': localClient.name,
              'email': localClient.email,
              'contact_number_1': localClient.contactNumber1,
              'contact_number_2': localClient.contactNumber2,
              'address': localClient.address,
              'state': localClient.state,
              'pincode': localClient.pincode,
              'org': localClient.org,
              'contact_person_name_for_org': localClient.contactPersonNameForOrg,
              'contact_person_designation_for_org':
                  localClient.contactPersonDesignationForOrg,
              'fathers_name': localClient.fathersName,
              'spouse_name': localClient.spouseName,
              'client_source': localClient.clientSource,
              'ref_firm_name': localClient.refFirmName,
              'firm_contact_number': localClient.firmContactNumber,
              'ref_firm_contact_person_name':
                  localClient.refFirmContactPersonName,
              'ref_firm_address': localClient.refFirmAddress,
              'balance': localClient.balance,
              'gst_number': localClient.gstNumber,
              'ref_firm_email': localClient.refFirmEmail,
              'firm_id': localClient.firmId,
              'row_deleted': localClient.rowDeleted,
            });
            debugPrint(
              'bill_web: Pre-synced client ${localClient.id} to Supabase before invoice save',
            );
          }
        }
      }

      if (!mounted) return;

      final op = SyncOp(
        tableName: 'invoice',
        type: isUpdate ? SyncType.update : SyncType.insert,
        description: isUpdate
            ? 'Updated invoice: ${bill.invoiceNumberCtrl.text}'
            : 'Created invoice: ${bill.invoiceNumberCtrl.text}',
        data: {
          'id': id,
          if (!isUpdate) 'created_at': DateTime.now().toIso8601String(),
          if (!isUpdate) 'invoice_number': bill.invoiceNumberCtrl.text.trim(),
          'invoice_date': dateStr,
          'client_id': bill.selectedClientId,
          'items': jsonEncode(itemsJson),
          'grand_total': bill.grandTotal,
          'tds_percentage': bill.tdsEnabled ? bill.tdsPercentage.toInt() : null,
          'firm_id': firmId,
          'sale_type': bill.saleType,
          'receipt_amount': bill.saleType == 'Cash' ? bill.grandTotal : null,
          if (bankChoice.snapshotJson != null)
            'bank_details': bankChoice.snapshotJson,
          if (panChoice.show != null) 'show_pan_number': panChoice.show,
          ...bill.reference.toPayload(),
          // Only sent when used (or being cleared), so a bill without a case tag saves as before.
          if (bill.caseId != null || widget.existingInvoice?.caseId != null)
            'case_id': bill.caseId,
        },
      );

      await LocalToCloud.syncData(
        context: context,
        ops: [op],
        popOnSuccess: false,
        onPop: () async {
          ToastService.show('Invoice saved successfully',
              type: ToastType.success);
          await _fetchNextInvoiceNumber();
          if (mounted) {
            setState(() {
              bill.existingInvoiceId = id;
              bill.isGenerated = true;
              bill.isModifyMode = false;
              bill.isSaving = false;
              _updateAllInvoiceNumbers();
            });
            _notifyEditableChanged();
          }
        },
      );
    } catch (e) {
      if (mounted) {
        setState(() => bill.isSaving = false);
        ToastService.show('Failed to save invoice', type: ToastType.error);
      }
    }
  }

  /// Returns true if [clientId] already exists in the Supabase `clients` table.
  Future<bool> _clientExistsInSupabase(String clientId) async {
    try {
      final result = await Supabase.instance.client
          .from('clients')
          .select('id')
          .eq('id', clientId)
          .limit(1);
      return (result as List).isNotEmpty;
    } catch (_) {
      // If we can't check (offline, etc.) assume it exists to avoid a double
      // insert; the invoice sync will fail with the FK error and roll back.
      return true;
    }
  }

  /// Returns the organization's financial-year bounds that contain [date].
  ({DateTime first, DateTime last}) _financialYearFor(DateTime date) {
    final fy = FinancialYear.current;
    return (first: fy.startOf(date), last: fy.endOf(date));
  }

  // -- Date picker ----------------------------------------------------------

  Future<void> _pickDate(_BillData bill) async {
    final base = bill.invoiceDate ?? DateTime.now();
    DateTime firstDate;
    DateTime lastDate;
    if (bill.isGenerated) {
      // Edit mode — constrain to the financial year of the current date.
      final fy = _financialYearFor(base);
      firstDate = fy.first;
      lastDate = fy.last;
    } else {
      firstDate = DateTime(2020);
      lastDate = DateTime(2100);
    }
    final picked = await showDatePicker(
      context: context,
      initialDate: base,
      firstDate: firstDate,
      lastDate: lastDate,
    );
    if (picked != null) {
      final normalizedPicked = DateTime(picked.year, picked.month, picked.day);
      _currentFyDate = normalizedPicked;
      await _fetchNextInvoiceNumber();
      if (!mounted) return;
      _setupInvoiceNumberStream();
      setState(() {
        bill.invoiceDate = normalizedPicked;
        bill.dateCtrl.text = DateFormat('dd/MM/yyyy').format(normalizedPicked);
        _updateAllInvoiceNumbers();
      });
    }
  }

  // -- Build ----------------------------------------------------------------

  String get _headerTitle {
    if (widget.existingInvoice == null) return 'New Invoice';
    final bill = _bills.isNotEmpty ? _bills[_tabController.index] : null;
    if (bill != null && bill.isModifyMode) return 'Modify Invoice';
    return 'View Invoice';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final isExistingInvoice = widget.existingInvoice != null;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: Column(
        children: [
          // -- Top Header --
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
            child: Row(
              children: [
                Icon(Icons.receipt_long_rounded,
                    size: 28, color: colorScheme.primary),
                const SizedBox(width: 12),
                Text(
                  _headerTitle,
                  style: textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onSurface,
                    letterSpacing: -0.5,
                  ),
                ),
                const Spacer(),

                ElevatedButton.icon(

                  onPressed: () {
                    if (widget.onExit != null) {
                      widget.onExit!();
                    } else {
                      Navigator.of(context).pop();
                    }
                  },
                  icon: const Icon(Icons.arrow_back_rounded, size: 18),
                  label: const Text(
                    'Exit',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  style: ButtonStyle(
                    elevation: WidgetStateProperty.all(0),
                    backgroundColor: WidgetStateProperty.all(
                        colorScheme.error.withValues(alpha: 0.1)),
                    foregroundColor:
                        WidgetStateProperty.all(colorScheme.error),
                    overlayColor: WidgetStateProperty.all(Colors.transparent),
                    padding: WidgetStateProperty.all(
                        const EdgeInsets.symmetric(
                            horizontal: 20, vertical: 14)),
                    shape: WidgetStateProperty.all(
                      RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(color: colorScheme.error),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // -- Tab Bar Row (hidden when viewing/modifying an existing invoice) --
          if (!isExistingInvoice)
          Container(
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: colorScheme.outline.withValues(alpha: 0.5),
                  width: 1,
                ),
              ),
            ),
            child: Row(
              children: [
                Flexible(
                  child: IntrinsicWidth(
                    child: TabBar(
                      controller: _tabController,
                      isScrollable: true,
                      tabAlignment: TabAlignment.start,
                      indicatorSize: TabBarIndicatorSize.label,
                      dividerColor: Colors.transparent,
                      labelColor: colorScheme.primary,
                      unselectedLabelColor:
                          colorScheme.onSurface.withValues(alpha: 0.6),
                      indicatorWeight: 3,
                      labelStyle: textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w600),
                      unselectedLabelStyle: textTheme.titleSmall,
                      tabs: List.generate(_bills.length, (index) {
                        return Tab(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text('Invoice ${index + 1}'),
                              if (_bills.length > 1) ...[
                                const SizedBox(width: 8),
                                GestureDetector(
                                  onTap: () => _closeBill(index),
                                  child: Icon(
                                    Icons.close_rounded,
                                    size: 16,
                                    color: colorScheme.onSurface
                                        .withValues(alpha: 0.5),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        );
                      }),
                    ),
                  ),
                ),
                IconButton(
                  onPressed: _addBill,
                  icon: Icon(Icons.add_rounded,
                      size: 22, color: colorScheme.primary),
                  tooltip: 'Add New Invoice',
                  style: ButtonStyle(
                    padding:
                        WidgetStateProperty.all(const EdgeInsets.all(8)),
                    overlayColor:
                        WidgetStateProperty.resolveWith((states) {
                      if (states.contains(WidgetState.hovered)) {
                        return colorScheme.primary
                            .withValues(alpha: 0.1);
                      }
                      return null;
                    }),
                  ),
                ),
              ],
            ),
          ),

          // -- Tab Content --
          Expanded(
            child: TabBarView(
              controller: _tabController,
              physics: const NeverScrollableScrollPhysics(),
              children: List.generate(_bills.length, (index) {
                return _BillTabContent(
                  bill: _bills[index],
                  clients: _clients,
                  services: _services,
                  onSave: () => _saveBill(_bills[index]),
                  onPickDate: () => _pickDate(_bills[index]),
                  onStateChanged: () => setState(() {}),
                  onClientChanged: () {
                    setState(() => _updateClientOutstanding(_bills[index]));
                  },
                  onAddItem: () {
                    final items = _bills[index].items;
                    if (items.isNotEmpty && items.last.nameCtrl.text.trim().isEmpty) {
                      ToastService.show('Please select the last item name', type: ToastType.error);
                      return;
                    }
                    setState(() {
                      _bills[index].items.add(_BillItemRow());
                    });
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      final ctrl = _bills[index].itemsScrollCtrl;
                      if (ctrl.hasClients) {
                        ctrl.animateTo(
                          ctrl.position.maxScrollExtent,
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeOut,
                        );
                      }
                    });
                  },
                  onPrint: () async {
                    final bill = _bills[index];
                    if (bill.existingInvoiceId == null) {
                      ToastService.show('Save the invoice before printing', type: ToastType.error);
                      return;
                    }
                    final invoice = await (AppDatabase.instance.select(AppDatabase.instance.invoices)
                          ..where((t) => t.id.equals(bill.existingInvoiceId!)))
                        .getSingleOrNull();
                    if (invoice == null) return;
                    final client = bill.cashLedger
                        ? CashLedger.placeholderClient()
                        : _clients.firstWhere(
                            (c) => c.id == bill.selectedClientId,
                            orElse: () => throw Exception('Client not found'),
                          );
                    if (!context.mounted) return;
                    showDialog(
                      context: context,
                      barrierDismissible: false,
                      builder: (_) => const Center(child: CircularProgressIndicator()),
                    );
                    try {
                      final bytes = await generateInvoicePdf(invoice: invoice, client: client);
                      if (!context.mounted) return;
                      Navigator.of(context).pop();
                      final invoiceNumber = invoice.invoiceNumber ?? 'Draft';
                      final sanitizedFileName = '${(client.name ?? 'Unknown')} ($invoiceNumber).pdf'
                          .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
                      showDialog(
                        context: context,
                        builder: (_) => PdfViewerWidget(
                          pdfBytes: bytes,
                          title: 'Invoice Preview - $invoiceNumber',
                          isInvoice: true,
                          downloadFileName: sanitizedFileName,
                          onDigitalSign: invoiceDigitalSignAction(
                            invoice: invoice,
                            client: client,
                          ),
                        ),
                      );
                    } catch (e) {
                      if (context.mounted) Navigator.of(context).pop();
                      ToastService.show('Error generating invoice PDF: $e', type: ToastType.error);
                    }
                  },
                  onWhatsApp: () async {
                    final bill = _bills[index];
                    if (bill.existingInvoiceId == null) {
                      ToastService.show('Save the invoice before sending', type: ToastType.error);
                      return;
                    }
                    final invoice = await (AppDatabase.instance.select(AppDatabase.instance.invoices)
                          ..where((t) => t.id.equals(bill.existingInvoiceId!)))
                        .getSingleOrNull();
                    if (invoice == null || !mounted) return;
                    final client = bill.cashLedger
                        ? CashLedger.placeholderClient()
                        : _clients.where((c) => c.id == bill.selectedClientId).firstOrNull;
                    Uint8List? pdfBytes;
                    if (client != null) {
                      try { pdfBytes = await generateInvoicePdf(invoice: invoice, client: client); } catch (_) {}
                    }
                    if (!context.mounted) return;
                    await SendViaWhatsAppComp.show(
                      context: context,
                      client: client,
                      invoiceNumber: bill.invoiceNumberCtrl.text.isNotEmpty ? bill.invoiceNumberCtrl.text : null,
                      amount: NumberFormat('#,##0.00').format(bill.grandTotal),
                      pdfBytes: pdfBytes,
                    );
                  },
                  onEmail: () async {
                    final bill = _bills[index];
                    if (bill.existingInvoiceId == null) {
                      ToastService.show('Save the invoice before sending email', type: ToastType.error);
                      return;
                    }
                    final invoice = await (AppDatabase.instance.select(AppDatabase.instance.invoices)
                          ..where((t) => t.id.equals(bill.existingInvoiceId!)))
                        .getSingleOrNull();
                    if (invoice == null || !mounted) return;
                    final client = bill.cashLedger
                        ? CashLedger.placeholderClient()
                        : _clients.firstWhere(
                            (c) => c.id == bill.selectedClientId,
                            orElse: () => throw Exception('Client not found'),
                          );
                    Uint8List? pdfBytes;
                    try { pdfBytes = await generateInvoicePdf(invoice: invoice, client: client); } catch (_) {}
                    if (!context.mounted) return;
                    await SendViaEmailComp.show(
                      context: context,
                      client: client,
                      invoiceNumber: bill.invoiceNumberCtrl.text.isNotEmpty ? bill.invoiceNumberCtrl.text : null,
                      amount: NumberFormat('#,##0.00').format(bill.grandTotal),
                      pdfBytes: pdfBytes,
                      signPdf: invoiceDigitalSignAction(
                        invoice: invoice,
                        client: client,
                      ),
                    );
                  },
                  onModify: () {
                    setState(() => _bills[index].isModifyMode = true);
                    _notifyEditableChanged();
                  },
                  onDelete: () => _deleteBill(_bills[index]),
                  showModify: _canModify,
                  showDelete: _canDelete,
                  isPendingApproval: _bills[index].existingInvoiceId != null &&
                      _pendingApprovalIds.contains(_bills[index].existingInvoiceId!),
                  canCreateService: _canCreateService,
                );
              }),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Tab content widget
// ---------------------------------------------------------------------------

class _BillTabContent extends StatelessWidget {
  final _BillData bill;
  final List<Client> clients;
  final List<Service> services;
  final VoidCallback onSave;
  final VoidCallback onPickDate;
  final VoidCallback onStateChanged;
  final VoidCallback onClientChanged;
  final VoidCallback onAddItem;
  final VoidCallback onPrint;
  final VoidCallback onEmail;
  final VoidCallback onWhatsApp;
  final VoidCallback onModify;
  final VoidCallback onDelete;
  final bool showModify;
  final bool showDelete;
  final bool isPendingApproval;
  final bool canCreateService;

  const _BillTabContent({
    required this.bill,
    required this.clients,
    required this.services,
    required this.onSave,
    required this.onPickDate,
    required this.onStateChanged,
    required this.onClientChanged,
    required this.onAddItem,
    required this.onPrint,
    required this.onEmail,
    required this.onWhatsApp,
    required this.onModify,
    required this.onDelete,
    this.showModify = true,
    this.showDelete = true,
    this.isPendingApproval = false,
    this.canCreateService = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    final clientList = clients.where((c) => c.id == bill.selectedClientId).toList();
    final selectedClient = clientList.isNotEmpty ? clientList.first : null;
    final IconData? clientIcon = selectedClient != null
        ? (selectedClient.clientSource == 'Referred'
            ? Icons.handshake_outlined
            : selectedClient.org == true
                ? Icons.business_rounded
                : Icons.person_rounded)
        : null;

    // GST fields are only shown when the firm has a GST number configured
    // (firms.gst_number is set and not empty).
    final bool gstEnabled =
        Globals.firmDetails?.gstNumber?.trim().isNotEmpty == true;

    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // -- Header: client, sale type, invoice number, invoice date --
          _buildSectionContainer(
            colorScheme: colorScheme,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Client Picker
                  Expanded(
                    flex: 3,
                    child: _disabledOverlay(
                      isEditable: bill.isEditable,
                      child: CustomTextField(
                        controller: bill.clientNameCtrl,
                        hintText: 'Select Client',
                        title: 'Client',
                        isRequired: true,
                        readOnly: true,
                        showLeadingIcon: clientIcon != null || bill.cashLedger,
                        leadingIcon:
                            bill.cashLedger ? Icons.payments_rounded : clientIcon,
                        onTap: bill.isEditable
                            ? () async {
                                final selectedId = await ClientPickerDialog.show(
                                  context: context,
                                  selectedClientId: bill.selectedClientId,
                                  allowCashLedger: true,
                                  cashLedgerSelected: bill.cashLedger,
                                );
                                if (selectedId != null) {
                                  if (selectedId == CashLedger.pickerId) {
                                    bill.selectCashLedger();
                                  } else {
                                    bill.cashLedger = false;
                                    bill.selectedClientId = selectedId;
                                  }
                                  onStateChanged();
                                  onClientChanged();
                                }
                              }
                            : null,
                        showTrailingIcon: true,
                        trailingIcon: Icons.arrow_drop_down_rounded,
                        fillColor: colorScheme.primary.withValues(alpha: 0.05),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  // Sale Type
                  Expanded(
                    flex: 2,
                    child: _disabledOverlay(
                      isEditable: bill.isEditable && !bill.cashLedger,
                      toastMessage: bill.cashLedger
                          ? 'Cash Ledger bills are always Cash sales.'
                          : null,
                      child: CustomDropdown<String>(
                        value: bill.saleType,
                        title: 'Sale Type',
                        items: const [
                          DropdownMenuItem(
                            value: 'Credit',
                            child: Text('Credit'),
                          ),
                          DropdownMenuItem(
                            value: 'Cash',
                            child: Text('Cash'),
                          ),
                        ],
                        onChanged: (val) {
                          if (val != null) {
                            bill.saleType = val;
                            onStateChanged();
                          }
                        },
                        hintText: 'Select Sale Type',
                        isRequired: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  // Invoice Number
                  Expanded(
                    flex: 2,
                    child: _disabledOverlay(
                      isEditable: bill.isEditable,
                      child: CustomTextField(
                        controller: bill.invoiceNumberCtrl,
                        hintText: 'Auto-generated',
                        title: 'Invoice Number',
                        isRequired: true,
                        readOnly: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  // Date
                  Expanded(
                    flex: 2,
                    child: _disabledOverlay(
                      isEditable: !bill.isGenerated || bill.isModifyMode,
                      toastMessage: 'Invoice date cannot be changed after generation.',
                      child: CustomTextField(
                        controller: bill.dateCtrl,
                        hintText: 'Select Date',
                        title: 'Invoice Date',
                        isRequired: true,
                        readOnly: true,
                        onTap: (bill.isGenerated && !bill.isModifyMode)
                            ? () => ToastService.show('Invoice date cannot be changed after generation.', type: ToastType.error)
                            : onPickDate,
                        showTrailingIcon: true,
                        trailingIcon: Icons.calendar_today_rounded,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // -- Two floating containers: details (left), items + summary (right) --
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final leftWidth = constraints.maxWidth >= 1250 ? 480.0 : 400.0;
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Left: case tag, subject, reference cards
                    SizedBox(
                      width: leftWidth,
                      child: _buildSectionContainer(
                        colorScheme: colorScheme,
                        child: _buildDetailsPanel(
                          context,
                          colorScheme,
                          textTheme,
                        ),
                      ),
                    ),
                    const SizedBox(width: 16),
                    // Right: items table and the summary
                    Expanded(
                      child: _buildSectionContainer(
                        colorScheme: colorScheme,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 20),
                              child: _buildSectionTitle(
                                  'Items', colorScheme, textTheme),
                            ),
                            const SizedBox(height: 4),
            // -- Items Table (expanded, scrollable) --
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: _buildTableHeader(colorScheme, textTheme,
                  showGst: gstEnabled),
            ),
            Divider(
                height: 2,
                color: colorScheme.outline.withValues(alpha: 1)),
            const SizedBox(height: 10),
            Expanded(
              child: _disabledOverlay(
                isEditable: bill.isEditable,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: ListView.builder(
                  controller: bill.itemsScrollCtrl,
                  itemCount: bill.items.length + 1,
                  itemBuilder: (context, i) {
                    if (i < bill.items.length) {
                      return _buildItemRow(context, i, bill.items[i],
                          colorScheme, textTheme,
                          showGst: gstEnabled);
                    }
                    // Add button row aligned to left
                    if (!bill.isEditable) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          TextButton.icon(
                            onPressed: onAddItem,
                            icon: const Icon(Icons.add_rounded, size: 18),
                            label: const Text('Add More'),
                            style: TextButton.styleFrom(
                              foregroundColor: colorScheme.primary,
                              backgroundColor:
                                  colorScheme.primary.withValues(alpha: 0.08),
                              side: BorderSide(
                                color: colorScheme.primary.withValues(alpha: 0.3),
                              ),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 6),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
                ),
              ),
            ),

            // -- Divider --
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Divider(
                height: 2,
                color: colorScheme.outline.withValues(alpha: 1),
              ),
            ),

            // -- Summary (stuck at bottom) --
            Padding(
              padding: const EdgeInsets.only(top: 16, left: 20, right: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [

                  // Totals
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // TDS controls
                      _disabledOverlay(
                        isEditable: bill.isEditable,
                        child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                'Apply TDS',
                                style: textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w600),
                              ),
                              const SizedBox(width: 8),
                              CupertinoSwitch(
                                value: bill.tdsEnabled,
                                onChanged: (val) {
                                  bill.tdsEnabled = val;
                                  onStateChanged();
                                },
                                activeTrackColor: colorScheme.tertiary,
                              ),
                            ],
                          ),
                          if (bill.tdsEnabled) ...[
                            const SizedBox(height: 12),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              
                              children: [
                                SizedBox(
                                  width: 120,
                                  child: CustomTextField(
                                    controller: bill.tdsPercentageCtrl,
                                    hintText: 'TDS Percentage',
                                    title: 'TDS Percentage',
                                    isOnlyNumber: true,
                                    onChanged: (_) => onStateChanged(),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  '%',
                                  style: textTheme.bodyMedium?.copyWith(
                                      fontWeight: FontWeight.w600),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                      ),
                      // Amounts
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: colorScheme.primary.withValues(alpha: 0.04),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: colorScheme.outline.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          
                          children: [
                            _buildTotalRow(
                                'Sub Total :', bill.subTotal, colorScheme, textTheme),
                            _buildTotalRow('Discount :', -bill.totalDiscount,
                                colorScheme, textTheme,
                                isNegative: true),
                            if (gstEnabled)
                              _buildTotalRow(
                                'GST :',
                                bill.totalGst,
                                colorScheme,
                                textTheme,
                              ),
                            if (bill.tdsEnabled)
                              _buildTotalRow(
                                'TDS (${bill.tdsPercentage.toStringAsFixed(0)}%) :',
                                -bill.tdsAmount,
                                colorScheme,
                                textTheme,
                                isNegative: true,
                              ),
                            const SizedBox(height: 10),
                            Container(
                              width: 300,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 8),
                              decoration: BoxDecoration(
                                color: colorScheme.primary.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.max,
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    'Grand Total :',
                                    style: textTheme.bodyMedium?.copyWith(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 15,
                                    ),
                                  ),
                                  const SizedBox(width: 24),
                                  Text(
                                    '₹${NumberFormat('#,##0.00').format(bill.grandTotal)}',
                                    style: textTheme.bodyMedium?.copyWith(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 15,
                                      color: colorScheme.primary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 16),
                ],
              ),
            ),

                          ],
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 16),

            // Action Buttons
            Padding(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (bill.isGenerated && !bill.isModifyMode) ...[
                        _buildActionButton(
                          label: 'Print',
                          icon: Icons.print_rounded,
                          colorScheme: colorScheme,
                          onPressed: () {
                            if (!Globals.checkInternetWithToast()) return;
                            onPrint();
                          },
                        ),
                        const SizedBox(width: 12),
                        _buildActionButton(
                          label: 'Send via Email',
                          icon: Icons.email_rounded,
                          colorScheme: colorScheme,
                          onPressed: () {
                            if (!Globals.checkInternetWithToast()) return;
                            onEmail();
                          },
                        ),
                        if (SendViaWhatsAppComp.isSupported) ...[
                          const SizedBox(width: 12),
                          _buildActionButton(
                            label: 'WhatsApp',
                            icon: kWhatsAppIcon,
                            colorScheme: colorScheme,
                            onPressed: onWhatsApp,
                          ),
                        ],
                        if (showModify) ...[
                          const SizedBox(width: 12),
                          _buildActionButton(
                            label: 'Modify',
                            icon: Icons.edit_rounded,
                            colorScheme: colorScheme,
                            onPressed: () {
                              if (!Globals.checkInternetWithToast()) return;
                              if (isPendingApproval) {
                                ToastService.show(
                                  'Editing is restricted for this invoice due to a pending approval request.',
                                  type: ToastType.error,
                                );
                              } else {
                                onModify();
                              }
                            },
                            isEnabled: !isPendingApproval,
                          ),
                        ],
                         if (showDelete && bill.existingInvoiceId != null) ...[
                          const SizedBox(width: 12),
                          _buildActionButton(
                            label: 'Delete',
                            icon: Icons.delete_outline_rounded,
                            colorScheme: colorScheme,
                            onPressed: () {
                              if (!Globals.checkInternetWithToast()) return;
                              if (isPendingApproval) {
                                ToastService.show(
                                  'Deletion is restricted for this invoice due to a pending approval request.',
                                  type: ToastType.error,
                                );
                              } else {
                                onDelete();
                              }
                            },
                            isDestructive: true,
                            isEnabled: !isPendingApproval,
                          ),
                        ],
                      ],
                      if (!bill.isGenerated || bill.isModifyMode)
                        _buildActionButton(
                          label: bill.isModifyMode ? 'Save & Update Bill' : 'Save & Generate Bill',
                          icon: Icons.save_rounded,
                          colorScheme: colorScheme,
                          onPressed: onSave,
                          isLoading: bill.isSaving,
                        ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// Left container: optional case tag, subject and the reference cards.
  Widget _buildDetailsPanel(
    BuildContext context,
    ColorScheme colorScheme,
    TextTheme textTheme,
  ) {
    final fill = colorScheme.primary.withValues(alpha: 0.05);
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _buildSectionTitle('Bill Details', colorScheme, textTheme),
              const Spacer(),
                if (bill.selectedClientId != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: bill.clientOutstanding < 0
                          ? colorScheme.error.withValues(alpha: 0.08)
                          : Colors.green.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: bill.clientOutstanding < 0
                            ? colorScheme.error.withValues(alpha: 0.3)
                            : Colors.green.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          bill.clientOutstanding >= 0
                              ? Icons.arrow_downward_rounded
                              : Icons.arrow_upward_rounded,
                          size: 16,
                          color: bill.clientOutstanding >= 0
                              ? Colors.green
                              : colorScheme.error,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '₹${NumberFormat('#,##0.00').format(bill.clientOutstanding.abs())}',
                          style: textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: bill.clientOutstanding < 0
                                ? colorScheme.error
                                : Colors.green,
                          ),
                        ),
                      ],
                    ),
                  ),
            ],
          ),
          const SizedBox(height: 16),
          _disabledOverlay(
            isEditable: bill.isEditable,
            child: InvoiceCaseTagField(
              caseId: bill.caseId,
              fillColor: fill,
              onChanged: (id) {
                bill.caseId = id;
                onStateChanged();
              },
            ),
          ),
          const SizedBox(height: 12),
          _disabledOverlay(
            isEditable: bill.isEditable,
            child: InvoiceSubjectField(
              controllers: bill.reference,
              fillColor: fill,
            ),
          ),
          const SizedBox(height: 20),
          _disabledOverlay(
            isEditable: bill.isEditable,
            child: InvoiceReferenceCardsEditor(
              controllers: bill.reference,
              fillColor: fill,
              onChanged: onStateChanged,
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  // -- Helpers --------------------------------------------------------------

  /// Fills [item] with [service] (name, rate, GST, HSN).
  void _applyService(_BillItemRow item, Service service) {
    item.nameCtrl.text = service.serviceName ?? '';
    item.typedText = item.nameCtrl.text;
    item.selectedServiceId = service.id;
    item.gstPercentage = service.gst ?? 0;
    item.hsnCode = '998212';
    if (service.amount != null) {
      item.rateCtrl.text = _formatNumberString(service.amount.toString());
    }
    onStateChanged();
    item.nameFocusNode.unfocus();
  }

  /// Picks [service] for [item]. If another row already has the same
  /// service, asks before adding it a second time.
  Future<void> _selectService(
      BuildContext context, _BillItemRow item, Service service) async {
    final name = (service.serviceName ?? '').trim().toLowerCase();
    final alreadyAdded = bill.items.any((row) =>
        row != item &&
        (row.selectedServiceId != null
            ? row.selectedServiceId == service.id
            : name.isNotEmpty &&
                row.nameCtrl.text.trim().toLowerCase() == name));

    if (alreadyAdded) {
      item.nameFocusNode.unfocus();
      final confirmed = await ConfirmationDialog.show(
        context: context,
        title: 'Service Already Added',
        message:
            '"${service.serviceName ?? 'This service'}" is already added to this invoice. Do you want to add it again?',
        confirmText: 'Add Again',
        icon: Icons.playlist_add_rounded,
        onConfirm: () {},
      );
      if (confirmed != true) {
        // The autocomplete already wrote the service name into the field;
        // put back what the row had before.
        final previous = item.selectedServiceId == null
            ? null
            : services
                .where((s) => s.id == item.selectedServiceId)
                .firstOrNull;
        item.nameCtrl.text = previous?.serviceName ?? item.typedText;
        onStateChanged();
        return;
      }
    }
    _applyService(item, service);
  }

  void _scrollToHighlightedIndex(_BillItemRow item, int index) {
    if (!item.scrollController.hasClients) return;
    const double itemHeight = 55.0; // Approximate height of each service list item including divider
    final double targetOffset = index * itemHeight;
    final double viewportHeight = 400.0; // maxHeight of container
    final double currentOffset = item.scrollController.offset;

    if (targetOffset < currentOffset) {
      item.scrollController.animateTo(
        targetOffset,
        duration: const Duration(milliseconds: 100),
        curve: Curves.easeInOut,
      );
    } else if (targetOffset + itemHeight > currentOffset + viewportHeight) {
      item.scrollController.animateTo(
        targetOffset + itemHeight - viewportHeight,
        duration: const Duration(milliseconds: 100),
        curve: Curves.easeInOut,
      );
    }
  }

  Widget _disabledOverlay({required Widget child, required bool isEditable, String? toastMessage}) {
    if (isEditable) return child;
    return Stack(
      children: [
        AbsorbPointer(child: Opacity(opacity: 0.6, child: child)),
        Positioned.fill(
          child: GestureDetector(
            onTap: () => ToastService.show(
              toastMessage ?? 'Bill is already generated. Click Modify to edit.',
              type: ToastType.error,
            ),
            behavior: HitTestBehavior.translucent,
          ),
        ),
      ],
    );
  }

  Widget _buildSectionContainer({
    required ColorScheme colorScheme,
    required Widget child,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 20),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: colorScheme.outline.withValues(alpha: 0.5),
        ),
      ),
      child: child,
    );
  }

  Widget _buildSectionTitle(
      String title, ColorScheme colorScheme, TextTheme textTheme) {
    return Text(
      title,
      style: textTheme.labelSmall?.copyWith(
        fontWeight: FontWeight.bold,
        color: colorScheme.onSurface.withValues(alpha: 0.5),
        letterSpacing: 1.2,
      ),
    );
  }

  Widget _buildTableHeader(ColorScheme colorScheme, TextTheme textTheme,
      {bool showGst = true}) {
    final headerStyle = textTheme.labelSmall?.copyWith(
      fontWeight: FontWeight.bold,
      color: colorScheme.onSurface.withValues(alpha: 0.6),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Expanded(
              flex: 1,
              child: Text('#', textAlign: TextAlign.center, style: headerStyle)),
          Expanded(
              flex: 4,
              child: Text('Item Name', style: headerStyle)),
          Expanded(
              flex: 1,
              child: Text('Qty', textAlign: TextAlign.center, style: headerStyle)),
          Expanded(
              flex: 2,
              child: Text('Rate', textAlign: TextAlign.center, style: headerStyle)),
          Expanded(
              flex: 2,
              child: Text('Discount (%)', textAlign: TextAlign.center, style: headerStyle)),
          if (showGst)
            Expanded(
                flex: 2,
                child: Text('GST', textAlign: TextAlign.center, style: headerStyle)),
          Expanded(
              flex: 2,
              child: Text('Total', textAlign: TextAlign.center, style: headerStyle)),
          Expanded(
              flex: 1, child: SizedBox()), // action column
        ],
      ),
    );
  }

  Widget _buildItemRow(BuildContext context, int index, _BillItemRow item,
      ColorScheme colorScheme, TextTheme textTheme,
      {bool showGst = true}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          // Index
          Expanded(
            flex: 1,
            child: Text(
              '${index + 1}',
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.5),
              ),
            ),
          ),
          // Item Name
          Expanded(
            flex: 4,
            child: RawAutocomplete<Service>(
              key: ValueKey('autocomplete_${item.id}_${services.length}'),
              focusNode: item.nameFocusNode,
              textEditingController: item.nameCtrl,
              optionsBuilder: (TextEditingValue textEditingValue) {
                // Services already on the bill stay in the list; picking one
                // again asks for confirmation (see _selectService).
                final queryText = textEditingValue.text.trim().toLowerCase();
                if (queryText.isEmpty) {
                  return services;
                }
                return services.where((s) =>
                    s.serviceName?.toLowerCase().contains(queryText) ?? false);
              },
              displayStringForOption: (Service option) => option.serviceName ?? '',
              fieldViewBuilder: (context, controller, fieldFocusNode, onFieldSubmitted) {
                fieldFocusNode.onKeyEvent = (node, event) {
                  if (event is! KeyDownEvent) return KeyEventResult.ignored;

                  final queryText = controller.text.trim().toLowerCase();
                  final filteredOptions = queryText.isEmpty
                      ? services.toList()
                      : services.where((s) => s.serviceName?.toLowerCase().contains(queryText) ?? false).toList();

                  if (filteredOptions.isEmpty) return KeyEventResult.ignored;

                  // Safety clamp
                  if (item.highlightedIndex.value >= filteredOptions.length) {
                    item.highlightedIndex.value = 0;
                  }

                  if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                    if (item.highlightedIndex.value < filteredOptions.length - 1) {
                      item.highlightedIndex.value++;
                      _scrollToHighlightedIndex(item, item.highlightedIndex.value);
                    }
                    return KeyEventResult.handled;
                  }
                  if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                    if (item.highlightedIndex.value > 0) {
                      item.highlightedIndex.value--;
                      _scrollToHighlightedIndex(item, item.highlightedIndex.value);
                    }
                    return KeyEventResult.handled;
                  }
                  if (event.logicalKey == LogicalKeyboardKey.enter) {
                    if (item.highlightedIndex.value >= 0 && item.highlightedIndex.value < filteredOptions.length) {
                      final selectedOption = filteredOptions[item.highlightedIndex.value];
                      item.onSelectedCallback?.call(selectedOption);
                      return KeyEventResult.handled;
                    }
                  }
                  if (event.logicalKey == LogicalKeyboardKey.escape) {
                    fieldFocusNode.unfocus();
                    return KeyEventResult.handled;
                  }

                  return KeyEventResult.ignored;
                };

                return LayoutBuilder(
                  builder: (context, constraints) {
                    item.width = constraints.maxWidth;
                    return CustomTextField(
                      controller: controller,
                      focusNode: fieldFocusNode,
                      hintText: 'Item name',
                      fillColor: colorScheme.primary.withValues(alpha: 0.05),
                      onChanged: (val) {
                        item.typedText = val;
                        item.selectedServiceId = null;
                        item.gstPercentage = 0;
                        item.hsnCode = '';
                        item.highlightedIndex.value = 0; // Reset index when query changes
                        onStateChanged();
                      },
                    );
                  },
                );
              },
              optionsViewBuilder: (context, onSelected, options) {
                item.onSelectedCallback = onSelected;
                return Align(
                  alignment: Alignment.topLeft,
                  child: Material(
                    elevation: 4.0,
                    borderRadius: BorderRadius.circular(12),
                    clipBehavior: Clip.antiAlias,
                    child: Container(
                      width: item.width,
                      constraints: const BoxConstraints(maxHeight: 400),
                      decoration: BoxDecoration(
                        color: colorScheme.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: colorScheme.outline.withValues(alpha: 0.8),
                          width: 1,
                        ),
                      ),
                      child: ValueListenableBuilder<int>(
                        valueListenable: item.highlightedIndex,
                        builder: (context, highlightedIdx, child) {
                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (canCreateService) ...[
                                MouseRegion(
                                  cursor: SystemMouseCursors.click,
                                  child: InkWell(
                                  mouseCursor: SystemMouseCursors.click,
                                  onTap: () {
                                    showGeneralDialog(
                                      context: context,
                                      barrierDismissible: true,
                                      barrierLabel: 'Dismiss',
                                      barrierColor: Colors.black.withValues(alpha: 0.5),
                                      transitionDuration: const Duration(milliseconds: 300),
                                      pageBuilder: (ctx, _, _) => Align(
                                        alignment: Alignment.centerRight,
                                        child: Material(
                                          color: Colors.transparent,
                                          child: SizedBox(
                                            width: 500,
                                            height: double.infinity,
                                            child: AddOrEditService(
                                              onServiceAdded: (created) =>
                                                  _applyService(item, created),
                                              onCreated: () => Navigator.pop(ctx),
                                            ),
                                          ),
                                        ),
                                      ),
                                      transitionBuilder: (ctx, animation, _, child) =>
                                          SlideTransition(
                                        position: Tween<Offset>(
                                          begin: const Offset(1, 0),
                                          end: Offset.zero,
                                        ).animate(CurvedAnimation(
                                          parent: animation,
                                          curve: Curves.easeInOutCubic,
                                        )),
                                        child: child,
                                      ),
                                    );
                                  },
                                  child: Container(
                                    width: item.width,
                                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                                    child: Row(
                                      children: [
                                        Icon(Icons.add_rounded, size: 18, color: colorScheme.primary),
                                        const SizedBox(width: 8),
                                        Text(
                                          'Add New Service',
                                          style: textTheme.bodyMedium?.copyWith(
                                            color: colorScheme.primary,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                ),
                                Divider(height: 1, thickness: 1, color: colorScheme.outline.withValues(alpha: 0.6)),
                              ],
                              Flexible(
                                child: ListView.separated(
                                  controller: item.scrollController,
                                  padding: EdgeInsets.zero,
                                  shrinkWrap: true,
                                  itemCount: options.length,
                                  separatorBuilder: (context, index) => Divider(
                                    height: 1,
                                    thickness: 1,
                                    color: colorScheme.outline.withValues(alpha: 0.6),
                                  ),
                                  itemBuilder: (BuildContext context, int index) {
                                    final Service option = options.elementAt(index);
                                    final isSelected = highlightedIdx == index;
                                    return InkWell(
                                      onTap: () => onSelected(option),
                                      child: Container(
                                        width: item.width,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 16,
                                          vertical: 12,
                                        ),
                                        decoration: BoxDecoration(
                                          color: isSelected ? colorScheme.tertiaryContainer : null,
                                        ),
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              option.serviceName ?? '',
                                              style: textTheme.bodyMedium?.copyWith(height: 1.3),
                                            ),
                                            if (option.amount != null) ...[
                                              const SizedBox(height: 4),
                                              Text(
                                                '₹${NumberFormat('#,##0.00').format(option.amount)}',
                                                style: textTheme.bodySmall?.copyWith(
                                                  color: colorScheme.primary,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                );
              },
              onSelected: (Service selection) =>
                  _selectService(context, item, selection),
            ),
          ),
          const SizedBox(width: 8),
          // Qty
          Expanded(
            flex: 1,
            child: CustomTextField(
              controller: item.qtyCtrl,
              hintText: '0',
              isOnlyNumber: true,
              fillColor: colorScheme.primary.withValues(alpha: 0.05),
              onChanged: (val) {
                final num = int.tryParse(val);
                if (num != null && num < 1) {
                  item.qtyCtrl.text = '1';
                }
                onStateChanged();
              },
              suffix: SizedBox(
                width: 24,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Expanded(
                      child: InkWell(
                        mouseCursor: SystemMouseCursors.click,
                        onTap: () {
                          final currentVal = int.tryParse(item.qtyCtrl.text) ?? 0;
                          item.qtyCtrl.text = (currentVal + 1).toString();
                          onStateChanged();
                        },
                        child: const Icon(
                          Icons.keyboard_arrow_up_rounded,
                          size: 16,
                        ),
                      ),
                    ),
                    Expanded(
                      child: InkWell(
                        mouseCursor: SystemMouseCursors.click,
                        onTap: () {
                          final currentVal = int.tryParse(item.qtyCtrl.text) ?? 0;
                          if (currentVal > 1) {
                            item.qtyCtrl.text = (currentVal - 1).toString();
                            onStateChanged();
                          }
                        },
                        child: const Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 16,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          // Rate
          Expanded(
            flex: 2,
            child: CustomTextField(
              controller: item.rateCtrl,
              hintText: '0',
              isOnlyNumber: true,
              fillColor: colorScheme.primary.withValues(alpha: 0.05),
              onChanged: (_) => onStateChanged(),
            ),
          ),
          const SizedBox(width: 8),
          // Discount
          Expanded(
            flex: 2,
            child: CustomTextField(
              controller: item.discountCtrl,
              hintText: '0',
              isOnlyNumber: true,
              fillColor: colorScheme.primary.withValues(alpha: 0.05),
              onChanged: (val) {
                if (val.isNotEmpty) {
                  final num = double.tryParse(val);
                  if (num != null && num > 100) {
                    item.discountCtrl.text = '100';
                  } else if (num != null && num < 0) {
                    item.discountCtrl.text = '0';
                  }
                }
                onStateChanged();
              },
            ),
          ),
          if (showGst) ...[
            const SizedBox(width: 8),
            // GST — shows only the GST percentage, not the HSN code.
            Expanded(
              flex: 2,
              child: Tooltip(
                message:
                    'GST ${item.gstPercentage}% • Amount: ₹${NumberFormat('#,##0.00').format(item.gstAmount)}',
                child: CustomTextField(
                  controller: TextEditingController(
                    text: '${item.gstPercentage}%',
                  ),
                  hintText: '0%',
                  readOnly: true,
                  fillColor: colorScheme.primary.withValues(alpha: 0.05),
                ),
              ),
            ),
          ],
          const SizedBox(width: 8),
          // Total
          Expanded(
            flex: 2,
            child: CustomTextField(
              controller: TextEditingController(text: '₹${NumberFormat('#,##0.00').format(item.lineTotal)}'),
              hintText: '0',
              readOnly: true,
              fillColor: colorScheme.primary.withValues(alpha: 0.05),
            ),
          ),
          // Delete button
          Expanded(
            flex: 1,
            child: bill.items.length > 1
                ? Center(
                    child: SizedBox(
                      width: 32,
                      height: 32,
                      child: IconButton(
                        onPressed: () {
                          item.dispose();
                          bill.items.removeAt(index);
                          onStateChanged();
                        },
                        icon: Icon(Icons.delete_outline_rounded,
                            size: 18, color: colorScheme.error),
                        tooltip: 'Remove item',
                        padding: EdgeInsets.zero,
                        style: ButtonStyle(
                          shape: WidgetStateProperty.all(
                            const CircleBorder(),
                          ),
                          overlayColor:
                              WidgetStateProperty.resolveWith((states) {
                            if (states.contains(WidgetState.hovered)) {
                              return colorScheme.error.withValues(alpha: 0.1);
                            }
                            return null;
                          }),
                        ),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  Widget _buildTotalRow(String label, double amount, ColorScheme colorScheme,
      TextTheme textTheme,
      {bool isBold = false, bool isNegative = false}) {
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 4, right: 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Text(
            label,
            style: textTheme.bodyMedium?.copyWith(
              fontWeight: isBold ? FontWeight.bold : FontWeight.w500,
            ),
          ),
          const SizedBox(width: 24),
          SizedBox(
            width: 165,
            child: Text(
              '${isNegative ? '-' : ''}₹${NumberFormat('#,##0.00').format(amount.abs())}',
              textAlign: TextAlign.end,
              style: textTheme.bodyMedium?.copyWith(
                fontWeight: isBold ? FontWeight.bold : FontWeight.w500,
                color: isNegative ? colorScheme.error : null,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionButton({
    required String label,
    required IconData icon,
    required ColorScheme colorScheme,
    required VoidCallback onPressed,
    bool isLoading = false,
    bool isOutlined = false,
    bool isDestructive = false,
    bool isEnabled = true,
  }) {
    if (isOutlined) {
      return OutlinedButton.icon(
        onPressed: isLoading ? null : onPressed,
        icon: isLoading
            ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: isEnabled ? colorScheme.primary : colorScheme.outline))
            : Icon(icon, size: 18),
        label: Text(label),
        style: OutlinedButton.styleFrom(
          foregroundColor: isEnabled ? colorScheme.primary : colorScheme.outline,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          side: BorderSide(color: isEnabled ? colorScheme.primary : colorScheme.outline),
        ),
      );
    }
    if (isDestructive) {
      return ElevatedButton.icon(
        onPressed: isLoading ? null : onPressed,
        icon: isLoading
            ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: isEnabled ? colorScheme.onError : colorScheme.onSurface.withValues(alpha: 0.38)))
            : Icon(icon, size: 18),
        label: Text(label),
        style: ElevatedButton.styleFrom(
          backgroundColor: isEnabled ? colorScheme.error : colorScheme.outline.withValues(alpha: 0.12),
          foregroundColor: isEnabled ? colorScheme.onError : colorScheme.onSurface.withValues(alpha: 0.38),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      );
    }
    return ElevatedButton.icon(
      onPressed: isLoading ? null : onPressed,
      icon: isLoading
          ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: isEnabled ? colorScheme.onPrimary : colorScheme.onSurface.withValues(alpha: 0.38)))
          : Icon(icon, size: 18),
      label: Text(label),
      style: ElevatedButton.styleFrom(
        backgroundColor: isEnabled ? colorScheme.primary : colorScheme.outline.withValues(alpha: 0.12),
        foregroundColor: isEnabled ? colorScheme.onPrimary : colorScheme.onSurface.withValues(alpha: 0.38),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
    );
  }
}
