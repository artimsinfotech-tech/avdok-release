import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import '../../../Global/widgets/file_viewer.dart';

/// Approval detail card for both `expenses` and `recurring_expense_header` tables.
/// Mirrors the UI of ExpenseDetail and RecurringExpenseDetail.
///
/// When [showAllFields] is true (e.g. delete-type approvals), every field
/// defined for the table is rendered even if the value is empty — missing
/// values display as `N/A`. By default, empty fields are hidden.
class ExpenseDetailContent extends StatelessWidget {
  final Map<String, dynamic> data;
  final Map<String, dynamic>? oldData;
  final bool isRecurring;
  final bool showAllFields;

  const ExpenseDetailContent({
    super.key,
    required this.data,
    this.oldData,
    this.isRecurring = false,
    this.showAllFields = false,
  });

  /// Whether a row for [key] should be rendered. In `showAllFields` mode
  /// every field is rendered, so this is true for all known columns.
  bool _shouldShow(String key) {
    if (showAllFields) return true;
    return _isValid(data[key]);
  }

  bool _isChanged(String key) {
    if (oldData == null) return false;
    return data[key]?.toString() != oldData![key]?.toString();
  }

  bool _isValid(dynamic v) {
    if (v == null) return false;
    final s = v.toString().trim();
    return s.isNotEmpty && s.toUpperCase() != 'N/A';
  }

  String _fmt(dynamic v) {
    if (v == null) return 'N/A';
    final s = v.toString();
    if (s.isEmpty) return 'N/A';
    final dt = DateTime.tryParse(s);
    if (dt != null) return DateFormat('dd MMM yyyy').format(dt);
    return s;
  }

  String _fmtAmount(dynamic v) {
    if (v == null) return 'N/A';
    final d = double.tryParse(v.toString());
    if (d == null) return v.toString();
    return '₹${NumberFormat('#,##0.00').format(d)}';
  }

  String _fmtDaysOfWeek(dynamic v) {
    if (v == null) return 'N/A';
    try {
      final parsed = jsonDecode(v.toString());
      if (parsed is List) return 'Every ${parsed.join(", ")}';
      if (parsed is String) return 'Every $parsed';
    } catch (_) {}
    return 'Every $v';
  }

  Map<String, dynamic>? _paymentDetailsFrom(Map<String, dynamic>? source) {
    final value = source?['_payment_approval_details'];
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }

  Map<String, dynamic>? _paymentEntryFrom(Map<String, dynamic>? details) {
    final value = details?['payment_entry'];
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }

  bool _isPaymentDetailChanged(String key) {
    final current = _paymentDetailsFrom(data);
    final previous = _paymentDetailsFrom(oldData);
    if (previous == null) return false;
    return current?[key]?.toString() != previous[key]?.toString();
  }

  bool _isPaymentEntryChanged(String key) {
    final current = _paymentEntryFrom(_paymentDetailsFrom(data));
    final previous = _paymentEntryFrom(_paymentDetailsFrom(oldData));
    if (previous == null) return current != null;
    return current?[key]?.toString() != previous[key]?.toString();
  }

  Widget _buildPaymentApprovalContent(Map<String, dynamic> details) {
    final entry = _paymentEntryFrom(details);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _DetailCard(
          title: 'Expense Summary',
          icon: Icons.summarize_outlined,
          rows: [
            _DetailRow(
              icon: Icons.description_outlined,
              label: 'Description',
              value: _fmt(details['expense_description']),
              isChanged: _isPaymentDetailChanged('expense_description'),
            ),
            _DetailRow(
              icon: Icons.numbers_outlined,
              label: 'Expense Number',
              value: _fmt(details['expence_number']),
              isChanged: _isPaymentDetailChanged('expence_number'),
            ),
            _DetailRow(
              icon: Icons.currency_rupee_rounded,
              label: 'Purchase Amount',
              value: _fmtAmount(details['purchase_amount']),
              isChanged: _isPaymentDetailChanged('purchase_amount'),
            ),
            _DetailRow(
              icon: Icons.payments_outlined,
              label: 'Paid So Far',
              value: _fmtAmount(details['paid_so_far']),
              isChanged: _isPaymentDetailChanged('paid_so_far'),
            ),
            _DetailRow(
              icon: Icons.pending_actions_outlined,
              label: 'Pending Amount',
              value: _fmtAmount(details['pending_amount']),
              isChanged: _isPaymentDetailChanged('pending_amount'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _DetailCard(
          title: 'Payment Details',
          icon: Icons.receipt_long_outlined,
          rows: [
            _DetailRow(
              icon: Icons.edit_note_outlined,
              label: 'Action',
              value: _fmt(details['payment_action']),
              isChanged: _isPaymentDetailChanged('payment_action'),
            ),
            if (entry != null) ...[
              _DetailRow(
                icon: Icons.calendar_today_outlined,
                label: 'Payment Date',
                value: _fmt(entry['date']),
                isChanged: _isPaymentEntryChanged('date'),
              ),
              _DetailRow(
                icon: Icons.swap_horiz_rounded,
                label: 'Transaction Type',
                value: _fmt(entry['mode']),
                isChanged: _isPaymentEntryChanged('mode'),
              ),
              _DetailRow(
                icon: Icons.notes_outlined,
                label: 'Payment Description',
                value: _fmt(entry['note']),
                isChanged: _isPaymentEntryChanged('note'),
              ),
              _DetailRow(
                icon: Icons.currency_rupee_rounded,
                label: 'Paid Amount',
                value: _fmtAmount(entry['amount']),
                isChanged: _isPaymentEntryChanged('amount'),
              ),
            ],
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    if (!isRecurring) {
      final paymentDetails = _paymentDetailsFrom(data);
      if (paymentDetails != null) {
        return _buildPaymentApprovalContent(paymentDetails);
      }

      // ── Normal Expense ──────────────────────────────────────────────────
      final expenceType = _isValid(data['recurring_expense_header_id'])
          ? 'Recurring'
          : 'Normal';
      final paid =
          double.tryParse(data['payment_amount']?.toString() ?? '') ?? 0;
      final total =
          double.tryParse(data['expence_amount']?.toString() ?? '') ?? 0;
      final (statusLabel, statusColor) = paid <= 0
          ? ('Unpaid', colorScheme.error)
          : paid >= total
          ? ('Paid', Colors.green)
          : ('Partial', Colors.orange);

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Header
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
                    Icons.money_off_rounded,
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
                        data['expence_details']?.toString() ??
                            data['expence_number']?.toString() ??
                            'Expense',
                        style: textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (_isValid(data['expence_number'])) ...[
                        const SizedBox(height: 4),
                        Text(
                          data['expence_number'].toString(),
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
                      _fmtAmount(data['expence_amount']),
                      style: textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.error,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_isValid(data['purchase_type'])) ...[
                          _Tag(
                            label: data['purchase_type'].toString(),
                            color: colorScheme.tertiary,
                            isChanged: _isChanged('purchase_type'),
                          ),
                          const SizedBox(width: 6),
                        ],
                        _Tag(label: statusLabel, color: statusColor),
                      ],
                    ),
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
              if (_shouldShow('date'))
                _DetailRow(
                  icon: Icons.calendar_today_outlined,
                  label: 'Date',
                  value: _fmt(data['date']),
                  isChanged: _isChanged('date'),
                ),
              _DetailRow(
                icon: Icons.category_outlined,
                label: 'Expense Type',
                value: expenceType,
              ),
              if (_shouldShow('purchase_type'))
                _DetailRow(
                  icon: Icons.shopping_bag_outlined,
                  label: 'Purchase Type',
                  value: data['purchase_type'].toString(),
                  isChanged: _isChanged('purchase_type'),
                ),
              if (_shouldShow('transaction_type'))
                _DetailRow(
                  icon: Icons.swap_horiz_rounded,
                  label: 'Transaction Type',
                  value: data['transaction_type'].toString(),
                  isChanged: _isChanged('transaction_type'),
                ),
              if (_shouldShow('upi_app'))
                _DetailRow(
                  icon: Icons.phone_android_rounded,
                  label: 'UPI App',
                  value: data['upi_app'].toString(),
                  isChanged: _isChanged('upi_app'),
                ),
              if (_shouldShow('transaction_id'))
                _DetailRow(
                  icon: Icons.tag_rounded,
                  label: 'Transaction ID',
                  value: data['transaction_id'].toString(),
                  isChanged: _isChanged('transaction_id'),
                ),
            ],
          ),
          const SizedBox(height: 16),

          // Payment Done card
          Container(
            decoration: BoxDecoration(
              color: colorScheme.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: colorScheme.outline.withValues(alpha: 0.4),
              ),
              boxShadow: [
                BoxShadow(
                  color: colorScheme.shadow.withValues(alpha: 0.02),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerHighest.withValues(
                      alpha: 0.3,
                    ),
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(12),
                      topRight: Radius.circular(12),
                    ),
                    border: Border(
                      bottom: BorderSide(
                        color: colorScheme.outline.withValues(alpha: 0.2),
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.payments_outlined,
                        size: 20,
                        color: colorScheme.primary,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Payment Done',
                          style: textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: colorScheme.onSurface,
                          ),
                        ),
                      ),
                      Text(
                        _fmtAmount(data['payment_amount']),
                        style: textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: colorScheme.primary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          if (showAllFields || _isValid(data['expence_file_url'])) ...[
            const SizedBox(height: 16),
            _DetailCard(
              title: 'Attachment',
              icon: Icons.attach_file_rounded,
              rows: [
                _AttachmentRow(url: data['expence_file_url']?.toString() ?? ''),
              ],
            ),
          ],
        ],
      );
    }

    // ── Recurring Expense Header ────────────────────────────────────────────
    final hasMonthlyDay = _shouldShow('recuring_expence_renew_day_of_month');
    final hasWeeklyDay = _shouldShow('recuring_expence_renew_day_of_week');
    final recurringType =
        (data['recurring_type']?.toString() ??
                (hasMonthlyDay
                    ? 'Monthly'
                    : hasWeeklyDay
                    ? 'Weekly'
                    : 'Monthly'))
            .toString();
    final recurringAmount = data['recuring_amount'];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Header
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
                backgroundColor: Colors.purple.withValues(alpha: 0.1),
                child: const Icon(
                  Icons.repeat_rounded,
                  color: Colors.purple,
                  size: 30,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  data['recuring_name']?.toString() ?? 'Recurring Expense',
                  style: textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              _Tag(label: 'RECURRING', color: Colors.purple),
            ],
          ),
        ),
        const SizedBox(height: 20),

        // Schedule card
        _DetailCard(
          title: 'Schedule',
          icon: Icons.schedule_rounded,
          rows: [
            _DetailRow(
              icon: Icons.repeat_one_rounded,
              label: 'Recurring Type',
              value: recurringType,
              isChanged: _isChanged('recurring_type'),
            ),
            if ((recurringType == 'Monthly') &&
                _shouldShow('recuring_expence_renew_day_of_month'))
              _DetailRow(
                icon: Icons.autorenew_rounded,
                label: 'Renew Day',
                value:
                    'Day ${data['recuring_expence_renew_day_of_month']} of every month',
                isChanged: _isChanged('recuring_expence_renew_day_of_month'),
              ),
            if (recurringType == 'Weekly' &&
                _shouldShow('recuring_expence_renew_day_of_week'))
              _DetailRow(
                icon: Icons.autorenew_rounded,
                label: 'Renew Day',
                value: _fmtDaysOfWeek(
                  data['recuring_expence_renew_day_of_week'],
                ),
                isChanged: _isChanged('recuring_expence_renew_day_of_week'),
              ),
            if (_shouldShow('recuring_expence_stop_date'))
              _DetailRow(
                icon: Icons.event_busy_outlined,
                label: 'Renew Upto',
                value: recurringType == 'Monthly'
                    ? (() {
                        final dt = DateTime.tryParse(
                          data['recuring_expence_stop_date'].toString(),
                        );
                        return dt != null
                            ? DateFormat('MMMM yyyy').format(dt)
                            : _fmt(data['recuring_expence_stop_date']);
                      })()
                    : _fmt(data['recuring_expence_stop_date']),
                isChanged: _isChanged('recuring_expence_stop_date'),
              ),
            if (_shouldShow('recuring_expence_details'))
              _DetailRow(
                icon: Icons.notes_rounded,
                label: 'Details',
                value: data['recuring_expence_details'].toString(),
                isChanged: _isChanged('recuring_expence_details'),
              ),
          ],
        ),
        const SizedBox(height: 16),

        // Payment card
        _DetailCard(
          title: 'Payment',
          icon: Icons.payments_outlined,
          rows: [
            if (showAllFields || _isValid(recurringAmount))
              _DetailRow(
                icon: Icons.currency_rupee_rounded,
                label: 'Recurring Amount',
                value: _fmtAmount(recurringAmount),
                isChanged: _isChanged('recuring_amount'),
              ),
            if (_shouldShow('transaction_type'))
              _DetailRow(
                icon: Icons.swap_horiz_rounded,
                label: 'Transaction Type',
                value: data['transaction_type'].toString(),
                isChanged: _isChanged('transaction_type'),
              ),
            if (_shouldShow('upi_app'))
              _DetailRow(
                icon: Icons.phone_android_rounded,
                label: 'UPI App',
                value: data['upi_app'].toString(),
                isChanged: _isChanged('upi_app'),
              ),
          ],
        ),

        if (showAllFields || _isValid(data['file_upload_url'])) ...[
          const SizedBox(height: 16),
          _DetailCard(
            title: 'Attachment',
            icon: Icons.attach_file_rounded,
            rows: [
              _AttachmentRow(url: data['file_upload_url']?.toString() ?? ''),
            ],
          ),
        ],
      ],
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
    final visible = rows.whereType<_DetailRow>().toList();
    if (visible.isEmpty && rows.whereType<_AttachmentRow>().isEmpty) {
      return const SizedBox.shrink();
    }
    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.4)),
        boxShadow: [
          BoxShadow(
            color: colorScheme.shadow.withValues(alpha: 0.02),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(12),
                topRight: Radius.circular(12),
              ),
              border: Border(
                bottom: BorderSide(
                  color: colorScheme.outline.withValues(alpha: 0.2),
                ),
              ),
            ),
            child: Row(
              children: [
                Icon(icon, size: 20, color: colorScheme.primary),
                const SizedBox(width: 12),
                Text(
                  title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: rows,
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final bool isChanged;
  const _DetailRow({
    required this.icon,
    required this.label,
    required this.value,
    this.isChanged = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: isChanged ? const EdgeInsets.all(8) : null,
        decoration: isChanged
            ? BoxDecoration(
                color: colorScheme.primaryContainer.withValues(alpha: 0.3),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: colorScheme.primary.withValues(alpha: 0.3),
                ),
              )
            : null,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 18, color: colorScheme.onSurfaceVariant),
            const SizedBox(width: 12),
            SizedBox(
              width: 160,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Expanded(
                    child: Text(
                      label,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  if (isChanged) ...[
                    const SizedBox(width: 4),
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Icon(
                        Icons.circle,
                        size: 6,
                        color: colorScheme.primary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Expanded(
              child: Text(
                value.isNotEmpty ? value : 'N/A',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurface,
                  fontWeight: isChanged ? FontWeight.w600 : FontWeight.normal,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  final String label;
  final Color color;
  final bool isChanged;
  const _Tag({
    required this.label,
    required this.color,
    this.isChanged = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isChanged ? color : color.withValues(alpha: 0.3),
          width: isChanged ? 2 : 1,
        ),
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
