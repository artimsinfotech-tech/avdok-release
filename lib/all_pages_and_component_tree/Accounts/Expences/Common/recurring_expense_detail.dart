import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:drift/drift.dart' hide Column;
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../services/globals.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/file_viewer.dart';
import 'upi_apps.dart';

class RecurringExpenseDetail extends StatelessWidget {
  final RecurringExpenseHeader header;

  const RecurringExpenseDetail({super.key, required this.header});

  bool _isValid(String? value) {
    if (value == null) return false;
    final t = value.trim();
    return t.isNotEmpty && t.toUpperCase() != 'N/A';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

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
              border: Border.all(color: colorScheme.outline.withValues(alpha: 0.8)),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 32,
                  backgroundColor: Colors.purple.withValues(alpha: 0.1),
                  child: const Icon(Icons.repeat_rounded, color: Colors.purple, size: 30),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    header.recuringName ?? 'Recurring Expense',
                    style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.purple.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.purple.withValues(alpha: 0.3)),
                  ),
                  child: Text(
                    'RECURRING',
                    style: textTheme.labelSmall?.copyWith(
                      color: Colors.purple,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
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
                value: header.recurringType ?? 'Monthly',
              ),
              if ((header.recurringType == null || header.recurringType == 'Monthly') && header.recuringExpenceRenewDayOfMonth != null)
                _DetailRow(
                  icon: Icons.autorenew_rounded,
                  label: 'Renew Day',
                  value: 'Day ${header.recuringExpenceRenewDayOfMonth} of every month',
                ),
              if (header.recurringType == 'Weekly' && header.recuringExpenceRenewDayOfWeek != null)
                _DetailRow(
                  icon: Icons.autorenew_rounded,
                  label: 'Renew Day',
                  value: () {
                    final raw = header.recuringExpenceRenewDayOfWeek!;
                    try {
                      final parsed = jsonDecode(raw);
                      if (parsed is List) {
                        return 'Every ${parsed.join(", ")}';
                      } else if (parsed is String) {
                        return 'Every $parsed';
                      }
                    } catch (_) {}
                    return 'Every $raw';
                  }(),
                ),
              if (header.recuringExpenceStopDate != null)
                _DetailRow(
                  icon: Icons.event_busy_outlined,
                  label: 'Renew Upto',
                  value: (header.recurringType == null || header.recurringType == 'Monthly')
                      ? DateFormat('MMMM yyyy').format(header.recuringExpenceStopDate!)
                      : DateFormat('dd MMMM yyyy').format(header.recuringExpenceStopDate!),
                ),
              if (_isValid(header.recuringExpenceDetails))
                _DetailRow(
                  icon: Icons.notes_rounded,
                  label: 'Details',
                  value: header.recuringExpenceDetails!,
                ),
            ],
          ),
          const SizedBox(height: 16),

          // Payment card + linked expenses (via StreamBuilder)
          StreamBuilder<List<Expense>>(
            stream: () {
              final db = AppDatabase.instance;
              final firmId = Globals.firmDetails?.id;
              final q = db.select(db.expenses)
                ..where((t) =>
                    t.recurringExpenseHeaderId.equals(header.id) &
                    t.rowDeleted.equals(false))
                ..orderBy([(t) => OrderingTerm.desc(t.date)]);
              if (firmId != null) q.where((t) => t.firmId.equals(firmId));
              return q.watch();
            }(),
            builder: (context, snapshot) {
              final expenses = snapshot.data ?? [];

              final theme = Theme.of(context);
              final colorScheme = theme.colorScheme;
              final textTheme = theme.textTheme;

              // Delete is only exposed to admins (regular admin or admin advocate).
              final isAdmin = Globals.userDetails?.admin == true ||
                  Globals.userDetails?.adminAdvocate == true;

              // Payment card — show amount from header, fallback to first entry if available
              final recurringAmount = header.recuringAmount ?? (expenses.isNotEmpty ? expenses.first.expenceAmount : null);
              final totalPaid = expenses.fold<double>(0, (sum, e) => sum + (e.expenceAmount ?? 0));

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Payment card with amount
                  _DetailCard(
                    title: 'Payment',
                    icon: Icons.payments_outlined,
                    rows: [
                      if (recurringAmount != null)
                        _DetailRow(
                          icon: Icons.currency_rupee_rounded,
                          label: 'Recurring Amount',
                          value: '₹${NumberFormat('#,##0.00').format(recurringAmount)}',
                        ),
                      if (_isValid(header.transactionType))
                        _DetailRow(
                          icon: Icons.swap_horiz_rounded,
                          label: 'Transaction Type',
                          value: header.transactionType!,
                        ),
                      if (_isValid(
                        upiAppFor(header.transactionType, header.upiApp),
                      ))
                        _DetailRow(
                          icon: Icons.phone_android_rounded,
                          label: 'UPI App',
                          value: header.upiApp!,
                        ),
                    ],
                  ),
                  if (_isValid(header.fileUploadUrl)) ...[
                    const SizedBox(height: 16),
                    _DetailCard(
                      title: 'Attachment',
                      icon: Icons.attach_file_rounded,
                      rows: [_AttachmentRow(url: header.fileUploadUrl!)],
                    ),
                  ],
                  const SizedBox(height: 16),
                    Container(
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
                              Icon(Icons.payments_outlined, color: colorScheme.tertiary, size: 20),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text('Payment History', style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                              ),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text('${expenses.length} entries', style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant)),
                                  Text(
                                    'Paid: ₹${NumberFormat('#,##0.00').format(totalPaid)}',
                                    style: textTheme.bodySmall?.copyWith(color: Colors.green, fontWeight: FontWeight.w600),
                                  ),
                                ],
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Divider(color: colorScheme.outline.withValues(alpha: 0.8), height: 1),
                          const SizedBox(height: 12),
                          if (expenses.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              child: Center(
                                child: Column(
                                  children: [
                                    Icon(Icons.receipt_long_outlined, size: 36, color: colorScheme.onSurfaceVariant.withValues(alpha: 0.3)),
                                    const SizedBox(height: 8),
                                    Text('No payments done yet', style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant.withValues(alpha: 0.5))),
                                  ],
                                ),
                              ),
                            )
                          else
                          ...expenses.asMap().entries.map((entry) {
                            final i = entry.key;
                            final e = entry.value;
                            final isLast = i == expenses.length - 1;
                            return IntrinsicHeight(
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SizedBox(
                                    width: 24,
                                    child: Column(
                                      children: [
                                        Container(
                                          width: 10, height: 10,
                                          decoration: BoxDecoration(color: colorScheme.primary, shape: BoxShape.circle),
                                        ),
                                        if (!isLast)
                                          Expanded(child: Container(width: 2, color: colorScheme.primary.withValues(alpha: 0.2))),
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
                                                  e.date != null ? DateFormat('dd MMM yyyy').format(e.date!) : 'No date',
                                                  style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                                                ),
                                                if (e.expenceNumber != null) ...[
                                                  const SizedBox(height: 2),
                                                  Text(
                                                    e.expenceNumber!,
                                                    style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant, fontWeight: FontWeight.w500),
                                                  ),
                                                ],
                                                if (e.transactionType != null) ...[
                                                  const SizedBox(height: 4),
                                                  Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                    decoration: BoxDecoration(
                                                      color: colorScheme.primary.withValues(alpha: 0.08),
                                                      borderRadius: BorderRadius.circular(4),
                                                      border: Border.all(color: colorScheme.primary.withValues(alpha: 0.2)),
                                                    ),
                                                    child: Text(
                                                      upiAppFor(e.transactionType, e.upiApp) != null
                                                          ? '${e.transactionType!} · ${e.upiApp!}'
                                                          : e.transactionType!,
                                                      style: textTheme.bodySmall?.copyWith(color: colorScheme.primary, fontWeight: FontWeight.w600),
                                                    ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                          Text(
                                            '₹${NumberFormat('#,##0.00').format(e.expenceAmount ?? 0)}',
                                            style: textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.bold, color: colorScheme.error),
                                          ),
                                          const SizedBox(width: 16),
                                          if (isAdmin)
                                            IconButton(
                                              onPressed: () async {
                                                final confirmed = await ConfirmationDialog.show(
                                                  context: context,
                                                  title: 'Delete Entry',
                                                  message: 'Delete this payment entry? This cannot be undone.',
                                                  confirmText: 'Delete',
                                                  isDestructive: true,
                                                  icon: Icons.delete_outline_rounded,
                                                  onConfirm: () {},
                                                );
                                                if (confirmed == true && context.mounted) {
                                                  await LocalToCloud.syncData(
                                                    context: context,
                                                    ops: [SyncOp(tableName: 'expenses', type: SyncType.delete, description: 'Deleted recurring expense entry', data: {'id': e.id})],
                                                    popOnSuccess: false,
                                                  );
                                                  if (context.mounted) ToastService.show('Entry deleted');
                                                }
                                              },
                                              icon: Icon(Icons.delete_outline_rounded, size: 18, color: colorScheme.error),
                                              tooltip: 'Delete',
                                              padding: const EdgeInsets.all(8),
                                              constraints: const BoxConstraints(),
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
                      ),
                    ),
                ],     // closes outer Column children
              );
            },
          ),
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
    final isImage = lower.contains('.jpg') || lower.contains('.jpeg') || lower.contains('.png');
    final icon = isImage ? Icons.image_outlined : Icons.picture_as_pdf_outlined;
    final label = isImage ? 'Image' : 'PDF';

    return Row(
      children: [
        Icon(icon, size: 18, color: colorScheme.onSurfaceVariant),
        const SizedBox(width: 12),
        Expanded(
          child: Text('Attached File ($label)',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant, fontWeight: FontWeight.w500)),
        ),
        ElevatedButton.icon(
          onPressed: () => openFileViewer(context, url, title: 'Attachment'),
          icon: const Icon(Icons.visibility_outlined, size: 16),
          label: const Text('View'),
          style: ElevatedButton.styleFrom(
            backgroundColor: colorScheme.primary,
            foregroundColor: colorScheme.onPrimary,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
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

  const _DetailCard({required this.title, required this.icon, required this.rows});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final visible = rows.whereType<_DetailRow>().toList();
    if (visible.isEmpty) return const SizedBox.shrink();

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
              Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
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

  const _DetailRow({required this.icon, required this.label, required this.value});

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
            width: 160,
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
              style: theme.textTheme.bodyMedium?.copyWith(color: colorScheme.onSurface),
            ),
          ),
        ],
      ),
    );
  }
}
