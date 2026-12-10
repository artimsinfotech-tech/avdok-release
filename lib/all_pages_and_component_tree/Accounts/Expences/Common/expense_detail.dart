import 'dart:convert';

import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../Global/functions/notification_recipients.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/widgets/file_viewer.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../services/globals.dart';
import 'add_or_edit_payment.dart';
import 'upi_apps.dart';

class ExpenseDetail extends StatefulWidget {
  final Expense expense;

  /// True when this expense has a pending row in `global_approval` (e.g. an
  /// Insert/Update/Delete is awaiting an approver's action). The Add Payment
  /// flow is disabled in that state because the parent row is in flux.
  final bool isPendingApproval;

  const ExpenseDetail({
    super.key,
    required this.expense,
    this.isPendingApproval = false,
  });

  @override
  State<ExpenseDetail> createState() => _ExpenseDetailState();
}

class _ExpenseDetailState extends State<ExpenseDetail> {
  Expense get expense => widget.expense;

  @override
  void didUpdateWidget(covariant ExpenseDetail oldWidget) {
    super.didUpdateWidget(oldWidget);
    // When the parent rebuilds ExpenseDetail with a fresh `expense` row
    // (e.g. after a sync brings in an updated `credit_payment_history`),
    // re-parse the JSON so the list reflects the new server state.
    if (oldWidget.expense.creditPaymentHistory !=
        expense.creditPaymentHistory) {
      setState(() {});
    }
  }

  /// Decodes the `credit_payment_history` JSON-encoded column into a list of
  /// payment entries. Returns an empty list if the column is null, empty,
  /// or malformed — so a corrupted row never crashes the detail view.
  static List<Map<String, dynamic>> _decodePayments(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.whereType<Map<String, dynamic>>().toList();
      }
    } catch (_) {
      // Fall through to empty list
    }
    return const [];
  }

  bool _isValid(String? value) {
    if (value == null) return false;
    final t = value.trim();
    return t.isNotEmpty && t.toUpperCase() != 'N/A';
  }

  /// Opens the right-aligned side-sheet for recording a new credit payment
  /// against the current expense. Mirrors the presentation used by
  /// `AddOrEditExpence` in `expence_web.dart` for visual consistency.
  ///
  /// When [editingIndex] and [initialEntry] are supplied, the sheet opens
  /// in edit mode — the form is pre-filled and saving replaces the row at
  /// that index in the JSON history instead of appending a new one.
  void _openAddPayment({
    int? editingIndex,
    Map<String, dynamic>? initialEntry,
  }) {
    final isWideLayout = !AppBreakpoints.isCompact(context);
    final sheet = AddOrEditPayment(
      expense: expense,
      editingIndex: editingIndex,
      initialEntry: initialEntry,
      onSaved: () {
        if (mounted) setState(() {});
      },
    );
    if (!isWideLayout) {
      // Compact windows — present as a modal bottom sheet.
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        enableDrag: false,
        backgroundColor: Colors.transparent,
        builder: (ctx) => sheet,
      );
      return;
    }
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: editingIndex == null ? 'Add Payment' : 'Edit Payment',
      barrierColor: Colors.black.withValues(alpha: 0.5),
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (ctx, animation, secondaryAnimation) {
        return Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: Colors.transparent,
            child: SizedBox(width: 500, height: double.infinity, child: sheet),
          ),
        );
      },
      transitionBuilder: (ctx, animation, secondaryAnimation, child) {
        return SlideTransition(
          position:
              Tween<Offset>(
                begin: const Offset(1.0, 0.0),
                end: Offset.zero,
              ).animate(
                CurvedAnimation(
                  parent: animation,
                  curve: Curves.easeInOutCubic,
                ),
              ),
          child: child,
        );
      },
    );
  }

  /// Removes a single payment entry from the JSON history and recomputes
  /// the running paid total. Applies the parent expense update directly or
  /// sends it for approval, mirroring `AddOrEditPayment._handleSave`.
  Future<void> _deletePayment(int index, Map<String, dynamic> entry) async {
    if (widget.isPendingApproval) {
      ToastService.show(
        'Cannot delete a payment while the expense is awaiting approval.',
        type: ToastType.error,
      );
      return;
    }
    if (!Globals.checkInternetWithToast()) return;

    final amount = (entry['amount'] as num?)?.toDouble() ?? 0;
    final confirm = await ConfirmationDialog.show(
      context: context,
      title: 'Delete Payment',
      message:
          'Are you sure you want to remove this payment of ₹${NumberFormat('#,##0.00').format(amount)}? '
          'The expense\'s paid total will be reduced accordingly.',
      confirmText: 'Delete',
      isDestructive: true,
      icon: Icons.delete_outline_rounded,
      onConfirm: () {},
    );
    if (confirm != true || !mounted) return;

    try {
      final existing = _decodePayments(expense.creditPaymentHistory);
      if (index < 0 || index >= existing.length) return;
      final updated = [...existing]..removeAt(index);
      final newPaid = updated.fold<double>(
        0,
        (sum, e) => sum + ((e['amount'] as num?)?.toDouble() ?? 0),
      );
      final firmId = expense.firmId ?? Globals.firmDetails?.id;
      if (firmId == null) throw Exception('Firm ID not found');
      final permission = await userPermission('accounts_expenses');
      final user = Globals.userDetails;
      if (user == null) throw Exception('User details not found');
      if (!mounted) return;
      final isAdmin =
          user.admin == true ||
          user.adminAdvocate == true ||
          user.designationId == null;
      final updateData = <String, dynamic>{
        'id': expense.id,
        'credit_payment_history': jsonEncode(updated),
        'payment_amount': newPaid,
        'firm_id': firmId,
      };

      if (isAdmin ||
          (permission.hasCanUpdate && !permission.hasUpdateNeedsApproval)) {
        await _syncDeletedPayment(updateData);
      } else if (permission.hasCanUpdate && permission.hasUpdateNeedsApproval) {
        await _sendDeletePaymentApproval(
          firmId: firmId,
          userId: user.id,
          userName: user.name,
          oldData: {
            'id': expense.id,
            'credit_payment_history': jsonEncode(existing),
            'payment_amount': expense.paymentAmount ?? 0,
            'firm_id': firmId,
          },
          newData: updateData,
          removedEntry: entry,
          newPaid: newPaid,
        );
      } else {
        ToastService.show(
          'You do not have permission to delete payments',
          type: ToastType.error,
        );
      }
    } catch (e) {
      if (!mounted) return;
      ToastService.show('Failed to delete payment: $e', type: ToastType.error);
    }
  }

  Future<void> _syncDeletedPayment(Map<String, dynamic> data) async {
    await LocalToCloud.syncData(
      context: context,
      ops: [
        SyncOp(
          tableName: 'expenses',
          type: SyncType.update,
          description: 'Deleted credit payment',
          data: data,
        ),
      ],
      popOnSuccess: false,
    );
    if (!mounted) return;
    ToastService.show('Payment removed');
    setState(() {});
  }

  Future<void> _sendDeletePaymentApproval({
    required String firmId,
    required String userId,
    required String? userName,
    required Map<String, dynamic> oldData,
    required Map<String, dynamic> newData,
    required Map<String, dynamic> removedEntry,
    required double newPaid,
  }) async {
    final expenseLabel =
        expense.expenceDetails ?? expense.expenceNumber ?? 'Expense';
    final approvalDescription = 'Credit Payment Delete Request: $expenseLabel';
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
        'update_or_delete_row_id': expense.id,
        'new_data': jsonEncode({
          ...newData,
          '_payment_approval_details': _buildPaymentApprovalDetails(
            paidSoFar: newPaid,
          ),
        }),
        'old_data': jsonEncode({
          ...oldData,
          '_payment_approval_details': _buildPaymentApprovalDetails(
            paidSoFar: expense.paymentAmount ?? 0,
            entry: removedEntry,
          ),
        }),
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
          description:
              'Created approval notification for credit payment deletion',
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
      popOnSuccess: false,
    );
    if (!mounted) return;
    ToastService.show('Approval request sent successfully');
    setState(() {});
  }

  Map<String, dynamic> _buildPaymentApprovalDetails({
    required double paidSoFar,
    Map<String, dynamic>? entry,
  }) {
    final purchaseAmount = (expense.expenceAmount ?? 0).toDouble();
    final pending = purchaseAmount - paidSoFar;
    return {
      'payment_action': 'Delete Payment',
      'expense_description': expense.expenceDetails,
      'expence_number': expense.expenceNumber,
      'purchase_amount': purchaseAmount,
      'paid_so_far': paidSoFar,
      'pending_amount': pending < 0 ? 0 : pending,
      'payment_entry': ?entry,
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final isRecurring = expense.recurringExpenseHeaderId != null;
    final expenceType = isRecurring ? 'Recurring' : 'Normal';

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header card
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: colorScheme.primaryContainer.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: colorScheme.outline.withValues(alpha: 0.8),
              ),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 32,
                  backgroundColor: colorScheme.error.withValues(alpha: 0.1),
                  child: Icon(
                    isRecurring
                        ? Icons.repeat_rounded
                        : Icons.money_off_rounded,
                    color: colorScheme.error,
                    size: 30,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        expense.expenceDetails ??
                            expense.expenceNumber ??
                            'Expense',
                        style: textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (_isValid(expense.expenceNumber)) ...[
                        const SizedBox(height: 4),
                        Text(
                          expense.expenceNumber!,
                          style: textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '₹${NumberFormat('#,##0.00').format(expense.expenceAmount ?? 0)}',
                      style: textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.error,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_isValid(expense.purchaseType)) ...[
                          _Tag(
                            label: expense.purchaseType!,
                            color: colorScheme.tertiary,
                          ),
                          const SizedBox(width: 6),
                        ],
                        Builder(
                          builder: (context) {
                            final paid = expense.paymentAmount ?? 0;
                            final total = expense.expenceAmount ?? 0;
                            final (label, color) = paid <= 0
                                ? ('Unpaid', colorScheme.error)
                                : paid >= total
                                ? ('Paid', Colors.green)
                                : ('Partial', Colors.orange);
                            return _Tag(label: label, color: color);
                          },
                        ),
                      ],
                    ),
                    if (isRecurring) ...[
                      const SizedBox(height: 6),
                      _Tag(label: 'RECURRING', color: Colors.purple),
                    ],
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // Details card
          _DetailCard(
            title: 'Expense Details',
            icon: Icons.receipt_outlined,
            rows: [
              if (expense.date != null)
                _DetailRow(
                  icon: Icons.calendar_today_outlined,
                  label: 'Date',
                  value: DateFormat('dd MMM yyyy').format(expense.date!),
                ),
              if (_isValid(expenceType))
                _DetailRow(
                  icon: Icons.category_outlined,
                  label: 'Expense Type',
                  value: expenceType,
                ),
              if (_isValid(expense.purchaseType))
                _DetailRow(
                  icon: Icons.shopping_bag_outlined,
                  label: 'Purchase Type',
                  value: expense.purchaseType!,
                ),
              if (_isValid(expense.transactionType))
                _DetailRow(
                  icon: Icons.swap_horiz_rounded,
                  label: 'Transaction Type',
                  value: expense.transactionType!,
                ),
              if (_isValid(
                upiAppFor(expense.transactionType, expense.upiApp),
              ))
                _DetailRow(
                  icon: Icons.phone_android_rounded,
                  label: 'UPI App',
                  value: expense.upiApp!,
                ),
              if (_isValid(expense.transactionId))
                _DetailRow(
                  icon: Icons.tag_rounded,
                  label: 'Transaction ID',
                  value: expense.transactionId!,
                ),
            ],
          ),

          if (_isValid(expense.expenceFileUrl)) ...[
            const SizedBox(height: 16),
            _DetailCard(
              title: 'Attachment',
              icon: Icons.attach_file_rounded,
              rows: [_AttachmentRow(url: expense.expenceFileUrl!)],
            ),
          ],

          const SizedBox(height: 16),
          _PaymentDoneCard(
            expense: expense,
            payments: _decodePayments(expense.creditPaymentHistory),
            onAddPayment: _openAddPayment,
            onEditPayment: (index, entry) =>
                _openAddPayment(editingIndex: index, initialEntry: entry),
            onDeletePayment: _deletePayment,
            isPendingApproval: widget.isPendingApproval,
          ),
        ],
      ),
    );
  }
}

class _DetailCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final List<Widget> rows;

  const _DetailCard({
    required this.title,
    required this.icon,
    required this.rows,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final visibleRows = rows
        .whereType<_DetailRow>()
        .where((r) => true)
        .toList();
    if (visibleRows.isEmpty && rows.whereType<_AttachmentRow>().isEmpty) {
      return const SizedBox.shrink();
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: colorScheme.tertiary, size: 20),
              const SizedBox(width: 8),
              Text(
                title,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Divider(color: colorScheme.outline.withValues(alpha: 0.8), height: 1),
          const SizedBox(height: 16),
          ...rows,
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  const _DetailRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: colorScheme.onSurfaceVariant),
          const SizedBox(width: 12),
          SizedBox(
            width: 130,
            child: Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PaymentDoneCard extends StatelessWidget {
  final Expense expense;
  final List<Map<String, dynamic>> payments;
  final VoidCallback onAddPayment;

  /// Called when the user taps the edit icon on a payment row. The parent
  /// is expected to open the same Add/Edit Payment sheet pre-filled with
  /// the row's data so the user can change the amount, mode, etc.
  final void Function(int index, Map<String, dynamic> entry) onEditPayment;

  /// Called when the user taps the delete icon on a payment row. The
  /// parent owns the actual removal + recomputation of `payment_amount`.
  final void Function(int index, Map<String, dynamic> entry) onDeletePayment;

  final bool isPendingApproval;
  const _PaymentDoneCard({
    required this.expense,
    required this.payments,
    required this.onAddPayment,
    required this.onEditPayment,
    required this.onDeletePayment,
    required this.isPendingApproval,
  });

  /// Renders a payment entry for the timeline. `date` may be either a
  /// formatted string (legacy/dummy data) or an ISO-8601 string from the
  /// JSON column; we try to parse and fall back to the raw value.
  String _renderDate(dynamic raw) {
    if (raw == null) return '';
    if (raw is String) {
      // Try ISO-8601 first (new entries from Add Payment)
      final parsed = DateTime.tryParse(raw);
      if (parsed != null) {
        return DateFormat('dd MMM yyyy').format(parsed.toLocal());
      }
      return raw; // already formatted
    }
    return raw.toString();
  }

  String _renderAmount(dynamic raw) {
    if (raw == null) return '—';
    if (raw is num) {
      return '₹${NumberFormat('#,##0.00').format(raw)}';
    }
    return raw.toString();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final isCredit = expense.purchaseType?.toLowerCase() == 'credit';
    final showAddPayment =
        isCredit && (expense.expenceAmount ?? 0) > (expense.paymentAmount ?? 0);

    // Newest first — mirrors the previous dummy list order.
    final orderedPayments = payments.reversed.toList();

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.payments_outlined,
                color: colorScheme.tertiary,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Payment Done',
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                '₹${NumberFormat('#,##0.00').format(expense.paymentAmount ?? 0)}',
                style: textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: colorScheme.primary,
                ),
              ),
            ],
          ),
          if (isCredit) ...[
            const SizedBox(height: 12),
            Divider(
              color: colorScheme.outline.withValues(alpha: 0.8),
              height: 1,
            ),
            const SizedBox(height: 12),
            if (showAddPayment) ...[
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () {
                    if (isPendingApproval) {
                      ToastService.show(
                        'Cannot add payment while the expense is awaiting approval.',
                        type: ToastType.error,
                      );
                      return;
                    }
                    if (!Globals.checkInternetWithToast()) return;
                    onAddPayment();
                  },
                  icon: const Icon(Icons.add_circle_outline, size: 18),
                  label: const Text('Add Payment'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: colorScheme.primary,
                    foregroundColor: colorScheme.onPrimary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    elevation: 0,
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            ...orderedPayments.asMap().entries.map((entry) {
              final i = entry.key;
              final p = entry.value;
              // `orderedPayments` is `payments.reversed` — the index `i` is
              // the visual position (newest first), but the on-disk index
              // for edit/delete is `payments.length - 1 - i`.
              final onDiskIndex = payments.length - 1 - i;
              final isLast = i == orderedPayments.length - 1;
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Timeline spine
                    SizedBox(
                      width: 24,
                      child: Column(
                        children: [
                          Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                              color: colorScheme.primary,
                              shape: BoxShape.circle,
                            ),
                          ),
                          if (!isLast)
                            Expanded(
                              child: Container(
                                width: 2,
                                color: colorScheme.primary.withValues(
                                  alpha: 0.2,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(bottom: isLast ? 0 : 16),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _renderDate(p['date']),
                                    style: textTheme.bodySmall?.copyWith(
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: colorScheme.primary.withValues(
                                            alpha: 0.08,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            4,
                                          ),
                                          border: Border.all(
                                            color: colorScheme.primary
                                                .withValues(alpha: 0.2),
                                          ),
                                        ),
                                        child: Text(
                                          p['mode']?.toString() ?? '',
                                          style: textTheme.bodySmall?.copyWith(
                                            color: colorScheme.primary,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          p['note']?.toString() ?? '',
                                          style: textTheme.bodySmall?.copyWith(
                                            color: colorScheme.onSurfaceVariant,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            // Right column: amount on top, edit + delete
                            // icon buttons below.
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  _renderAmount(p['amount']),
                                  style: textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.bold,
                                    color: colorScheme.onSurface,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      // Use IconButton directly so it
                                      // brings its own click-cursor
                                      // MouseRegion (the previous
                                      // custom _PaymentRowIconButton
                                      // was losing the cursor to an
                                      // ancestor text-cursor region).
                                      onPressed: isPendingApproval
                                          ? null
                                          : () => onEditPayment(onDiskIndex, p),
                                      icon: Icon(
                                        Icons.edit_outlined,
                                        size: 18,
                                        color: isPendingApproval
                                            ? colorScheme.onSurface.withValues(
                                                alpha: 0.3,
                                              )
                                            : colorScheme.primary,
                                      ),
                                      tooltip: isPendingApproval
                                          ? null
                                          : 'Edit payment',
                                      padding: const EdgeInsets.all(6),
                                      constraints: const BoxConstraints(),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                    const SizedBox(width: 4),
                                    IconButton(
                                      onPressed: isPendingApproval
                                          ? null
                                          : () =>
                                                onDeletePayment(onDiskIndex, p),
                                      icon: Icon(
                                        Icons.delete_outline_rounded,
                                        size: 18,
                                        color: isPendingApproval
                                            ? colorScheme.onSurface.withValues(
                                                alpha: 0.3,
                                              )
                                            : colorScheme.error,
                                      ),
                                      tooltip: isPendingApproval
                                          ? null
                                          : 'Delete payment',
                                      padding: const EdgeInsets.all(6),
                                      constraints: const BoxConstraints(),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
        ],
      ),
    );
  }
}

class _AttachmentRow extends StatelessWidget {
  final String url;
  const _AttachmentRow({required this.url});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final lower = url.toLowerCase();
    final isImage =
        lower.contains('.jpg') ||
        lower.contains('.jpeg') ||
        lower.contains('.png');
    final icon = isImage ? Icons.image_outlined : Icons.picture_as_pdf_outlined;
    final label = isImage ? 'Image' : 'PDF';

    return Row(
      children: [
        Icon(icon, size: 18, color: colorScheme.onSurfaceVariant),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            'Attached File ($label)',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        ElevatedButton.icon(
          onPressed: () => openFileViewer(context, url, title: 'Attachment'),
          icon: const Icon(Icons.visibility_outlined, size: 16),
          label: const Text('View'),
          style: ElevatedButton.styleFrom(
            backgroundColor: colorScheme.primary,
            foregroundColor: colorScheme.onPrimary,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
            elevation: 0,
          ),
        ),
      ],
    );
  }
}

class _Tag extends StatelessWidget {
  final String label;
  final Color color;
  const _Tag({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}
