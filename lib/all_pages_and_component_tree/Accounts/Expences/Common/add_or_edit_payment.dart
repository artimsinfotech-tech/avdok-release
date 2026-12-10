import 'package:avdok/Global/functions/financial_year.dart';
import 'dart:convert';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../Global/functions/notification_recipients.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../services/globals.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/Components/section_card.dart';

/// Bottom-sheet / side-drawer for recording a single credit-payment entry
/// against an existing [Expense] row.
///
/// Mirrors the visual style of [AddOrEditExpence] but is much narrower in
/// scope — it only captures a payment date, transaction type, description,
/// and amount. The new entry is appended to the parent expense's
/// `creditPaymentHistory` JSON list and the parent row's
/// `paymentAmount` is recomputed server-side via `LocalToCloud.syncData`.
///
/// Pass [editingIndex] + [initialEntry] to edit an existing row instead of
/// adding a new one — the form pre-fills from `initialEntry` and the
/// updated entry replaces the one at `editingIndex` in the JSON list.
class AddOrEditPayment extends StatefulWidget {
  final Expense expense;
  final VoidCallback? onSaved;

  /// When non-null, the sheet is in "edit" mode: [initialEntry] is shown
  /// pre-filled in the form and saved back to the same index in the JSON
  /// history instead of being appended.
  final int? editingIndex;
  final Map<String, dynamic>? initialEntry;

  const AddOrEditPayment({
    super.key,
    required this.expense,
    this.onSaved,
    this.editingIndex,
    this.initialEntry,
  });

  bool get isEditing => editingIndex != null && initialEntry != null;

  @override
  State<AddOrEditPayment> createState() => _AddOrEditPaymentState();
}

class _AddOrEditPaymentState extends State<AddOrEditPayment> {
  final _formKey = GlobalKey<FormState>();
  final _detailsController = TextEditingController();
  final _amountController = TextEditingController();
  final _dateDisplayController = TextEditingController();

  DateTime? _date;
  String? _transactionType;
  bool _isSaving = false;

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

  double get _purchaseAmount => (widget.expense.expenceAmount ?? 0).toDouble();
  double get _paidSoFar => (widget.expense.paymentAmount ?? 0).toDouble();
  double get _pendingAmount {
    final remaining = _purchaseAmount - _paidSoFar;
    return remaining < 0 ? 0 : remaining;
  }

  /// Maximum amount that may be entered — capped at the still-pending value so
  /// the user can never accidentally over-pay a single payment.
  ///
  /// When editing, the row's existing amount is "freed up" before this
  /// check so the user can save it unchanged or lower it.
  double get _maxPaymentAmount {
    if (widget.isEditing) {
      final existing =
          (widget.initialEntry!['amount'] as num?)?.toDouble() ?? 0;
      return _pendingAmount + existing;
    }
    return _pendingAmount;
  }

  // ---------------------------------------------------------------------------
  // Lifecycle
  // ---------------------------------------------------------------------------

  @override
  void initState() {
    super.initState();
    if (widget.isEditing) {
      // Pre-fill the form from the row being edited.
      final entry = widget.initialEntry!;
      // Date — try ISO-8601 first (the format written by this same sheet),
      // then fall back to a plain dd/MM/yyyy string for legacy rows.
      final rawDate = entry['date']?.toString();
      DateTime? parsed = rawDate == null ? null : DateTime.tryParse(rawDate);
      if (parsed == null && rawDate != null) {
        try {
          parsed = DateFormat('dd/MM/yyyy').parse(rawDate);
        } catch (_) {
          parsed = null;
        }
      }
      _date = parsed ?? DateTime.now();
      _dateDisplayController.text = _fmt(_date);

      _transactionType = entry['mode']?.toString();
      _detailsController.text = entry['note']?.toString() ?? '';
      // Strip a trailing ".0" so whole rupees render as "500", not
      // "500.0" — the amount is parsed back through `double.tryParse`
      // on save, so any user-typed decimal value is still accepted.
      final rawAmount = (entry['amount'] as num?)?.toString() ?? '';
      final amountAsDouble = double.tryParse(rawAmount);
      _amountController.text =
          (amountAsDouble != null &&
              amountAsDouble == amountAsDouble.truncateToDouble())
          ? amountAsDouble.toInt().toString()
          : rawAmount;
    } else {
      // Default the payment date to today.
      _date = DateTime.now();
      _dateDisplayController.text = _fmt(_date);
    }
  }

  @override
  void dispose() {
    _detailsController.dispose();
    _amountController.dispose();
    _dateDisplayController.dispose();
    super.dispose();
  }

  String _fmt(DateTime? d) =>
      d == null ? '' : DateFormat('dd/MM/yyyy').format(d);

  /// True when the user has typed or changed anything from the default state
  /// (date defaults to today; everything else starts empty). In edit mode,
  /// compares against the row's original values so the prompt doesn't fire
  /// when the user just opens the sheet to inspect an existing entry.
  /// Mirrors the `_checkHasChanges()` helper used by
  /// `add_or_edit_expence.dart` so the discard prompt fires under the same
  /// conditions.
  bool _checkHasChanges() {
    if (widget.isEditing) {
      final entry = widget.initialEntry!;
      final originalDate = _parseOriginalDate(entry['date']?.toString());
      final originalMode = entry['mode']?.toString();
      final originalNote = entry['note']?.toString() ?? '';
      final originalAmount = (entry['amount'] as num?)?.toString() ?? '';
      if (_date != originalDate) return true;
      if (_transactionType != originalMode) return true;
      if (_detailsController.text.trim() != originalNote.trim()) return true;
      if (_amountController.text.trim() != originalAmount.trim()) return true;
      return false;
    }
    return _detailsController.text.isNotEmpty ||
        _amountController.text.isNotEmpty ||
        _transactionType != null;
  }

  /// Mirror of the date-parsing block in [initState] — used to read the
  /// original value of the row being edited when checking for unsaved
  /// changes.
  DateTime? _parseOriginalDate(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final parsed = DateTime.tryParse(raw);
    if (parsed != null) return parsed;
    try {
      return DateFormat('dd/MM/yyyy').parse(raw);
    } catch (_) {
      return null;
    }
  }

  /// Returns the organization's financial-year bounds that contain [date].
  ({DateTime first, DateTime last}) _financialYearFor(DateTime date) {
    final fy = FinancialYear.current;
    return (first: fy.startOf(date), last: fy.endOf(date));
  }

  Future<void> _pickDate() async {
    final base = _date ?? DateTime.now();
    DateTime firstDate;
    DateTime lastDate;
    if (widget.isEditing) {
      // Constrain picker to the financial year of the selected date.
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
      setState(() {
        _date = picked;
        _dateDisplayController.text = _fmt(picked);
      });
    }
  }

  // ---------------------------------------------------------------------------
  // Save
  // ---------------------------------------------------------------------------

  Future<void> _handleSave() async {
    if (!Globals.checkInternetWithToast()) return;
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
    if (enteredAmount > _maxPaymentAmount) {
      ToastService.show(
        'Amount cannot exceed pending (${NumberFormat.currency(symbol: '₹', decimalDigits: 2).format(_maxPaymentAmount)})',
        type: ToastType.error,
      );
      return;
    }

    setState(() => _isSaving = true);
    try {
      // 1. Read the existing history (or start fresh).
      final existing = _decodeHistory(widget.expense.creditPaymentHistory);
      // 2. Build the new entry — preserve the original `created_at` when
      //    editing so the audit trail records when the row was first added.
      final original = widget.isEditing ? widget.initialEntry! : null;
      final newEntry = <String, dynamic>{
        'date': "${DateFormat('yyyy-MM-dd HH:mm:ss').format(_date!)}+00",
        'amount': enteredAmount,
        'mode': _transactionType,
        'note': _detailsController.text.trim(),
        'created_at':
            original?['created_at'] ?? DateTime.now().toUtc().toIso8601String(),
        if (widget.isEditing)
          'updated_at': DateTime.now().toUtc().toIso8601String(),
      };
      // 3. Append (or replace-in-place) + recompute running paid amount.
      final updated = [...existing];
      if (widget.isEditing) {
        updated[widget.editingIndex!] = newEntry;
      } else {
        updated.add(newEntry);
      }
      final newPaid = updated.fold<double>(
        0,
        (sum, e) => sum + ((e['amount'] as num?)?.toDouble() ?? 0),
      );

      // 4. A payment is persisted as an update to its parent expense. Apply
      //    that update immediately or defer it through global approval using
      //    the same accounts-expenses permission rules as AddOrEditExpence.
      final firmId = widget.expense.firmId ?? Globals.firmDetails?.id;
      if (firmId == null) throw Exception('Firm ID not found');
      final permission = await userPermission('accounts_expenses');
      final user = Globals.userDetails;
      if (user == null) throw Exception('User details not found');
      final isAdmin =
          user.admin == true ||
          user.adminAdvocate == true ||
          user.designationId == null;
      final updateData = <String, dynamic>{
        'id': widget.expense.id,
        'credit_payment_history': jsonEncode(updated),
        'payment_amount': newPaid,
        'firm_id': firmId,
      };

      if (isAdmin ||
          (permission.hasCanUpdate && !permission.hasUpdateNeedsApproval)) {
        await _syncPaymentUpdate(updateData);
      } else if (permission.hasCanUpdate && permission.hasUpdateNeedsApproval) {
        await _sendApproval(
          firmId: firmId,
          userId: user.id,
          userName: user.name,
          newData: updateData,
          oldData: {
            'id': widget.expense.id,
            'credit_payment_history': jsonEncode(existing),
            'payment_amount': _paidSoFar,
            'firm_id': firmId,
          },
          newEntry: newEntry,
          oldEntry: original,
          newPaid: newPaid,
        );
      } else {
        ToastService.show(
          'You do not have permission to update payments',
          type: ToastType.error,
        );
      }
    } catch (e) {
      if (!mounted) return;
      ToastService.show('Failed to save payment: $e', type: ToastType.error);
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _syncPaymentUpdate(Map<String, dynamic> data) async {
    final navigator = Navigator.of(context);
    await LocalToCloud.syncData(
      context: context,
      ops: [
        SyncOp(
          tableName: 'expenses',
          type: SyncType.update,
          description: widget.isEditing
              ? 'Updated credit payment'
              : 'Added credit payment',
          data: data,
        ),
      ],
      onPop: () {
        if (!mounted) return;
        widget.onSaved?.call();
        ToastService.show(
          widget.isEditing
              ? 'Payment updated successfully'
              : 'Payment added successfully',
        );
        navigator.pop();
      },
    );
  }

  Future<void> _sendApproval({
    required String firmId,
    required String userId,
    required String? userName,
    required Map<String, dynamic> newData,
    required Map<String, dynamic> oldData,
    required Map<String, dynamic> newEntry,
    required Map<String, dynamic>? oldEntry,
    required double newPaid,
  }) async {
    final navigator = Navigator.of(context);
    final expenseLabel =
        widget.expense.expenceDetails ??
        widget.expense.expenceNumber ??
        'Expense';
    final approvalDescription = widget.isEditing
        ? 'Credit Payment Update Request: $expenseLabel'
        : 'New Credit Payment Request: $expenseLabel';
    final newApprovalData = {
      ...newData,
      '_payment_approval_details': _buildApprovalDetails(
        paidSoFar: newPaid,
        entry: newEntry,
      ),
    };
    final oldApprovalData = {
      ...oldData,
      '_payment_approval_details': _buildApprovalDetails(
        paidSoFar: _paidSoFar,
        entry: oldEntry,
      ),
    };
    final approvalOp = SyncOp(
      tableName: 'global_approval',
      type: SyncType.insert,
      description: 'Sent $approvalDescription for approval',
      data: {
        'id': const Uuid().v4(),
        'description': approvalDescription,
        'approval_type': 'Update',
        'status': 'Pending',
        'action_by': userId,
        'firm_id': firmId,
        'table_name': 'expenses',
        'update_or_delete_row_id': widget.expense.id,
        'new_data': jsonEncode(newApprovalData),
        'old_data': jsonEncode(oldApprovalData),
      },
    );
    final recipientIds = await getApprovalRecipients('accounts_expenses');
    if (!mounted) return;
    final ops = [approvalOp];
    if (recipientIds.isNotEmpty) {
      ops.add(
        SyncOp(
          tableName: 'notifications',
          type: SyncType.insert,
          description: 'Created approval notification for credit payment',
          data: {
            'id': const Uuid().v4(),
            'title': approvalDescription,
            'text':
                'A request for "$approvalDescription" has been submitted by ${userName ?? 'Employee'}.',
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
        widget.onSaved?.call();
        ToastService.show('Approval request sent successfully');
        navigator.pop();
      },
    );
  }

  Map<String, dynamic> _buildApprovalDetails({
    required double paidSoFar,
    required Map<String, dynamic>? entry,
  }) {
    final pending = _purchaseAmount - paidSoFar;
    return {
      'payment_action': widget.isEditing ? 'Update Payment' : 'Add Payment',
      'expense_description': widget.expense.expenceDetails,
      'expence_number': widget.expense.expenceNumber,
      'purchase_amount': _purchaseAmount,
      'paid_so_far': paidSoFar,
      'pending_amount': pending < 0 ? 0 : pending,
      'payment_entry': ?entry,
    };
  }

  /// Local mirror of [ExpenseDetail._decodePayments] — kept private here so
  /// the bottom sheet does not depend on UI internals. Treats `null`,
  /// empty, or malformed JSON as "no history yet".
  static List<Map<String, dynamic>> _decodeHistory(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.whereType<Map<String, dynamic>>().toList();
      }
    } catch (_) {
      // fall through
    }
    return const [];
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
    final isWideLayout = !AppBreakpoints.isCompact(context);
    final currency = NumberFormat.currency(symbol: '₹', decimalDigits: 2);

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
                        Text(
                          widget.isEditing ? 'Edit Payment' : 'Add Payment',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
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
                        // Summary card -------------------------------------------------
                        SectionCard(
                          title: 'Payment Summary',
                          icon: Icons.summarize_outlined,
                          children: [
                            if ((widget.expense.expenceDetails ?? '')
                                .isNotEmpty) ...[
                              _SummaryRow(
                                label: 'Description',
                                value: widget.expense.expenceDetails!,
                                color: colorScheme.onSurface,
                              ),
                              const SizedBox(height: 8),
                            ],
                            if ((widget.expense.expenceNumber ?? '')
                                .isNotEmpty) ...[
                              _SummaryRow(
                                label: 'Expense Number',
                                value: widget.expense.expenceNumber!,
                                color: colorScheme.onSurface,
                              ),
                              const SizedBox(height: 8),
                            ],
                            _SummaryRow(
                              label: 'Purchase Amount',
                              value: currency.format(_purchaseAmount),
                              color: colorScheme.error,
                            ),
                            const SizedBox(height: 8),
                            _SummaryRow(
                              label: 'Paid So Far',
                              value: currency.format(_paidSoFar),
                              color: Colors.green,
                            ),
                            const SizedBox(height: 8),
                            Divider(
                              color: colorScheme.outline.withValues(alpha: 0.4),
                              height: 1,
                            ),
                            const SizedBox(height: 8),
                            _SummaryRow(
                              label: 'Pending Amount',
                              value: currency.format(_pendingAmount),
                              color: colorScheme.primary,
                              bold: true,
                            ),
                          ],
                        ),
                        const SizedBox(height: 20),

                        // Form fields -------------------------------------------------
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
                              controller: _detailsController,
                              title: 'Description',
                              hintText: 'Enter payment description',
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
                              title: 'Paid Amount (₹)',
                              hintText:
                                  'Max ${currency.format(_maxPaymentAmount)}',
                              isRequired: true,
                              isOnlyNumber: true,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                              onChanged: (_) => setState(() {}),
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
                            if (!Globals.checkInternetWithToast()) return;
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
