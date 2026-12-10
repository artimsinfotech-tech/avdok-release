import 'package:avdok/Global/functions/financial_year.dart';
import 'dart:convert';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../Global/functions/notification_recipients.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../services/globals.dart';
import '../../../../Global/Components/section_card.dart';

/// Bottom-sheet / side-drawer for recording a receipt-payment entry
/// against one or more invoices for a specific client.
///
/// The form captures payment date, transaction type, summary, and total
/// payment amount. Below the form, a card lists all unpaid or partially-paid
/// invoices for the client (sorted by invoice date ascending). The user can
/// select which invoices to apply the payment against. Adjusted and excess
/// amounts are computed live.
class AddOrEditInvoicePayment extends StatefulWidget {
  final Client client;
  final VoidCallback? onSaved;

  /// When non-null, the sheet is in "edit" mode and pre-fills from the
  /// existing [ReceiptPaymentData].
  final ReceiptPaymentData? existingPayment;

  const AddOrEditInvoicePayment({
    super.key,
    required this.client,
    this.onSaved,
    this.existingPayment,
  });

  bool get isEditing => existingPayment != null;

  @override
  State<AddOrEditInvoicePayment> createState() =>
      _AddOrEditInvoicePaymentState();
}

class _AddOrEditInvoicePaymentState extends State<AddOrEditInvoicePayment> {
  final _formKey = GlobalKey<FormState>();
  final _summaryController = TextEditingController();
  final _amountController = TextEditingController();
  final _dateDisplayController = TextEditingController();

  DateTime? _date;
  String? _transactionType;
  bool _isSaving = false;
  bool _isInitialized = false;

  /// IDs of invoices the user has selected for adjustment.
  final Set<String> _selectedInvoiceIds = {};

  /// Invoices belonging to the client that are unpaid or partially paid.
  List<Invoice> _unpaidInvoices = [];

  /// Previous allocations in edit mode: mapping of invoice ID -> allocated amount.
  final Map<String, double> _previousAllocations = {};

  static const List<String> _transactionTypes = [
    'UPI',
    'Cash',
    'NEFT',
    'RTGS',
    'IMPS',
    'Cheque',
    'Auto Debit',
  ];

  // ---------------------------------------------------------------------------
  // Computed values
  // ---------------------------------------------------------------------------

  double get _paymentAmount =>
      double.tryParse(_amountController.text.trim()) ?? 0;

  /// Sum of pending amounts across all selected invoices.
  double get _totalSelectedPending {
    double total = 0;
    for (final inv in _unpaidInvoices) {
      if (_selectedInvoiceIds.contains(inv.id)) {
        total += _pendingForInvoice(inv);
      }
    }
    return total;
  }

  /// Sum of pending amounts across ALL unpaid invoices (not just selected).
  double get _totalAllPending {
    double total = 0;
    for (final inv in _unpaidInvoices) {
      total += _pendingForInvoice(inv);
    }
    return total;
  }

  /// The amount that has been "adjusted" (allocated) to selected invoices.
  double get _adjustedAmount {
    final payment = _paymentAmount;
    final pending = _totalSelectedPending;
    if (payment <= 0 || pending <= 0) return 0;
    return payment > pending ? pending : payment;
  }

  /// Returns the pending (unpaid) balance for a single invoice.
  double _pendingForInvoice(Invoice inv) {
    final billed = inv.grandTotal ?? 0.0;
    double paid = inv.receiptAmount ?? 0.0;
    if (widget.isEditing) {
      // Revert previous allocation of this payment to show correct pending balance before this payment
      final prevAlloc = _previousAllocations[inv.id] ?? 0.0;
      paid -= prevAlloc;
    }
    final pending = billed - paid;
    return pending > 0 ? pending : 0;
  }

  /// Returns the per-invoice adjusted (allocated) amount for a given invoice,
  /// computed by walking through selected invoices in order and allocating
  /// from the total payment amount sequentially.
  double _adjustedAmountForInvoice(Invoice inv) {
    if (!_selectedInvoiceIds.contains(inv.id)) return 0;
    final payment = _paymentAmount;
    if (payment <= 0) return 0;
    double remaining = payment;
    for (final selectedInv in _unpaidInvoices) {
      if (!_selectedInvoiceIds.contains(selectedInv.id)) continue;
      final pending = _pendingForInvoice(selectedInv);
      final alloc = remaining >= pending ? pending : remaining;
      if (selectedInv.id == inv.id) return alloc;
      remaining -= alloc;
      if (remaining <= 0) break;
    }
    return 0;
  }

  /// Returns the remaining unallocated payment after all selected invoices
  /// before [inv] have been allocated.
  double _remainingBeforeInvoice(Invoice inv) {
    final payment = _paymentAmount;
    if (payment <= 0) return 0;
    double remaining = payment;
    for (final selectedInv in _unpaidInvoices) {
      if (!_selectedInvoiceIds.contains(selectedInv.id)) continue;
      if (selectedInv.id == inv.id) return remaining;
      final pending = _pendingForInvoice(selectedInv);
      final alloc = remaining >= pending ? pending : remaining;
      remaining -= alloc;
      if (remaining <= 0) return 0;
    }
    return remaining;
  }

  /// Returns the financial year start date of the oldest unpaid invoice.
  DateTime _financialYearStartForOldestUnpaid() {
    DateTime? oldest;
    for (final inv in _unpaidInvoices) {
      final d = inv.invoiceDate;
      if (d == null) continue;
      if (oldest == null || d.isBefore(oldest)) oldest = d;
    }
    if (oldest == null) return DateTime(2020);
    return FinancialYear.current.startOf(oldest);
  }

  // ---------------------------------------------------------------------------
  // Lifecycle
  // ---------------------------------------------------------------------------

  @override
  void initState() {
    super.initState();
    if (widget.isEditing) {
      final entry = widget.existingPayment!;
      final d = entry.paymentDate;
      _date = d != null ? DateTime.utc(d.year, d.month, d.day) : null;
      _dateDisplayController.text = _fmt(_date);
      _transactionType = entry.transactionType;
      _summaryController.text = entry.summary ?? '';
      final rawAmount = entry.paymentAmount;
      _amountController.text =
          (rawAmount != null && rawAmount == rawAmount.truncateToDouble())
          ? rawAmount.toInt().toString()
          : (rawAmount?.toString() ?? '');

      // Load previous allocations from JSON
      if (entry.perInvoicePayment != null &&
          entry.perInvoicePayment!.isNotEmpty) {
        try {
          final decoded = jsonDecode(entry.perInvoicePayment!);
          if (decoded is List) {
            for (final item in decoded) {
              if (item is Map) {
                final invoiceId = item['invoice_id'] as String?;
                final amount = (item['amount'] as num?)?.toDouble() ?? 0.0;
                if (invoiceId != null) {
                  _previousAllocations[invoiceId] = amount;
                  _selectedInvoiceIds.add(invoiceId);
                }
              }
            }
          } else if (decoded is Map) {
            decoded.forEach((key, value) {
              final invoiceId = key;
              final amount = (value as num?)?.toDouble() ?? 0.0;
              _previousAllocations[invoiceId] = amount;
              _selectedInvoiceIds.add(invoiceId);
            });
          }
        } catch (e) {
          debugPrint('Error parsing perInvoicePayment: $e');
        }
      }
    } else {
      _date = DateTime.now();
      _dateDisplayController.text = _fmt(_date);
    }
    _loadInvoices();
  }

  Future<void> _loadInvoices() async {
    final db = AppDatabase.instance;
    final invoices =
        await (db.select(db.invoices)
              ..where(
                (t) =>
                    t.clientId.equals(widget.client.id) &
                    t.rowDeleted.equals(false),
              )
              ..orderBy([(t) => OrderingTerm.asc(t.invoiceDate)]))
            .get();

    // Filter to only unpaid / partially-paid, or those that were previously selected
    // in this payment.
    final unpaid = invoices.where((inv) {
      final billed = inv.grandTotal ?? 0.0;
      final paid = inv.receiptAmount ?? 0.0;
      return (paid < billed) || _selectedInvoiceIds.contains(inv.id);
    }).toList();

    if (mounted) {
      setState(() {
        _unpaidInvoices = unpaid;
        _isInitialized = true;
      });
    }
  }

  @override
  void dispose() {
    _summaryController.dispose();
    _amountController.dispose();
    _dateDisplayController.dispose();
    super.dispose();
  }

  String _fmt(DateTime? d) =>
      d == null ? '' : DateFormat('dd/MM/yyyy').format(d);

  bool _checkHasChanges() {
    if (widget.isEditing) {
      if (!_isInitialized) return false;
      final entry = widget.existingPayment!;

      // Compare dates by calendar date only (ignore time component)
      final entryDate = entry.paymentDate;
      if (entryDate != null) {
        final entryUtc = DateTime.utc(
          entryDate.year,
          entryDate.month,
          entryDate.day,
        );
        if (_date != entryUtc) return true;
      } else if (_date != null) {
        return true;
      }

      if (_transactionType != entry.transactionType) return true;
      if (_summaryController.text.trim() != (entry.summary ?? '')) return true;

      // Compare amounts numerically (ignore string formatting differences)
      final currentAmount =
          double.tryParse(_amountController.text.trim()) ?? 0.0;
      final originalAmount = entry.paymentAmount ?? 0.0;
      if ((currentAmount - originalAmount).abs() > 0.01) return true;

      // Check if selected invoices changed
      final previousIds = _previousAllocations.keys.toSet();
      if (_selectedInvoiceIds.length != previousIds.length ||
          !_selectedInvoiceIds.containsAll(previousIds)) {
        return true;
      }

      // Check if allocation amounts changed for any selected invoice
      for (final invId in _selectedInvoiceIds) {
        final prevAmount = _previousAllocations[invId] ?? 0.0;
        Invoice? inv;
        for (final i in _unpaidInvoices) {
          if (i.id == invId) {
            inv = i;
            break;
          }
        }
        if (inv != null) {
          final newAlloc = _adjustedAmountForInvoice(inv);
          if ((newAlloc - prevAmount).abs() > 0.01) return true;
        }
      }

      return false;
    }
    return _summaryController.text.isNotEmpty ||
        _amountController.text.isNotEmpty ||
        _transactionType != null ||
        _selectedInvoiceIds.isNotEmpty;
  }

  Future<void> _pickDate() async {
    final fyStart = _financialYearStartForOldestUnpaid();
    final picked = await showDatePicker(
      context: context,
      initialDate: _date ?? DateTime.now(),
      firstDate: fyStart,
      lastDate: DateTime(2100),
    );
    if (picked != null) {
      setState(() {
        _date = DateTime.utc(picked.year, picked.month, picked.day);
        _dateDisplayController.text = _fmt(picked);
      });
    }
  }

  // ---------------------------------------------------------------------------
  // Save
  // ---------------------------------------------------------------------------

  Future<void> _handleSave() async {
    // 1. Check internet connectivity
    if (!Globals.checkInternetWithToast()) return;

    // 2. Validate form fields
    if (!_formKey.currentState!.validate()) {
      ToastService.show(
        'Please fill all required fields',
        type: ToastType.error,
      );
      return;
    }

    final enteredAmount = double.tryParse(_amountController.text.trim());
    if (enteredAmount == null || enteredAmount <= 0) {
      ToastService.show('Please enter a valid amount', type: ToastType.error);
      return;
    }

    if (_date == null) {
      ToastService.show('Please select a payment date', type: ToastType.error);
      return;
    }

    if (_transactionType == null || _transactionType!.isEmpty) {
      ToastService.show(
        'Please select a transaction type',
        type: ToastType.error,
      );
      return;
    }

    // 3. Validate: payment amount set but no invoice selected
    if (_selectedInvoiceIds.isEmpty) {
      ToastService.show(
        'Please select at least one invoice to adjust the payment against',
        type: ToastType.error,
      );
      return;
    }

    // 4. Validate: adjusted amount must match the expected allocation
    if (_paymentAmount >= _totalAllPending) {
      // Payment covers all pending — all invoices should be fully adjusted
      if (_adjustedAmount < _totalAllPending) {
        ToastService.show(
          'Payment amount is sufficient to cover all pending invoices. Please select all invoices to proceed.',
          type: ToastType.error,
        );
        return;
      }
    } else {
      // Payment is less than pending — all payment should be adjusted
      if (_adjustedAmount < _paymentAmount) {
        ToastService.show(
          'You have ₹${NumberFormat('#,##,###.##').format(_paymentAmount - _adjustedAmount)} unallocated. Please select more invoices to adjust the full payment amount.',
          type: ToastType.error,
        );
        return;
      }
    }

    setState(() => _isSaving = true);

    try {
      final firmId = Globals.firmDetails?.id;
      if (firmId == null) throw Exception('Firm ID not found');

      final user = Globals.userDetails;
      if (user == null) throw Exception('User details not found');

      final isAdmin =
          user.admin == true ||
          user.adminAdvocate == true ||
          user.designationId == null;

      final permission = await userPermission('accounts_receipts');

      // Calculate new allocations (needed for both direct save and approval)
      double remainingPayment = enteredAmount;
      final List<Map<String, dynamic>> newAllocations = [];
      for (final inv in _unpaidInvoices) {
        if (_selectedInvoiceIds.contains(inv.id)) {
          final pending = _pendingForInvoice(inv);
          if (pending <= 0) continue;
          if (remainingPayment > 0) {
            final allocated = remainingPayment > pending
                ? pending
                : remainingPayment;
            newAllocations.add({'invoice_id': inv.id, 'amount': allocated});
            remainingPayment -= allocated;
          } else {
            newAllocations.add({'invoice_id': inv.id, 'amount': 0.0});
          }
        }
      }

      if (isAdmin) {
        // Admin → direct insert or update
        await _executeDirectSave(enteredAmount, newAllocations);
      } else if (widget.isEditing) {
        // Edit mode for non-admin
        final canUpdate = permission.hasCanUpdate;
        final updateNeedsApproval = permission.hasUpdateNeedsApproval;
        if (canUpdate && !updateNeedsApproval) {
          await _executeDirectSave(enteredAmount, newAllocations);
        } else if (canUpdate && updateNeedsApproval) {
          await _sendApproval(
            firmId: firmId,
            user: user,
            approvalType: 'Update',
            enteredAmount: enteredAmount,
            newAllocations: newAllocations,
          );
        } else {
          ToastService.show(
            'You do not have permission to update receipt payments',
            type: ToastType.error,
          );
        }
      } else {
        // Create mode for non-admin
        final canCreate = permission.hasCanCreate;
        final createNeedsApproval = permission.hasCreateNeedsApproval;
        if (canCreate && !createNeedsApproval) {
          await _executeDirectSave(enteredAmount, newAllocations);
        } else if (canCreate && createNeedsApproval) {
          await _sendApproval(
            firmId: firmId,
            user: user,
            approvalType: 'Insert',
            enteredAmount: enteredAmount,
            newAllocations: newAllocations,
          );
        } else {
          ToastService.show(
            'You do not have permission to create receipt payments',
            type: ToastType.error,
          );
        }
      }
    } catch (e) {
      debugPrint('Error saving receipt payment: $e');
      ToastService.show('Failed to save receipt: $e', type: ToastType.error);
    } finally {
      if (mounted) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }

  /// Executes the save directly into the local database.
  /// Reverts previous allocations (edit mode), applies new allocations
  /// to invoice receiptAmount, and inserts/updates the ReceiptPayment record.
  Future<void> _executeDirectSave(
    double enteredAmount,
    List<Map<String, dynamic>> newAllocations,
  ) async {
    final db = AppDatabase.instance;
    final perInvoicePaymentJson = jsonEncode(newAllocations);
    final firmId = Globals.firmDetails?.id;

    // Generate ID for new records before transaction
    final newId = const Uuid().v4();

    // Convert allocations list to map for easier iteration
    final allocationsMap = {
      for (final alloc in newAllocations)
        alloc['invoice_id'] as String: (alloc['amount'] as num).toDouble(),
    };

    await db.transaction(() async {
      // 1. Revert previous allocations if editing
      if (widget.isEditing) {
        for (final entry in _previousAllocations.entries) {
          final invId = entry.key;
          final prevAlloc = entry.value;

          final inv = await (db.select(
            db.invoices,
          )..where((t) => t.id.equals(invId))).getSingleOrNull();
          if (inv != null) {
            double updatedPaid = (inv.receiptAmount ?? 0.0) - prevAlloc;
            if (updatedPaid < 0) updatedPaid = 0;

            await (db.update(db.invoices)..where((t) => t.id.equals(invId)))
                .write(InvoicesCompanion(receiptAmount: Value(updatedPaid)));
          }
        }
      }

      // 2. Apply new allocations to selected invoices
      for (final entry in allocationsMap.entries) {
        final invId = entry.key;
        final allocAmount = entry.value;

        final inv = await (db.select(
          db.invoices,
        )..where((t) => t.id.equals(invId))).getSingleOrNull();
        if (inv != null) {
          double currentPaid = inv.receiptAmount ?? 0.0;
          if (widget.isEditing) {
            final prevAlloc = _previousAllocations[invId] ?? 0.0;
            currentPaid -= prevAlloc;
            if (currentPaid < 0) currentPaid = 0;
          }
          final updatedPaid = currentPaid + allocAmount;

          await (db.update(db.invoices)..where((t) => t.id.equals(invId)))
              .write(InvoicesCompanion(receiptAmount: Value(updatedPaid)));
        }
      }

      // 3. Persist the ReceiptPayment record
      if (widget.isEditing) {
        final existing = widget.existingPayment!;
        await (db.update(
          db.receiptPayment,
        )..where((t) => t.id.equals(existing.id))).write(
          ReceiptPaymentCompanion(
            updatedAt: Value(DateTime.now()),
            paymentDate: Value(_date),
            transactionType: Value(_transactionType),
            summary: Value(_summaryController.text.trim()),
            paymentAmount: Value(enteredAmount),
            perInvoicePayment: Value(perInvoicePaymentJson),
          ),
        );
      } else {
        await db
            .into(db.receiptPayment)
            .insert(
              ReceiptPaymentCompanion(
                id: Value(newId),
                createdAt: Value(DateTime.now()),
                rowDeleted: const Value(false),
                firmId: Value(firmId),
                paymentDate: Value(_date),
                transactionType: Value(_transactionType),
                summary: Value(_summaryController.text.trim()),
                paymentAmount: Value(enteredAmount),
                clientId: Value(widget.client.id),
                perInvoicePayment: Value(perInvoicePaymentJson),
              ),
            );
      }
    });

    // Sync to Supabase via LocalToCloud
    final receiptId = widget.isEditing ? widget.existingPayment!.id : newId;

    final syncOp = SyncOp(
      tableName: 'receipt_payment',
      type: widget.isEditing ? SyncType.update : SyncType.insert,
      description: widget.isEditing
          ? 'Updated receipt payment for ${widget.client.name ?? 'Client'}'
          : 'Created receipt payment for ${widget.client.name ?? 'Client'}',
      data: {
        'id': receiptId,
        'firm_id': Globals.firmDetails?.id,
        'payment_date': _date?.toIso8601String(),
        'transaction_type': _transactionType,
        'summary': _summaryController.text.trim(),
        'payment_amount': enteredAmount,
        'client_id': widget.client.id,
        'per_invoice_payment': jsonEncode(newAllocations),
      },
    );

    if (!mounted) return;
    await LocalToCloud.syncData(
      context: context,
      ops: [syncOp],
      onPop: () {
        if (!mounted) return;
        ToastService.show(
          widget.isEditing
              ? 'Receipt updated successfully'
              : 'Receipt recorded successfully',
          type: ToastType.success,
        );
        widget.onSaved?.call();
        Navigator.pop(context);
      },
    );
  }

  /// Sends the receipt payment for approval via global_approval table.
  /// Stores the receipt data and per-invoice allocations in new_data so
  /// the approver can execute the save upon approval.
  Future<void> _sendApproval({
    required String firmId,
    required dynamic user,
    required String approvalType,
    required double enteredAmount,
    required List<Map<String, dynamic>> newAllocations,
  }) async {
    final existing = widget.existingPayment;
    final receiptId = existing?.id ?? const Uuid().v4();

    // Build the receipt_payment data payload
    final receiptData = <String, dynamic>{
      'id': receiptId,
      'payment_date': _date?.toIso8601String(),
      'transaction_type': _transactionType,
      'summary': _summaryController.text.trim(),
      'payment_amount': enteredAmount,
      'payment_number': widget.isEditing ? existing?.paymentNumber : null,
      'client_id': widget.client.id,
      'per_invoice_payment': jsonEncode(newAllocations),
      'firm_id': firmId,
    };

    // Build old_data for edit mode (previous state)
    Map<String, dynamic>? oldData;
    if (widget.isEditing && existing != null) {
      oldData = {
        'id': existing.id,
        'payment_date': existing.paymentDate?.toIso8601String(),
        'transaction_type': existing.transactionType,
        'summary': existing.summary,
        'payment_amount': existing.paymentAmount,
        'payment_number': existing.paymentNumber,
        'client_id': existing.clientId,
        'per_invoice_payment': existing.perInvoicePayment,
        'firm_id': existing.firmId,
      };
    }

    final isUpdate = approvalType == 'Update';
    final description = isUpdate
        ? 'Receipt Payment Update Request: ${widget.client.name ?? 'Client'}'
        : 'New Receipt Payment Request: ${widget.client.name ?? 'Client'}';

    final approvalOp = SyncOp(
      tableName: 'global_approval',
      type: SyncType.insert,
      description: 'Sent $description for approval',
      data: {
        'id': const Uuid().v4(),
        'description': description,
        'approval_type': approvalType,
        'status': 'Pending',
        'action_by': user.id,
        'firm_id': firmId,
        'table_name': 'receipt_payment',
        'update_or_delete_row_id': receiptId,
        'new_data': jsonEncode(receiptData),
        if (oldData != null) 'old_data': jsonEncode(oldData),
      },
    );

    final recipientIds = await getApprovalRecipients('accounts_receipts');
    if (!mounted) return;

    final ops = [approvalOp];
    if (recipientIds.isNotEmpty) {
      ops.add(
        SyncOp(
          tableName: 'notifications',
          type: SyncType.insert,
          description: 'Approval notification for receipt payment',
          data: {
            'id': const Uuid().v4(),
            'title': description,
            'text':
                'A request for "$description" has been submitted by ${user.name ?? 'Employee'}.',
            'route_page': 'notifications',
            'send_to': jsonEncode(recipientIds),
          },
        ),
      );
    }

    await LocalToCloud.syncData(
      context: context,
      ops: ops,
      onPop: () {
        if (!mounted) return;
        ToastService.show('Approval request sent successfully');
        widget.onSaved?.call();
        Navigator.pop(context);
      },
    );
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  void _onClose() {
    if (!_checkHasChanges()) {
      Navigator.pop(context);
      return;
    }
    ConfirmationDialog.show(
      context: context,
      title: 'Discard Changes?',
      message:
          'Are you sure you want to discard? All entered data will be lost.',
      confirmText: 'Discard',
      isDestructive: true,
      icon: Icons.delete_outline_rounded,
      onConfirm: () => Navigator.pop(context),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final currency = NumberFormat.currency(symbol: '₹', decimalDigits: 2);
    final isWideLayout = !AppBreakpoints.isCompact(context);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onClose();
      },
      child: SafeArea(
        top: false,
        child: Container(
          width: isWideLayout ? 500 : double.infinity,
          constraints: BoxConstraints(
            maxWidth: isWideLayout ? 500 : double.infinity,
          ),
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: isWideLayout
                ? const BorderRadius.only(
                    topLeft: Radius.circular(12),
                    bottomLeft: Radius.circular(12),
                  )
                : const BorderRadius.only(
                    topLeft: Radius.circular(12),
                    topRight: Radius.circular(12),
                  ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 16,
                ),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: colorScheme.outline.withValues(alpha: 0.6),
                    ),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: colorScheme.primary.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Icon(
                            Icons.payments_outlined,
                            color: colorScheme.primary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.isEditing ? 'Edit Payment' : 'Add Payment',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              widget.client.name ?? 'Client',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    IconButton(
                      onPressed: _onClose,
                      icon: const Icon(Icons.close_rounded),
                      tooltip: 'Close',
                    ),
                  ],
                ),
              ),

              // Form
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // ── Payment Details Card ────────────────────────────────
                        SectionCard(
                          title: 'Payment Details',
                          icon: Icons.receipt_long_outlined,
                          children: [
                            CustomTextField(
                              controller: _dateDisplayController,
                              title: 'Payment Date',
                              hintText: 'Select date',
                              isRequired: true,
                              readOnly: true,
                              showLeadingIcon: true,
                              leadingIcon: Icons.calendar_today_outlined,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                              onTap: _pickDate,
                            ),
                            const SizedBox(height: 16),
                            CustomDropdown<String>(
                              value: _transactionType,
                              title: 'Transaction Type',
                              hintText: 'Select transaction type',
                              isRequired: true,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                              items: _transactionTypes
                                  .map(
                                    (e) => DropdownMenuItem(
                                      value: e,
                                      child: Text(e),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (v) =>
                                  setState(() => _transactionType = v),
                            ),
                            const SizedBox(height: 16),
                            CustomTextField(
                              controller: _summaryController,
                              title: 'Summary',
                              hintText: 'Enter payment summary',
                              minLines: 2,
                              maxLines: 3,
                              capitalization: TextCapitalization.sentences,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                              onChanged: (_) => setState(() {}),
                            ),
                            const SizedBox(height: 16),
                            CustomTextField(
                              controller: _amountController,
                              title: 'Payment Amount (₹)',
                              hintText: 'Enter payment amount',
                              isRequired: true,
                              isOnlyNumber: true,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                              onChanged: (_) {
                                setState(() {
                                  _selectedInvoiceIds.clear();
                                });
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 20),

                        // ── Invoice Selection Card ──────────────────────────────
                        SectionCard(
                          title: 'Select Invoices',
                          icon: Icons.list_alt_outlined,
                          children: [
                            if (_unpaidInvoices.isEmpty)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 16,
                                ),
                                child: Center(
                                  child: Text(
                                    'No unpaid or partially paid invoices.',
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              )
                            else
                              ..._unpaidInvoices.map(
                                (inv) =>
                                    _buildInvoiceCheckboxRow(inv, currency),
                              ),
                          ],
                        ),
                        const SizedBox(height: 20),

                        // ── Adjustment Summary ──────────────────────────────────
                        SectionCard(
                          title: 'Adjustment Summary',
                          icon: Icons.calculate_outlined,
                          children: [
                            _SummaryRow(
                              label: 'Pending Amount',
                              value: currency.format(_totalAllPending),
                              color: colorScheme.onSurface,
                            ),
                            const SizedBox(height: 8),
                            _SummaryRow(
                              label: 'Total Paid',
                              value: currency.format(_paymentAmount),
                              color: Colors.blue,
                            ),
                            const SizedBox(height: 8),
                            _SummaryRow(
                              label: 'Total Adjusted',
                              value: currency.format(_adjustedAmount),
                              color: Colors.green,
                              bold: true,
                            ),
                            const SizedBox(height: 8),
                            Divider(
                              color: colorScheme.outline.withValues(alpha: 0.4),
                              height: 1,
                            ),
                            const SizedBox(height: 8),
                            Builder(
                              builder: (context) {
                                final remaining =
                                    _totalAllPending - _paymentAmount;
                                final isExcess = remaining < 0;
                                return _SummaryRow(
                                  label: isExcess
                                      ? 'Excess Amount'
                                      : 'Remaining Amount',
                                  value: currency.format(remaining.abs()),
                                  color: isExcess ? Colors.red : Colors.orange,
                                  bold: true,
                                );
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Save footer
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 16,
                ),
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(
                      color: colorScheme.outline.withValues(alpha: 0.6),
                    ),
                  ),
                ),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed:
                        (_isSaving || (widget.isEditing && !_checkHasChanges()))
                        ? null
                        : () {
                            _handleSave();
                          },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: colorScheme.primary,
                      foregroundColor: colorScheme.onPrimary,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      elevation: 0,
                    ),
                    child: _isSaving
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Text(
                            widget.isEditing
                                ? 'Update Payment'
                                : 'Save Payment',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _handleInvoiceTap(Invoice inv) {
    final isSelected = _selectedInvoiceIds.contains(inv.id);
    if (isSelected) {
      setState(() => _selectedInvoiceIds.remove(inv.id));
      return;
    }

    // Block selection if payment amount is not set.
    if (_paymentAmount <= 0) {
      ToastService.show(
        'Please enter a payment amount first',
        type: ToastType.error,
      );
      return;
    }

    // Check if there's remaining payment to allocate to this invoice.
    final remaining = _remainingBeforeInvoice(inv);
    if (remaining <= 0) {
      ToastService.show(
        'No remaining amount to adjust for this invoice',
        type: ToastType.error,
      );
      return;
    }

    setState(() => _selectedInvoiceIds.add(inv.id));
  }

  Widget _buildInvoiceCheckboxRow(Invoice inv, NumberFormat currency) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isSelected = _selectedInvoiceIds.contains(inv.id);
    final billed = inv.grandTotal ?? 0.0;
    final pending = _pendingForInvoice(inv);
    final adjusted = _adjustedAmountForInvoice(inv);
    final remaining = isSelected ? (pending - adjusted) : pending;
    final dateStr = inv.invoiceDate != null
        ? DateFormat('dd MMM yyyy').format(inv.invoiceDate!)
        : 'N/A';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        mouseCursor: SystemMouseCursors.click,
        onTap: () => _handleInvoiceTap(inv),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          decoration: BoxDecoration(
            color: isSelected
                ? colorScheme.primary.withValues(alpha: 0.08)
                : null,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isSelected
                  ? colorScheme.primary.withValues(alpha: 0.4)
                  : colorScheme.outline.withValues(alpha: 0.3),
            ),
          ),
          child: Row(
            children: [
              Checkbox(
                value: isSelected,
                onChanged: (_) => _handleInvoiceTap(inv),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      inv.invoiceNumber ?? 'No Number',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      dateStr,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    currency.format(billed),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Remaining: ${currency.format(remaining > 0 ? remaining : 0)}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: remaining > 0 ? Colors.orange : Colors.green,
                    ),
                  ),
                  if (isSelected) ...[
                    const SizedBox(height: 2),
                    Text(
                      'Adjusted: ${currency.format(adjusted)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: Colors.green,
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SummaryRow extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  final bool bold;

  const _SummaryRow({
    required this.label,
    required this.value,
    required this.color,
    this.bold = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colorScheme.onSurface.withValues(alpha: 0.7),
            fontWeight: bold ? FontWeight.bold : FontWeight.w500,
          ),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: color,
              fontWeight: bold ? FontWeight.bold : FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}
