import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../../../Global/toast/toast_service.dart';
import 'upi_apps.dart';

class RecurringExpenseCard extends StatelessWidget {
  final String id;
  final String? recuringName;
  final double? expenceAmount;
  final double? paymentAmount;
  final int? renewDayOfMonth;
  final DateTime? stopDate;
  final String? recurringType;
  final String? renewDayOfWeek;
  final String? transactionType;
  final String? upiApp;
  final bool isSelected;
  final bool isPendingApproval;
  final bool showEdit;
  final bool showDelete;
  final VoidCallback onTap;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  const RecurringExpenseCard({
    super.key,
    required this.id,
    this.recuringName,
    this.expenceAmount,
    this.paymentAmount,
    this.renewDayOfMonth,
    this.stopDate,
    this.recurringType,
    this.renewDayOfWeek,
    this.transactionType,
    this.upiApp,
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
    final isLight = theme.brightness == Brightness.light;

    return InkWell(
      onTap: onTap,
      mouseCursor: SystemMouseCursors.click,
      hoverColor: Colors.transparent,
      splashColor: Colors.transparent,
      highlightColor: Colors.transparent,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: EdgeInsets.only(left: 16, top: 16, right: 16),
        decoration: BoxDecoration(
          color: isLight
              ? const Color.fromARGB(255, 230, 229, 229)
              : const Color.fromARGB(255, 19, 19, 19),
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
                  backgroundColor: Colors.purple.withValues(alpha: 0.1),
                  child: Icon(
                    Icons.repeat_rounded,
                    color: Colors.purple,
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
                          Expanded(
                            child: Text(
                              recuringName ?? 'Recurring Expense',
                              style: textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Wrap(
                                  spacing: 10,
                                  runSpacing: 4,
                                  children: [
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.autorenew_rounded,
                                          size: 13,
                                          color: colorScheme.onSurfaceVariant,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          recurringType == 'Weekly'
                                              ? (() {
                                                  if (renewDayOfWeek == null) {
                                                    return 'Weekly';
                                                  }
                                                  try {
                                                    final parsed = jsonDecode(
                                                      renewDayOfWeek!,
                                                    );
                                                    if (parsed is List) {
                                                      return parsed.join(', ');
                                                    } else if (parsed
                                                        is String) {
                                                      return parsed;
                                                    }
                                                  } catch (_) {}
                                                  return renewDayOfWeek!;
                                                })()
                                              : recurringType == 'Daily'
                                              ? 'Daily'
                                              : (renewDayOfMonth != null
                                                    ? 'Day $renewDayOfMonth'
                                                    : 'Monthly'),
                                          style: textTheme.bodySmall?.copyWith(
                                            color: colorScheme.onSurfaceVariant,
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (stopDate != null)
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.event_busy_outlined,
                                            size: 13,
                                            color: colorScheme.onSurfaceVariant,
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            recurringType == 'Monthly'
                                                ? 'Until ${DateFormat('MMM yyyy').format(stopDate!)}'
                                                : 'Until ${DateFormat('dd MMM yyyy').format(stopDate!)}',
                                            style: textTheme.bodySmall
                                                ?.copyWith(
                                                  color: colorScheme
                                                      .onSurfaceVariant,
                                                ),
                                          ),
                                        ],
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          if ((transactionType ?? '').isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              children: paymentTags(
                                context,
                                transactionType: transactionType,
                                upiApp: upiApp,
                              ),
                            ),
                          ],
                          if (isPendingApproval) ...[
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.orange.withValues(alpha: 0.1),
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
                              ],
                            ),
                          ],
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
              Divider(
                height: 1,
                color: colorScheme.outline.withValues(alpha: 0.5),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (showEdit && onEdit != null)
                    IconButton(
                      // IconButton ships with its own click-cursor
                      // MouseRegion, so no GestureDetector wrapper here (it
                      // would shadow the cursor and break the hand-pointer
                      // hover effect).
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
            ],
          ],
        ),
      ),
    );
  }
}
