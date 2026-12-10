import 'dart:async';
import 'dart:convert';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/functions/notification_recipients.dart';
import '../../../../services/globals.dart';
import '../Common/cash_ledger.dart';
import '../Common/client_picker_dialog.dart';
import '../Common/invoice_case_tag_field.dart';
import '../Common/invoice_reference_details.dart';
import '../Common/invoice_digital_signature.dart';
import '../Common/send_via_email_comp.dart';
import '../Common/send_via_whatsapp_comp.dart';
import '../../../../Global/widgets/send_whatsapp_dialog.dart' show kWhatsAppGreen, kWhatsAppIcon;
import '../../../Master/Services/Common/add_or_edit_service.dart';
import '../../../../Global/widgets/pdf_viewer.dart';
import '../../../Invoice_Layout/Function/generate_invoice_pdf.dart';
import '../../../Invoice_Layout/Function/invoice_bank_details.dart';
import '../../../Invoice_Layout/Function/invoice_pan_choice.dart';
import '../../../Invoice_Layout/Common/invoice_number_format.dart';
import 'package:flutter/foundation.dart';
import 'package:avdok/services/subscription_guard.dart';

// ---------------------------------------------------------------------------
// Data models (shared with bill_web — kept minimal here)
// ---------------------------------------------------------------------------

class _ItemRow {
  final String id;
  final TextEditingController nameCtrl;
  final TextEditingController qtyCtrl;
  final TextEditingController rateCtrl;
  final TextEditingController discountCtrl;
  final FocusNode nameFocus;
  OverlayEntry? overlayEntry;
  final LayerLink layerLink = LayerLink();
  final GlobalKey fieldKey = GlobalKey();
  String? selectedServiceId;
  int gstPercentage = 0;
  String hsnCode = '';

  _ItemRow()
      : id = const Uuid().v4(),
        nameCtrl = TextEditingController(),
        nameFocus = FocusNode(),
        qtyCtrl = TextEditingController(text: '1'),
        rateCtrl = TextEditingController(),
        discountCtrl = TextEditingController();

  void dispose() {
    overlayEntry?.remove();
    overlayEntry = null;
    nameCtrl.dispose();
    nameFocus.dispose();
    qtyCtrl.dispose();
    rateCtrl.dispose();
    discountCtrl.dispose();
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

String _fmt(String v) {
  final n = double.tryParse(v);
  if (n == null) return v;
  if (n == n.toInt()) return n.toInt().toString();
  String s = n.toString().replaceAll(RegExp(r'0+$'), '');
  if (s.endsWith('.')) s = s.substring(0, s.length - 1);
  return s;
}

// ---------------------------------------------------------------------------
// Widget
// ---------------------------------------------------------------------------

class BillPhoneBottomSheet extends StatefulWidget {
  final Invoice? existingInvoice;
  final bool startInModifyMode;
  final VoidCallback? onSaved;

  const BillPhoneBottomSheet({
    super.key,
    this.existingInvoice,
    this.startInModifyMode = false,
    this.onSaved,
  });

  static Future<void> show({
    required BuildContext context,
    Invoice? existingInvoice,
    bool startInModifyMode = false,
    VoidCallback? onSaved,
  }) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      builder: (_) => BillPhoneBottomSheet(
        existingInvoice: existingInvoice,
        startInModifyMode: startInModifyMode,
        onSaved: onSaved,
      ),
    );
  }

  @override
  State<BillPhoneBottomSheet> createState() => _BillPhoneBottomSheetState();
}

class _BillPhoneBottomSheetState extends State<BillPhoneBottomSheet> {
  // Controllers
  final _invoiceNumberCtrl = TextEditingController();
  final _dateCtrl = TextEditingController();
  final _clientNameCtrl = TextEditingController();
  final _tdsPercentageCtrl = TextEditingController(text: '10');

  /// File number, loan account, sourcing person, phones.
  final _reference = InvoiceReferenceControllers();

  /// Optional case the bill is tagged to.
  String? _caseId;

  DateTime? _invoiceDate;
  String? _selectedClientId;
  String _saleType = 'Credit';

  /// Bill is for the Cash Ledger (no client; [_selectedClientId] stays null).
  bool _cashLedger = false;
  bool _tdsEnabled = false;
  bool _isGenerated = false;
  bool _isModifyMode = false;
  bool _isSaving = false;
  String? _existingInvoiceId;
  double _clientOutstanding = 0;

  List<_ItemRow> _items = [];
  List<Client> _clients = [];
  List<Service> _services = [];
  final _scrollCtrl = ScrollController();

  StreamSubscription? _clientsSub;
  StreamSubscription? _servicesSub;
  StreamSubscription? _invoiceNumSub;
  StreamSubscription<Permission>? _permissionSub;
  Permission? _permission;
  bool _canModify = true;
  bool _canDelete = true;
  bool _canCreateService = false;

  int _nextInvoiceNum = 1;

  /// Invoice number format from Invoice Settings (loaded before the first
  /// number is generated).
  InvoiceNumberFormat _numberFormat = const InvoiceNumberFormat();

  String _formatInvoiceNumber(DateTime d, int n) => _numberFormat.format(d, n);

  bool get _isEditable => !_isGenerated || _isModifyMode;

  /// GST fields and calculation are only shown when the firm has a GST number
  /// configured (firms.gst_number is set and not empty).
  bool get _gstEnabled =>
      Globals.firmDetails?.gstNumber?.trim().isNotEmpty == true;

  double get _subTotal => _items.fold(0.0, (s, i) => s + (i.qty * i.rate));
  double get _totalDiscount => _items.fold(0.0, (s, i) => s + ((i.qty * i.rate) * i.discount / 100));
  double get _afterDiscount => _subTotal - _totalDiscount;
  double get _totalGst => _items.fold(0.0, (sum, item) => sum + item.gstAmount);
  double get _taxableTotal => _afterDiscount + _totalGst;
  double get _tdsPercentage => double.tryParse(_tdsPercentageCtrl.text) ?? 0;
  double get _tdsAmount => _tdsEnabled ? _taxableTotal * _tdsPercentage / 100 : 0;
  double get _grandTotal => (_taxableTotal - _tdsAmount).roundToDouble();

  @override
  void initState() {
    super.initState();
    _setupPermissionStream();
    _init();
  }

  @override
  void dispose() {
    _invoiceNumberCtrl.dispose();
    _dateCtrl.dispose();
    _clientNameCtrl.dispose();
    _tdsPercentageCtrl.dispose();
    _reference.dispose();
    _scrollCtrl.dispose();
    for (final i in _items) { i.dispose(); }
    _clientsSub?.cancel();
    _servicesSub?.cancel();
    _invoiceNumSub?.cancel();
    _permissionSub?.cancel();
    super.dispose();
  }

  void _setupPermissionStream() {
    final user = Globals.userDetails;
    final isAdmin = user?.admin == true || user?.adminAdvocate == true || user?.designationId == null;
    if (isAdmin) return;
    _permissionSub = watchUserPermission('accounts_invoice').listen((perm) {
      if (mounted) setState(() { _permission = perm; _canModify = perm.hasCanUpdate; _canDelete = perm.hasCanDelete; });
    });
  }

  Future<void> _init() async {
    // Load services first
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;
    final svcQ = db.select(db.services)..where((t) => t.rowDeleted.equals(false));
    if (firmId != null) svcQ.where((t) => t.firmId.equals(firmId));
    _services = await svcQ.get();

    // Service creation permission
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

    if (widget.existingInvoice != null) {
      _loadFromInvoice(widget.existingInvoice!);
    } else {
      _numberFormat = await InvoiceNumberFormat.load(Globals.firmDetails?.id);
      await _fetchNextNum();
      _invoiceDate = DateTime.now();
      _dateCtrl.text = DateFormat('dd/MM/yyyy').format(_invoiceDate!);
      _invoiceNumberCtrl.text = _formatInvoiceNumber(_invoiceDate!, _nextInvoiceNum);
      _items = [_ItemRow()];
    }

    _setupStreams();
    if (mounted) setState(() {});
  }

  void _loadFromInvoice(Invoice inv) {
    _existingInvoiceId = inv.id;
    _isGenerated = true;
    _isModifyMode = widget.startInModifyMode;
    _invoiceNumberCtrl.text = inv.invoiceNumber ?? '';
    _saleType = inv.saleType ?? 'Credit';
    _selectedClientId = inv.clientId;
    if (CashLedger.isCashLedgerInvoice(inv)) _selectCashLedger();
    _reference.loadFrom(inv);
    _caseId = inv.caseId;
    _tdsEnabled = inv.tdsPercentage != null;
    if (inv.tdsPercentage != null) _tdsPercentageCtrl.text = inv.tdsPercentage.toString();
    _invoiceDate = inv.invoiceDate != null ? DateTime(inv.invoiceDate!.year, inv.invoiceDate!.month, inv.invoiceDate!.day) : null;
    _dateCtrl.text = _invoiceDate != null ? DateFormat('dd/MM/yyyy').format(_invoiceDate!) : '';

    _items = [];
    if (inv.items != null && inv.items!.isNotEmpty) {
      try {
        final list = jsonDecode(inv.items!) as List;
        for (final item in list) {
          final row = _ItemRow();
          row.selectedServiceId = item['id'];
          final svc = _services.where((s) => s.id == row.selectedServiceId).firstOrNull;
          // GST & HSN are shown from the stored invoice fields (edit/view
          // mode); the service record is only a fallback for older invoices
          // that were saved before GST was stored per item.
          final storedGst = (item['gst'] as num?)?.toInt() ??
              (item['gst_percentage'] as num?)?.toInt();
          final storedHsn = item['hsn'] as String?;
          row.nameCtrl.text = svc?.serviceName ?? item['name'] ?? '';
          row.gstPercentage = storedGst ?? svc?.gst ?? 0;
          row.hsnCode = storedHsn ?? '998212';
          row.qtyCtrl.text = _fmt((item['qty'] ?? 1).toString());
          row.rateCtrl.text = _fmt((item['rate'] ?? 0).toString());
          final qty = (item['qty'] ?? 1).toDouble();
          final rate = (item['rate'] ?? 0).toDouble();
          final total = (item['total'] ?? qty * rate).toDouble();
          if (qty * rate > 0) {
            final disc = (1 - total / (qty * rate)) * 100;
            final rd = double.parse(disc.toStringAsFixed(2));
            row.discountCtrl.text = rd > 0.01 ? _fmt(rd.toString()) : '0';
          }
          _items.add(row);
        }
      } catch (_) {}
    }
    if (_items.isEmpty) _items = [_ItemRow()];
  }

  void _setupStreams() {
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;

    final cQ = db.select(db.clients)..where((t) => t.rowDeleted.equals(false));
    if (firmId != null) cQ.where((t) => t.firmId.equals(firmId));
    _clientsSub = cQ.watch().listen((v) {
      if (mounted) setState(() { _clients = v; _updateOutstanding(); });
    });

    final sQ = db.select(db.services)..where((t) => t.rowDeleted.equals(false));
    if (firmId != null) sQ.where((t) => t.firmId.equals(firmId));
    _servicesSub = sQ.watch().listen((v) { if (mounted) setState(() => _services = v); });

    _setupInvoiceNumberStream();
  }

  void _setupInvoiceNumberStream() {
    _invoiceNumSub?.cancel();
    if (_existingInvoiceId != null) return;
    final q = InvoiceNumberFormat.seriesQuery(
      AppDatabase.instance,
      Globals.firmDetails?.id,
    );
    _invoiceNumSub = q.watch().listen((results) {
      if (!mounted) return;
      final nextNum =
          InvoiceNumberFormat.maxSequence(results.map((r) => r.invoiceNumber)) + 1;
      if (nextNum > _nextInvoiceNum) {
        setState(() {
          _nextInvoiceNum = nextNum;
          if (!_isGenerated) {
            _invoiceNumberCtrl.text = _formatInvoiceNumber(_invoiceDate ?? DateTime.now(), _nextInvoiceNum);
          }
        });
      }
    });
  }

  /// Picks the Cash Ledger: no client, always a Cash sale.
  void _selectCashLedger() {
    _cashLedger = true;
    _selectedClientId = null;
    _saleType = CashLedger.saleType;
    _clientOutstanding = 0;
    _clientNameCtrl.text = CashLedger.name;
  }

  void _updateOutstanding() {
    if (_selectedClientId == null) { _clientOutstanding = 0; return; }
    final c = _clients.where((c) => c.id == _selectedClientId).firstOrNull;
    if (c == null) return;
    _clientOutstanding = double.tryParse(c.balance ?? '0') ?? 0;
    final isReferred = c.clientSource == 'Referred';
    final primary = isReferred ? (c.refFirmName ?? c.name ?? '') : (c.name ?? '');
    final bracket = isReferred ? c.name : null;
    _clientNameCtrl.text = bracket != null ? '$primary ($bracket)' : primary;
  }

  Future<void> _fetchNextNum() async {
    try {
      _nextInvoiceNum = await InvoiceNumberFormat.nextSequence(
        AppDatabase.instance,
        Globals.firmDetails?.id,
      );
    } catch (_) { _nextInvoiceNum = 1; }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _invoiceDate ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked != null && !_isGenerated) {
      await _fetchNextNum();
      if (!mounted) return;
      _setupInvoiceNumberStream();
      setState(() {
        _invoiceDate = DateTime(picked.year, picked.month, picked.day);
        _dateCtrl.text = DateFormat('dd/MM/yyyy').format(_invoiceDate!);
        _invoiceNumberCtrl.text = _formatInvoiceNumber(_invoiceDate!, _nextInvoiceNum);
      });
    }
  }

  bool _hasChanges() {
    if (widget.existingInvoice == null) {
      return _selectedClientId != null ||
          _cashLedger ||
          _items.any((i) => i.nameCtrl.text.isNotEmpty) ||
          _reference.hasAny ||
          _caseId != null ||
          _tdsEnabled;
    }
    return true;
  }

  void _tryClose() {
    if (!_hasChanges()) { Navigator.pop(context); return; }
    ConfirmationDialog.show(
      context: context,
      title: 'Discard Changes?',
      message: 'Are you sure you want to discard changes? All unsaved data will be lost.',
      confirmText: 'Discard',
      isDestructive: true,
      icon: Icons.delete_outline_rounded,
      onConfirm: () => Navigator.pop(context),
    );
  }

  Future<void> _save() async {
    if (_isSaving) return;
    if (_selectedClientId == null && !_cashLedger) { ToastService.show('Please select a client', type: ToastType.error); return; }
    if (_items.every((i) => i.nameCtrl.text.trim().isEmpty)) { ToastService.show('Please add at least one item', type: ToastType.error); return; }
    if (!Globals.checkInternetWithToast()) return;

    final isUpdate = _existingInvoiceId != null;
    // Subscription limit check (only for new invoices)
    if (!isUpdate && !await SubscriptionGuard.ensureCanAddInvoice(date: _invoiceDate)) {
      return;
    }

    final user = Globals.userDetails;
    final isAdmin = user?.admin == true || user?.adminAdvocate == true || user?.designationId == null;
    final canCreate = _permission?.hasCanCreate ?? false;
    final createNeedsApproval = _permission?.hasCreateNeedsApproval ?? false;
    final canUpdate = _permission?.hasCanUpdate ?? false;
    final updateNeedsApproval = _permission?.hasUpdateNeedsApproval ?? false;

    final canDirect = isAdmin || (isUpdate ? (canUpdate && !updateNeedsApproval) : (canCreate && !createNeedsApproval));
    final needsApproval = !isAdmin && (isUpdate ? (canUpdate && updateNeedsApproval) : (canCreate && createNeedsApproval));

    if (!canDirect && !needsApproval) {
      ToastService.show(isUpdate ? 'No permission to edit invoices' : 'No permission to create invoices', type: ToastType.error);
      return;
    }

    // Which bank account does this bill show? Asks the user when the layout is
    // set to "select bank account while creating invoice"; the chosen account
    // is stored on the invoice (frozen copy) in the bank_details column.
    if (!mounted) return;
    final bankChoice = await chooseInvoiceBankDetails(
      context,
      firmId: Globals.firmDetails?.id ?? '',
      invoiceId: _existingInvoiceId,
    );
    if (bankChoice.cancelled || !mounted) return;

    // Show the PAN number on this bill? Only asked when the layout is set to
    // "ask while creating invoice"; the answer is stored in show_pan_number.
    final panChoice = await chooseInvoicePanVisibility(
      context,
      firmId: Globals.firmDetails?.id ?? '',
      invoiceId: _existingInvoiceId,
    );
    if (panChoice.cancelled || !mounted) return;

    setState(() => _isSaving = true);

    final firmId = Globals.firmDetails?.id ?? '';
    final id = isUpdate ? _existingInvoiceId! : const Uuid().v4();
    final dateStr = _invoiceDate != null ? DateFormat('yyyy-MM-dd 00:00:00').format(_invoiceDate!) : null;
    final itemsJson = _items.where((i) => i.nameCtrl.text.trim().isNotEmpty).map((i) {
      final base = {
        'rate': i.rate,
        'qty': i.qty,
        'total': i.lineTotal,
        'gst': i.gstPercentage,
        'gst_amount': i.gstAmount,
        'total_with_gst': i.totalWithGst,
        'hsn': i.hsnCode,
      };
      return i.selectedServiceId != null ? {'id': i.selectedServiceId, ...base} : {'name': i.nameCtrl.text.trim(), ...base};
    }).toList();

    if (needsApproval) {
      final approvalId = const Uuid().v4();
      final newData = {
        'id': id, 'invoice_number': _invoiceNumberCtrl.text.trim(),
        'invoice_date': dateStr, 'client_id': _selectedClientId,
        'items': jsonEncode(itemsJson), 'grand_total': _grandTotal,
        'tds_percentage': _tdsEnabled ? _tdsPercentage.toInt() : null,
        'firm_id': firmId, 'sale_type': _saleType,
        'receipt_amount': _saleType == 'Cash' ? _grandTotal : null,
        if (bankChoice.snapshotJson != null) 'bank_details': bankChoice.snapshotJson,
        if (panChoice.show != null) 'show_pan_number': panChoice.show,
        ..._reference.toPayload(),
        // Only sent when used (or being cleared).
        if (_caseId != null || widget.existingInvoice?.caseId != null)
          'case_id': _caseId,
      };
      final approvalOp = SyncOp(
        tableName: 'global_approval', type: SyncType.insert,
        description: isUpdate ? 'Invoice update approval: ${_invoiceNumberCtrl.text}' : 'Invoice create approval: ${_invoiceNumberCtrl.text}',
        data: {
          'id': approvalId,
          'description': isUpdate ? 'Invoice Update Request: ${_invoiceNumberCtrl.text}' : 'Invoice Create Request: ${_invoiceNumberCtrl.text}',
          'approval_type': isUpdate ? 'Update' : 'Insert',
          'status': 'Pending', 'action_by': user!.id, 'firm_id': firmId,
          'table_name': 'invoice',
          if (isUpdate) 'update_or_delete_row_id': _existingInvoiceId,
          'new_data': jsonEncode(newData),
        },
      );
      final recipientIds = await getApprovalRecipients('accounts_invoice');
      if (!mounted) return;
      final ops = [approvalOp];
      if (recipientIds.isNotEmpty) {
        ops.add(SyncOp(
          tableName: 'notifications', type: SyncType.insert,
          description: 'Approval notification for invoice',
          data: {
            'id': const Uuid().v4(),
            'title': isUpdate ? 'Invoice Update Request' : 'Invoice Create Request',
            'text': '${isUpdate ? 'Update' : 'Create'} request for "${_invoiceNumberCtrl.text}" by ${user.name ?? 'Employee'}.',
            'route_page': 'notifications', 'send_to': jsonEncode(recipientIds),
          },
        ));
      }
      await LocalToCloud.syncData(context: context, ops: ops, popOnSuccess: false);
      if (mounted) {
        setState(() => _isSaving = false);
        ToastService.show(isUpdate ? 'Update request sent for approval' : 'Create request sent for approval');
        Navigator.pop(context);
        widget.onSaved?.call();
      }
      return;
    }

    // Direct save
    try {
      // Pre-sync client if needed
      if (_selectedClientId != null) {
        try {
          final res = await Supabase.instance.client.from('clients').select('id').eq('id', _selectedClientId!).limit(1);
          if ((res as List).isEmpty) {
            final db = AppDatabase.instance;
            final lc = await (db.select(db.clients)..where((c) => c.id.equals(_selectedClientId!))).getSingleOrNull();
            if (lc != null) {
              await Supabase.instance.client.from('clients').upsert({
                'id': lc.id, 'created_at': lc.createdAt.toIso8601String(),
                'name': lc.name, 'email': lc.email, 'firm_id': lc.firmId,
                'row_deleted': lc.rowDeleted,
              });
            }
          }
        } catch (_) {}
      }
      if (!mounted) return;

      await LocalToCloud.syncData(
        context: context,
        ops: [SyncOp(
          tableName: 'invoice',
          type: isUpdate ? SyncType.update : SyncType.insert,
          description: isUpdate ? 'Updated invoice: ${_invoiceNumberCtrl.text}' : 'Created invoice: ${_invoiceNumberCtrl.text}',
          data: {
            'id': id,
            if (!isUpdate) 'created_at': DateTime.now().toIso8601String(),
            if (!isUpdate) 'invoice_number': _invoiceNumberCtrl.text.trim(),
            'invoice_date': dateStr, 'client_id': _selectedClientId,
            'items': jsonEncode(itemsJson), 'grand_total': _grandTotal,
            'tds_percentage': _tdsEnabled ? _tdsPercentage.toInt() : null,
            'firm_id': firmId, 'sale_type': _saleType,
            'receipt_amount': _saleType == 'Cash' ? _grandTotal : null,
            if (bankChoice.snapshotJson != null) 'bank_details': bankChoice.snapshotJson,
            if (panChoice.show != null) 'show_pan_number': panChoice.show,
            ..._reference.toPayload(),
            if (_caseId != null || widget.existingInvoice?.caseId != null)
              'case_id': _caseId,
          },
        )],
        popOnSuccess: false,
        onPop: () async {
          ToastService.show('Invoice saved successfully', type: ToastType.success);
          if (mounted) {
            await _fetchNextNum();
            setState(() { _existingInvoiceId = id; _isGenerated = true; _isModifyMode = false; _isSaving = false; });
            _setupInvoiceNumberStream();
            widget.onSaved?.call();
          }
        },
      );
    } catch (_) {
      if (mounted) { setState(() => _isSaving = false); ToastService.show('Failed to save invoice', type: ToastType.error); }
    }
  }

  Future<void> _delete() async {
    if (_existingInvoiceId == null) return;
    if (!Globals.checkInternetWithToast()) return;
    final confirm = await ConfirmationDialog.show(
      context: context,
      title: 'Delete Invoice',
      message: 'Are you sure you want to delete ${_invoiceNumberCtrl.text}?',
      confirmText: 'Delete', isDestructive: true, icon: Icons.delete_outline_rounded,
      onConfirm: () {},
    );
    if (confirm != true || !mounted) return;

    final permission = await userPermission('accounts_invoice');
    final user = Globals.userDetails;
    final isAdmin = user?.admin == true || user?.adminAdvocate == true || user?.designationId == null;
    final canDelete = permission.hasCanDelete;
    final deleteNeedsApproval = permission.hasDeleteNeedsApproval;

    if (!mounted) return;

    if (isAdmin || (canDelete && !deleteNeedsApproval)) {
      await LocalToCloud.syncData(
        context: context,
        ops: [SyncOp(tableName: 'invoice', type: SyncType.delete, description: 'Deleted invoice: ${_invoiceNumberCtrl.text}', data: {'id': _existingInvoiceId!})],
        popOnSuccess: false,
      );
      if (mounted) { ToastService.show('Invoice deleted successfully'); Navigator.pop(context); widget.onSaved?.call(); }
    } else if (canDelete && deleteNeedsApproval) {
      final approvalId = const Uuid().v4();
      final firmId = Globals.firmDetails?.id ?? '';
      final approvalOp = SyncOp(
        tableName: 'global_approval', type: SyncType.insert,
        description: 'Invoice delete approval: ${_invoiceNumberCtrl.text}',
        data: {
          'id': approvalId, 'description': 'Invoice Delete Request: ${_invoiceNumberCtrl.text}',
          'approval_type': 'Delete', 'status': 'Pending', 'action_by': user!.id,
          'firm_id': firmId, 'table_name': 'invoice', 'update_or_delete_row_id': _existingInvoiceId!,
        },
      );
      final recipientIds = await getApprovalRecipients('accounts_invoice');
      if (!mounted) return;
      final ops = [approvalOp];
      if (recipientIds.isNotEmpty) {
        ops.add(SyncOp(
          tableName: 'notifications', type: SyncType.insert,
          description: 'Approval notification for invoice delete',
          data: {
            'id': const Uuid().v4(), 'title': 'Invoice Delete Request',
            'text': 'Delete request for "${_invoiceNumberCtrl.text}" by ${user.name ?? 'Employee'}.',
            'route_page': 'notifications', 'send_to': jsonEncode(recipientIds),
          },
        ));
      }
      await LocalToCloud.syncData(context: context, ops: ops, popOnSuccess: false);
      if (mounted) { ToastService.show('Delete request sent for approval'); Navigator.pop(context); widget.onSaved?.call(); }
    }
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tt = theme.textTheme;
    final isExisting = widget.existingInvoice != null;
    final title = isExisting ? (_isModifyMode ? 'Modify Invoice' : 'View Invoice') : 'New Invoice';

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) { if (!didPop) _tryClose(); },
      child: GestureDetector(
        onTap: () {
          FocusManager.instance.primaryFocus?.unfocus();
          for (final item in _items) { _hideServiceOverlay(item); }
        },
        behavior: HitTestBehavior.opaque,
        child: SafeArea(
        child: Container(
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
          ),
          child: Column(
            children: [
              // ── Header ──────────────────────────────────────────────────
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: cs.outline.withValues(alpha: 0.6))),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: cs.primary.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(Icons.receipt_long_rounded, color: cs.primary, size: 20),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: Text(title, style: tt.titleMedium?.copyWith(fontWeight: FontWeight.bold))),
                    IconButton(
                      onPressed: _tryClose,
                      icon: const Icon(Icons.close_rounded),
                      tooltip: 'Close',
                    ),
                  ],
                ),
              ),

              // ── Scrollable Body ──────────────────────────────────────────
              Expanded(
                child: SingleChildScrollView(
                  controller: _scrollCtrl,
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // ── Invoice Details Section ──────────────────────────
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          _sectionLabel('Invoice Details', cs, tt),
                          if (_selectedClientId != null)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                color: _clientOutstanding < 0 ? cs.error.withValues(alpha: 0.08) : Colors.green.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: _clientOutstanding < 0 ? cs.error.withValues(alpha: 0.3) : Colors.green.withValues(alpha: 0.3)),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(_clientOutstanding >= 0 ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded,
                                      size: 14, color: _clientOutstanding >= 0 ? Colors.green : cs.error),
                                  const SizedBox(width: 4),
                                  Text('₹${NumberFormat('#,##0.00').format(_clientOutstanding.abs())}',
                                      style: tt.bodySmall?.copyWith(fontWeight: FontWeight.w600,
                                          color: _clientOutstanding < 0 ? cs.error : Colors.green)),
                                ],
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),

                      // Client
                      _disabledWrap(
                        isEditable: _isEditable,
                        child: CustomTextField(
                          controller: _clientNameCtrl,
                          hintText: 'Select Client',
                          title: 'Client',
                          isRequired: true,
                          readOnly: true,
                          showLeadingIcon: _cashLedger,
                          leadingIcon: _cashLedger ? Icons.payments_rounded : null,
                          showTrailingIcon: true,
                          trailingIcon: Icons.arrow_drop_down_rounded,
                          fillColor: cs.primary.withValues(alpha: 0.05),
                          onTap: _isEditable ? () async {
                            final id = await ClientPickerDialog.show(
                              context: context,
                              selectedClientId: _selectedClientId,
                              allowCashLedger: true,
                              cashLedgerSelected: _cashLedger,
                            );
                            if (id == null) return;
                            setState(() {
                              if (id == CashLedger.pickerId) {
                                _selectCashLedger();
                              } else {
                                _cashLedger = false;
                                _selectedClientId = id;
                                _updateOutstanding();
                              }
                            });
                          } : null,
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Sale Type + Invoice Number
                      Row(children: [
                        Expanded(
                          child: _disabledWrap(
                            isEditable: _isEditable && !_cashLedger,
                            toastMsg: _cashLedger
                                ? 'Cash Ledger bills are always Cash sales.'
                                : null,
                            child: CustomDropdown<String>(
                              value: _saleType,
                              title: 'Sale Type',
                              isRequired: true,
                              items: const [
                                DropdownMenuItem(value: 'Credit', child: Text('Credit')),
                                DropdownMenuItem(value: 'Cash', child: Text('Cash')),
                              ],
                              onChanged: (v) { if (v != null) setState(() => _saleType = v); },
                              hintText: 'Sale Type',
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _disabledWrap(
                            isEditable: _isEditable,
                            child: CustomTextField(
                              controller: _invoiceNumberCtrl,
                              hintText: 'Auto-generated',
                              title: 'Invoice No.',
                              isRequired: true,
                              readOnly: true,
                            ),
                          ),
                        ),
                      ]),
                      const SizedBox(height: 12),

                      // Date
                      _disabledWrap(
                        isEditable: !_isGenerated,
                        toastMsg: 'Invoice date cannot be changed after generation.',
                        child: CustomTextField(
                          controller: _dateCtrl,
                          hintText: 'Select Date',
                          title: 'Invoice Date',
                          isRequired: true,
                          readOnly: true,
                          showTrailingIcon: true,
                          trailingIcon: Icons.calendar_today_rounded,
                          onTap: _isGenerated ? null : _pickDate,
                        ),
                      ),
                      const SizedBox(height: 24),

                      // ── Bill details: case tag, subject, reference cards ─
                      _sectionLabel('Bill Details', cs, tt),
                      const SizedBox(height: 10),
                      _disabledWrap(
                        isEditable: _isEditable,
                        child: InvoiceCaseTagField(
                          caseId: _caseId,
                          fillColor: cs.primary.withValues(alpha: 0.05),
                          onChanged: (id) => setState(() => _caseId = id),
                        ),
                      ),
                      const SizedBox(height: 12),
                      _disabledWrap(
                        isEditable: _isEditable,
                        child: InvoiceSubjectField(
                          controllers: _reference,
                          fillColor: cs.primary.withValues(alpha: 0.05),
                        ),
                      ),
                      const SizedBox(height: 20),
                      _disabledWrap(
                        isEditable: _isEditable,
                        child: InvoiceReferenceCardsEditor(
                          controllers: _reference,
                          fillColor: cs.primary.withValues(alpha: 0.05),
                        ),
                      ),
                      const SizedBox(height: 24),

                      // ── Items Section ────────────────────────────────────
                      _sectionLabel('Items', cs, tt),
                      const SizedBox(height: 10),

                      // Item cards
                      ..._items.asMap().entries.map((e) => _buildItemCard(e.key, e.value, cs, tt)),

                      // Add More button below last card
                      if (_isEditable)
                        Align(
                          alignment: Alignment.centerRight,
                          child: Padding(
                            padding: const EdgeInsets.only(top: 4, bottom: 8),
                            child: TextButton.icon(
                            onPressed: () {
                              if (_items.isNotEmpty && _items.last.nameCtrl.text.trim().isEmpty) {
                                ToastService.show('Please fill the last item first', type: ToastType.error);
                                return;
                              }
                              setState(() => _items.add(_ItemRow()));
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                if (_scrollCtrl.hasClients) {
                                  _scrollCtrl.animateTo(
                                    _scrollCtrl.position.maxScrollExtent,
                                    duration: const Duration(milliseconds: 300),
                                    curve: Curves.easeOut,
                                  );
                                }
                              });
                            },
                            icon: const Icon(Icons.add_rounded, size: 16),
                            label: const Text('Add More'),
                            style: TextButton.styleFrom(
                              foregroundColor: cs.primary,
                              backgroundColor: cs.primary.withValues(alpha: 0.08),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                                side: BorderSide(color: cs.primary.withValues(alpha: 0.3)),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // ── Sticky Footer ────────────────────────────────────────────
              Container(
                decoration: BoxDecoration(
                  color: cs.surface,
                  border: Border(top: BorderSide(color: cs.outline.withValues(alpha: 0.6))),
                ),
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Summary rows
                    _summaryRow('Sub Total', _subTotal, cs, tt),
                    if (_totalDiscount > 0) _summaryRow('Discount', -_totalDiscount, cs, tt, isNegative: true),
                    if (_gstEnabled) _summaryRow('GST', _totalGst, cs, tt),
                    // TDS toggle row with amount on right
                    const SizedBox(height: 8),
                    _disabledWrap(
                      isEditable: _isEditable,
                      child: Row(
                        children: [
                          Text('TDS', style: tt.bodySmall?.copyWith(fontWeight: FontWeight.w600)),
                          const SizedBox(width: 8),
                          Transform.scale(
                            scale: 0.75,
                            alignment: Alignment.centerLeft,
                            child: CupertinoSwitch(
                              value: _tdsEnabled,
                              onChanged: _isEditable ? (v) => setState(() => _tdsEnabled = v) : null,
                              activeTrackColor: cs.tertiary,
                            ),
                          ),
                          if (_tdsEnabled) ...[
                            const SizedBox(width: 4),
                            SizedBox(
                              width: 56,
                              child: Transform.scale(
                                scale: 0.85,
                                alignment: Alignment.centerLeft,
                                child: CustomTextField(
                                  controller: _tdsPercentageCtrl,
                                  hintText: '10',
                                  isOnlyNumber: true,
                                  onChanged: (_) => setState(() {}),
                                ),
                              ),
                            ),
                            const SizedBox(width: 2),
                            Text('%', style: tt.bodySmall?.copyWith(fontWeight: FontWeight.w600)),
                          ],
                          const Spacer(),
                          if (_tdsEnabled)
                            Text('-₹${NumberFormat('#,##0.00').format(_tdsAmount)}',
                                style: tt.bodySmall?.copyWith(color: cs.error, fontWeight: FontWeight.w500)),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    // Grand Total
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: cs.primary.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('Grand Total', style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.bold)),
                          Text('₹${NumberFormat('#,##0.00').format(_grandTotal)}',
                              style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.bold, color: cs.primary)),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Action buttons
                    if (_isGenerated && !_isModifyMode) ...[
                      Row(children: [
                        Expanded(child: _actionBtn(label: 'Print', icon: Icons.print_rounded, cs: cs,
                            onPressed: () async {
                              if (_existingInvoiceId == null) return;
                              final client = _cashLedger
                                  ? CashLedger.placeholderClient()
                                  : _clients.where((c) => c.id == _selectedClientId).firstOrNull;
                              if (client == null) { ToastService.show('Client not found', type: ToastType.error); return; }
                              final ctx = context;
                              final invoice = await (AppDatabase.instance.select(AppDatabase.instance.invoices)
                                    ..where((t) => t.id.equals(_existingInvoiceId!)))
                                  .getSingleOrNull();
                              if (invoice == null || !mounted) return;
                              // ignore: use_build_context_synchronously
                              showDialog(context: ctx, barrierDismissible: false,
                                  builder: (_) => const Center(child: CircularProgressIndicator()));
                              try {
                                final bytes = await generateInvoicePdf(invoice: invoice, client: client);
                                if (!mounted) return;
                                // ignore: use_build_context_synchronously
                                Navigator.of(ctx).pop();
                                final fileName = '${client.name ?? 'Unknown'} (${invoice.invoiceNumber ?? 'Draft'}).pdf'
                                    .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
                                // ignore: use_build_context_synchronously
                                showDialog(context: ctx, builder: (_) => PdfViewerWidget(
                                  pdfBytes: bytes,
                                  title: 'Invoice Preview - ${invoice.invoiceNumber ?? 'Draft'}',
                                  isInvoice: true,
                                  downloadFileName: fileName,
                                  onDigitalSign: invoiceDigitalSignAction(invoice: invoice, client: client),
                                ));
                              } catch (e) {
                                // ignore: use_build_context_synchronously
                                if (mounted) Navigator.of(ctx).pop();
                                ToastService.show('Error generating PDF: $e', type: ToastType.error);
                              }
                            })),
                        const SizedBox(width: 8),
                        Expanded(child: _actionBtn(label: 'Email', icon: Icons.email_rounded, cs: cs,
                            onPressed: () async {
                              if (_existingInvoiceId == null) return;
                              final client = _cashLedger
                                  ? CashLedger.placeholderClient()
                                  : _clients.where((c) => c.id == _selectedClientId).firstOrNull;
                              final ctx = context;
                              final invoice = await (AppDatabase.instance.select(AppDatabase.instance.invoices)
                                    ..where((t) => t.id.equals(_existingInvoiceId!)))
                                  .getSingleOrNull();
                              if (invoice == null || !mounted) return;
                              Uint8List? pdfBytes;
                              if (client != null) {
                                try { pdfBytes = await generateInvoicePdf(invoice: invoice, client: client); } catch (_) {}
                              }
                              // ignore: use_build_context_synchronously
                              if (!mounted) return;
                              // ignore: use_build_context_synchronously
                              // ignore: use_build_context_synchronously
                              await SendViaEmailComp.show(
                                context: ctx, // ignore: use_build_context_synchronously
                                client: client,
                                invoiceNumber: invoice.invoiceNumber,
                                amount: NumberFormat('#,##0.00').format(invoice.grandTotal ?? 0),
                                pdfBytes: pdfBytes,
                                signPdf: client == null
                                    ? null
                                    : invoiceDigitalSignAction(invoice: invoice, client: client),
                              );
                            })),
                        if (SendViaWhatsAppComp.isSupported) ...[
                          const SizedBox(width: 8),
                          Expanded(child: _actionBtn(label: 'WhatsApp', icon: kWhatsAppIcon, cs: cs,
                              background: kWhatsAppGreen,
                              onPressed: () async {
                                if (_existingInvoiceId == null) return;
                                final client = _cashLedger
                                    ? CashLedger.placeholderClient()
                                    : _clients.where((c) => c.id == _selectedClientId).firstOrNull;
                                final ctx = context;
                                final invoice = await (AppDatabase.instance.select(AppDatabase.instance.invoices)
                                      ..where((t) => t.id.equals(_existingInvoiceId!)))
                                    .getSingleOrNull();
                                if (invoice == null || !mounted) return;
                                Uint8List? pdfBytes;
                                if (client != null) {
                                  try { pdfBytes = await generateInvoicePdf(invoice: invoice, client: client); } catch (_) {}
                                }
                                if (!mounted) return;
                                await SendViaWhatsAppComp.show(
                                  // ignore: use_build_context_synchronously
                                  context: ctx,
                                  client: client,
                                  invoiceNumber: invoice.invoiceNumber,
                                  amount: NumberFormat('#,##0.00').format(invoice.grandTotal ?? 0),
                                  pdfBytes: pdfBytes,
                                );
                              })),
                        ],
                      ]),
                      const SizedBox(height: 8),
                      Row(children: [
                        if (_canModify) ...[
                          Expanded(child: _actionBtn(label: 'Modify', icon: Icons.edit_rounded, cs: cs,
                              onPressed: () { if (!Globals.checkInternetWithToast()) return; setState(() => _isModifyMode = true); })),
                          const SizedBox(width: 8),
                        ],
                        if (_canDelete && _existingInvoiceId != null)
                          Expanded(child: _actionBtn(label: 'Delete', icon: Icons.delete_outline_rounded, cs: cs,
                              isDestructive: true, onPressed: _delete)),
                      ]),
                    ] else if (!_isGenerated || _isModifyMode)
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          onPressed: _isSaving ? null : _save,
                          icon: _isSaving
                              ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: cs.onPrimary))
                              : const Icon(Icons.save_rounded, size: 18),
                          label: Text(_isModifyMode ? 'Save & Update Bill' : 'Save & Generate Bill',
                              style: const TextStyle(fontWeight: FontWeight.w600)),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: cs.primary, foregroundColor: cs.onPrimary,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
    );
  }

  // ── Service overlay ───────────────────────────────────────────────────────

  void _showServiceOverlay(_ItemRow item, ColorScheme cs, TextTheme tt) {
    _hideServiceOverlay(item);
    final overlay = Overlay.of(context);

    // Measure field width
    double fieldWidth = 200;
    final box = item.fieldKey.currentContext?.findRenderObject() as RenderBox?;
    if (box != null) fieldWidth = box.size.width;

    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;
    final svcQuery = db.select(db.services)..where((t) => t.rowDeleted.equals(false));
    if (firmId != null) svcQuery.where((t) => t.firmId.equals(firmId));
    final svcStream = svcQuery.watch();

    item.overlayEntry = OverlayEntry(builder: (_) {
      return GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () => _hideServiceOverlay(item),
        child: Stack(children: [
          CompositedTransformFollower(
            link: item.layerLink,
            showWhenUnlinked: false,
            offset: const Offset(0, 40),
            child: Material(
              elevation: 6,
              borderRadius: BorderRadius.circular(12),
              clipBehavior: Clip.antiAlias,
              child: Container(
                width: fieldWidth,
                constraints: const BoxConstraints(maxHeight: 240),
                decoration: BoxDecoration(
                  color: cs.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: cs.outline.withValues(alpha: 0.6)),
                ),
                child: StreamBuilder<List<Service>>(
                  stream: svcStream,
                  builder: (_, snap) {
                    final all = snap.data ?? _services;
                    final query = item.nameCtrl.text.toLowerCase();
                    // Services already on the bill stay in the list; picking
                    // one again asks for confirmation (see _selectService).
                    final filtered = all.where((s) {
                      final name = s.serviceName?.trim().toLowerCase() ?? '';
                      return query.isEmpty || name.contains(query);
                    }).toList();

                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_canCreateService) ...[
                          InkWell(
                            onTap: () {
                              _hideServiceOverlay(item);
                              showModalBottomSheet(
                                context: context,
                                isScrollControlled: true,
                                useSafeArea: true,
                                isDismissible: false,
                                enableDrag: false,
                                backgroundColor: Colors.transparent,
                                builder: (_) => Center(
                                  child: AddOrEditService(
                                    onServiceAdded: (created) => _applyService(item, created),
                                    onCreated: () => Navigator.pop(context),
                                  ),
                                ),
                              );
                            },
                            child: Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                              child: Row(children: [
                                Icon(Icons.add_rounded, size: 16, color: cs.primary),
                                const SizedBox(width: 8),
                                Text('Add New Service', style: tt.bodyMedium?.copyWith(color: cs.primary, fontWeight: FontWeight.w600)),
                              ]),
                            ),
                          ),
                          Divider(height: 1, color: cs.outline.withValues(alpha: 0.5)),
                        ],
                        if (filtered.isEmpty)
                          Padding(
                            padding: const EdgeInsets.all(14),
                            child: Text('No services found', style: tt.bodySmall?.copyWith(color: cs.onSurface.withValues(alpha: 0.4))),
                          )
                        else
                          Flexible(
                            child: ListView.separated(
                              shrinkWrap: true,
                              padding: EdgeInsets.zero,
                              itemCount: filtered.length,
                              separatorBuilder: (_, _) => Divider(height: 1, color: cs.outline.withValues(alpha: 0.4)),
                              itemBuilder: (_, i) {
                                final svc = filtered[i];
                                final isSelected = item.selectedServiceId == svc.id;
                                return InkWell(
                                  onTap: () => _selectService(item, svc),
                                  child: Container(
                                    color: isSelected ? cs.primary.withValues(alpha: 0.06) : null,
                                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Expanded(child: Text(svc.serviceName ?? '', style: tt.bodyMedium)),
                                        if (svc.amount != null)
                                          Text('₹${NumberFormat('#,##0.00').format(svc.amount)}',
                                              style: tt.bodySmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w600)),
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
          ),
        ]),
      );
    });

    overlay.insert(item.overlayEntry!);
  }

  void _hideServiceOverlay(_ItemRow item) {
    item.overlayEntry?.remove();
    item.overlayEntry = null;
  }

  /// Fills [item] with [service] (name, rate, GST, HSN).
  void _applyService(_ItemRow item, Service service) {
    if (!mounted) return;
    setState(() {
      item.nameCtrl.text = service.serviceName ?? '';
      item.selectedServiceId = service.id;
      item.gstPercentage = service.gst ?? 0;
      item.hsnCode = '998212';
      if (service.amount != null) item.rateCtrl.text = _fmt(service.amount.toString());
    });
    _hideServiceOverlay(item);
    FocusManager.instance.primaryFocus?.unfocus();
  }

  /// Picks [service] for [item]. If another row already has the same
  /// service, asks before adding it a second time.
  Future<void> _selectService(_ItemRow item, Service service) async {
    final name = (service.serviceName ?? '').trim().toLowerCase();
    final alreadyAdded = _items.any((row) =>
        row != item &&
        (row.selectedServiceId != null
            ? row.selectedServiceId == service.id
            : name.isNotEmpty && row.nameCtrl.text.trim().toLowerCase() == name));

    if (alreadyAdded) {
      _hideServiceOverlay(item);
      FocusManager.instance.primaryFocus?.unfocus();
      final confirmed = await ConfirmationDialog.show(
        context: context,
        title: 'Service Already Added',
        message:
            '"${service.serviceName ?? 'This service'}" is already added to this invoice. Do you want to add it again?',
        confirmText: 'Add Again',
        icon: Icons.playlist_add_rounded,
        onConfirm: () {},
      );
      if (confirmed != true) return;
    }
    _applyService(item, service);
  }

  // ── Item card ─────────────────────────────────────────────────────────────

  Widget _buildItemCard(int index, _ItemRow item, ColorScheme cs, TextTheme tt) {

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cs.primary.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outline.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header row: index + total (right) + delete
          Row(
            children: [
              Container(
                width: 24, height: 24,
                decoration: BoxDecoration(color: cs.primary.withValues(alpha: 0.1), shape: BoxShape.circle),
                alignment: Alignment.center,
                child: Text('${index + 1}', style: tt.labelSmall?.copyWith(color: cs.primary, fontWeight: FontWeight.bold)),
              ),
              const Spacer(),
              Text(
                _gstEnabled
                    ? 'GST ${item.gstPercentage}% • Total: ₹${NumberFormat('#,##0.00').format(item.lineTotal)}'
                    : 'Total: ₹${NumberFormat('#,##0.00').format(item.lineTotal)}',
                style: tt.bodySmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: cs.primary,
                ),
              ),
              if (_isEditable && _items.length > 1) ...[
                const SizedBox(width: 10),
                GestureDetector(
                  onTap: () { item.dispose(); setState(() => _items.removeAt(index)); },
                  child: Icon(Icons.delete_outline_rounded, size: 18, color: cs.error),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),

          // Service name with overlay autocomplete
          _disabledWrap(
            isEditable: _isEditable,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Item Name', style: tt.labelSmall?.copyWith(fontWeight: FontWeight.w600, color: cs.onSurface.withValues(alpha: 0.6))),
                const SizedBox(height: 6),
                CompositedTransformTarget(
                  link: item.layerLink,
                  child: CustomTextField(
                    key: item.fieldKey,
                    controller: item.nameCtrl,
                    focusNode: item.nameFocus,
                    hintText: 'Item name',
                    fillColor: cs.primary.withValues(alpha: 0.05),
                    onChanged: (v) {
                      item.selectedServiceId = null;
                      item.gstPercentage = 0;
                      item.hsnCode = '';
                      _showServiceOverlay(item, cs, tt);
                      setState(() {});
                    },
                    onTap: _isEditable ? () => _showServiceOverlay(item, cs, tt) : null,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          // Qty / Rate / Discount row
          Row(children: [
            Expanded(
              child: _disabledWrap(
                isEditable: _isEditable,
                child: CustomTextField(
                  controller: item.qtyCtrl,
                  hintText: '1',
                  title: 'Qty',
                  isOnlyNumber: true,
                  fillColor: cs.primary.withValues(alpha: 0.05),
                  onChanged: (_) => setState(() {}),
                  suffix: SizedBox(
                    width: 20,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Expanded(
                          child: InkWell(
                            onTap: () {
                              final v = int.tryParse(item.qtyCtrl.text) ?? 0;
                              item.qtyCtrl.text = (v + 1).toString();
                              setState(() {});
                            },
                            child: const Icon(Icons.keyboard_arrow_up_rounded, size: 16),
                          ),
                        ),
                        Expanded(
                          child: InkWell(
                            onTap: () {
                              final v = int.tryParse(item.qtyCtrl.text) ?? 0;
                              if (v > 1) { item.qtyCtrl.text = (v - 1).toString(); setState(() {}); }
                            },
                            child: const Icon(Icons.keyboard_arrow_down_rounded, size: 16),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: _disabledWrap(
                isEditable: _isEditable,
                child: CustomTextField(
                  controller: item.rateCtrl,
                  hintText: '0.00',
                  title: 'Rate (₹)',
                  isOnlyNumber: true,
                  fillColor: cs.primary.withValues(alpha: 0.05),
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _disabledWrap(
                isEditable: _isEditable,
                child: CustomTextField(
                  controller: item.discountCtrl,
                  hintText: '0',
                  title: 'Disc %',
                  isOnlyNumber: true,
                  fillColor: cs.primary.withValues(alpha: 0.05),
                  onChanged: (v) {
                    final n = double.tryParse(v);
                    if (n != null && n > 100) item.discountCtrl.text = '100';
                    if (n != null && n < 0) item.discountCtrl.text = '0';
                    setState(() {});
                  },
                ),
              ),
            ),
          ]),
          const SizedBox(height: 8),
          if (_gstEnabled)
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Text(
                  'GST: ₹${NumberFormat('#,##0.00').format(item.gstAmount)}',
                  style: tt.bodySmall?.copyWith(
                    color: cs.onSurface.withValues(alpha: 0.65),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  Widget _sectionLabel(String label, ColorScheme cs, TextTheme tt) {
    return Text(label, style: tt.labelSmall?.copyWith(
        fontWeight: FontWeight.bold, color: cs.onSurface.withValues(alpha: 0.5), letterSpacing: 1.2));
  }

  Widget _summaryRow(String label, double amount, ColorScheme cs, TextTheme tt, {bool isNegative = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: tt.bodySmall?.copyWith(color: cs.onSurface.withValues(alpha: 0.7))),
          Text('${isNegative ? '-' : ''}₹${NumberFormat('#,##0.00').format(amount.abs())}',
              style: tt.bodySmall?.copyWith(color: isNegative ? cs.error : null, fontWeight: FontWeight.w500)),
        ],
      ),
    );
  }

  Widget _actionBtn({required String label, required IconData icon, required ColorScheme cs,
      required VoidCallback onPressed, bool isDestructive = false, Color? background}) {
    return ElevatedButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 16),
      label: Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
      style: ElevatedButton.styleFrom(
        backgroundColor: background ?? (isDestructive ? cs.error : cs.primary),
        foregroundColor: background != null ? Colors.white : (isDestructive ? cs.onError : cs.onPrimary),
        padding: const EdgeInsets.symmetric(vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        elevation: 0,
      ),
    );
  }

  Widget _disabledWrap({required Widget child, required bool isEditable, String? toastMsg}) {
    if (isEditable) return child;
    return Stack(children: [
      AbsorbPointer(child: Opacity(opacity: 0.6, child: child)),
      Positioned.fill(child: GestureDetector(
        onTap: () => ToastService.show(toastMsg ?? 'Bill is already generated. Tap Modify to edit.', type: ToastType.error),
        behavior: HitTestBehavior.translucent,
      )),
    ]);
  }
}
