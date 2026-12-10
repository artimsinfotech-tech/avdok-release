import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../../../Global/toast/toast_service.dart';
import 'upi_apps.dart';

class ExpenseCard extends StatelessWidget {
  final String id;
  final String? expenceNumber;
  final String? expenceDetails;
  final double? expenceAmount;
  final DateTime? date;
  final String? expenceType;
  final String? purchaseType;
  final String? transactionType;
  final String? upiApp;
  final double? paymentAmount;
  final bool recurringExpense;
  final bool isSelected;
  final bool isPendingApproval;
  final bool showEdit;
  final bool showDelete;
  final VoidCallback onTap;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  const ExpenseCard({
    super.key,
    required this.id,
    this.expenceNumber,
    this.expenceDetails,
    this.expenceAmount,
    this.date,
    this.expenceType,
    this.purchaseType,
    this.transactionType,
    this.upiApp,
    this.paymentAmount,
    this.recurringExpense = false,
    required this.isSelected,
    this.isPendingApproval = false,
    this.showEdit = false,
    this.showDelete = false,
    required this.onTap,
    this.onEdit,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    final paid = paymentAmount ?? 0;
    final total = expenceAmount ?? 0;
    final (statusLabel, statusColor) = paid <= 0
        ? ('Unpaid', colorScheme.error)
        : paid >= total
        ? ('Paid', Colors.green)
        : ('Partial', Colors.orange);

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWideCard = constraints.maxWidth >= AppBreakpoints.compact;
        return InkWell(
          onTap: onTap,
          mouseCursor: SystemMouseCursors.click,
          hoverColor: Colors.transparent,
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            margin: EdgeInsets.only(bottom: 14),
            padding: EdgeInsets.only(left: 16, top: 16, right: 16),
            decoration: BoxDecoration(
              color: Theme.of(
                context,
              ).colorScheme.outline.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isSelected
                    ? colorScheme.tertiary
                    : colorScheme.outline.withValues(alpha: 0.8),
                width: isSelected ? 2 : 1,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 24,
                      backgroundColor: colorScheme.error.withValues(alpha: 0.1),
                      child: Icon(
                        recurringExpense
                            ? Icons.repeat_rounded
                            : Icons.money_off_rounded,
                        color: colorScheme.error,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              if (expenceNumber != null) ...[
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: colorScheme.primary.withValues(
                                      alpha: 0.08,
                                    ),
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(
                                      color: colorScheme.primary.withValues(
                                        alpha: 0.2,
                                      ),
                                    ),
                                  ),
                                  child: Text(
                                    expenceNumber!,
                                    style: textTheme.labelSmall?.copyWith(
                                      color: colorScheme.primary,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                              const Spacer(),
                              if (expenceAmount != null)
                                Text(
                                  '₹${NumberFormat('#,##0.00').format(expenceAmount)}',
                                  style: textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.bold,
                                    color: colorScheme.error,
                                  ),
                                ),
                            ],
                          ),
                          if (expenceDetails != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              expenceDetails!,
                              style: textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                          const SizedBox(height: 6),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  if (date != null) ...[
                                    Icon(
                                      Icons.calendar_today_outlined,
                                      size: 13,
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      DateFormat('dd MMM yyyy').format(date!),
                                      style: textTheme.bodySmall?.copyWith(
                                        color: colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: [
                                  if (purchaseType != null &&
                                      purchaseType!.isNotEmpty)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: colorScheme.tertiary.withValues(
                                          alpha: 0.1,
                                        ),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color: colorScheme.tertiary
                                              .withValues(alpha: 0.3),
                                        ),
                                      ),
                                      child: Text(
                                        purchaseType!,
                                        style: textTheme.bodySmall?.copyWith(
                                          color: colorScheme.tertiary,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ...paymentTags(
                                    context,
                                    transactionType: transactionType,
                                    upiApp: upiApp,
                                  ),
                                  if (expenceType != null &&
                                      expenceType!.isNotEmpty)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: colorScheme.primary.withValues(
                                          alpha: 0.08,
                                        ),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color: colorScheme.primary.withValues(
                                            alpha: 0.3,
                                          ),
                                        ),
                                      ),
                                      child: Text(
                                        expenceType!,
                                        style: textTheme.bodySmall?.copyWith(
                                          color: colorScheme.primary,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  if (recurringExpense)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.purple.withValues(
                                          alpha: 0.08,
                                        ),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color: Colors.purple.withValues(
                                            alpha: 0.3,
                                          ),
                                        ),
                                      ),
                                      child: Text(
                                        'Recurring',
                                        style: textTheme.bodySmall?.copyWith(
                                          color: Colors.purple,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  if (isPendingApproval)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.orange.withValues(
                                          alpha: 0.1,
                                        ),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color: Colors.orange.withValues(
                                            alpha: 0.3,
                                          ),
                                        ),
                                      ),
                                      child: Text(
                                        'Pending',
                                        style: textTheme.bodySmall?.copyWith(
                                          color: Colors.orange.shade700,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: statusColor.withValues(alpha: 0.1),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: statusColor.withValues(
                                          alpha: 0.3,
                                        ),
                                      ),
                                    ),
                                    child: Text(
                                      statusLabel,
                                      style: textTheme.bodySmall?.copyWith(
                                        color: statusColor,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if ((showEdit && onEdit != null) ||
                    (showDelete && onDelete != null)) ...[
                  const SizedBox(height: 12),
                  Divider(height: 1, color: colorScheme.outline),
                  if (isWideCard) const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (showEdit && onEdit != null)
                        IconButton(
                          // IconButton ships with its own click-cursor
                          // MouseRegion, so leave the previous
                          // GestureDetector wrapper off (it was
                          // shadowing the cursor and breaking the
                          // hand-pointer hover effect).
                          onPressed: isPendingApproval
                              ? () => ToastService.show(
                                  'Cannot edit while a request is pending approval',
                                  type: ToastType.error,
                                )
                              : onEdit,
                          icon: Icon(
                            Icons.edit_outlined,
                            size: 18,
                            color: isPendingApproval
                                ? colorScheme.onSurface.withValues(alpha: 0.3)
                                : colorScheme.primary,
                          ),
                          tooltip: isPendingApproval ? null : 'Edit',
                          padding: const EdgeInsets.all(6),
                          constraints: const BoxConstraints(),
                        ),
                      if (showDelete && onDelete != null)
                        IconButton(
                          onPressed: isPendingApproval
                              ? () => ToastService.show(
                                  'Cannot delete while a request is pending approval',
                                  type: ToastType.error,
                                )
                              : onDelete,
                          icon: Icon(
                            Icons.delete_outline_rounded,
                            size: 18,
                            color: isPendingApproval
                                ? colorScheme.onSurface.withValues(alpha: 0.3)
                                : colorScheme.error,
                          ),
                          tooltip: isPendingApproval ? null : 'Delete',
                          padding: const EdgeInsets.all(6),
                          constraints: const BoxConstraints(),
                        ),
                    ],
                  ),
                  if (isWideCard) const SizedBox(height: 10),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
