import 'package:material_ui/material_ui.dart';

enum ApprovalType { insert, update, delete }

/// Red chip marking a request raised by an employee who has since been
/// terminated. Their pending requests are auto-denied on termination.
class TerminatedRequesterTag extends StatelessWidget {
  const TerminatedRequesterTag({super.key, this.label = 'User Terminated'});

  final String label;

  @override
  Widget build(BuildContext context) {
    final color = Colors.red.shade700;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.red.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: Colors.red.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.block, size: 11, color: color),
          const SizedBox(width: 3),
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.bold,
              fontSize: 10,
            ),
          ),
        ],
      ),
    );
  }
}

class ApprovalCard extends StatelessWidget {
  final String title;
  final String requesterName;

  /// Whether the employee who raised this request has been terminated.
  final bool requesterTerminated;
  final String date;
  final String status;
  final ApprovalType type;
  final String tabName;
  final bool isSelected;
  final VoidCallback onTap;

  const ApprovalCard({
    super.key,
    required this.title,
    required this.requesterName,
    this.requesterTerminated = false,
    required this.date,
    required this.status,
    required this.type,
    required this.tabName,
    this.isSelected = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    Color statusColor;
    if (status.toLowerCase() == 'pending') {
      statusColor = Colors.orange;
    } else if (status.toLowerCase() == 'approved') {
      statusColor = Colors.green;
    } else {
      statusColor = Colors.red;
    }

    Color typeColor;
    String typeLabel;
    switch (type) {
      case ApprovalType.insert:
        typeColor = Colors.green;
        typeLabel = 'Insert';
        break;
      case ApprovalType.update:
        typeColor = Colors.blue;
        typeLabel = 'Update';
        break;
      case ApprovalType.delete:
        typeColor = Colors.red;
        typeLabel = 'Delete';
        break;
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          mouseCursor: SystemMouseCursors.click,
          splashColor: colorScheme.tertiary.withValues(alpha: 0.1),
          highlightColor: colorScheme.tertiary.withValues(alpha: 0.05),
          child: Container(
            decoration: BoxDecoration(
              color: MediaQuery.sizeOf(context).width < 600
                  ? colorScheme.outline.withValues(alpha: 0.4)
                  : colorScheme.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: MediaQuery.sizeOf(context).width < 600
                    ? colorScheme.outline.withValues(alpha: 0.8)
                    : isSelected
                    ? colorScheme.tertiary
                    : colorScheme.outline.withValues(alpha: 0.8),
                width: MediaQuery.sizeOf(context).width < 600
                    ? 1
                    : isSelected
                    ? 2
                    : 1,
              ),
            ),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: typeColor.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                              color: typeColor.withValues(alpha: 0.2),
                            ),
                          ),
                          child: Text(
                            typeLabel.toUpperCase(),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: typeColor,
                              fontWeight: FontWeight.bold,
                              fontSize: 10,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: colorScheme.secondary.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                              color: colorScheme.secondary.withValues(
                                alpha: 0.2,
                              ),
                            ),
                          ),
                          child: Text(
                            (tabName.toLowerCase() ==
                                    'recurring_expense_header')
                                ? 'RECURRING EXPENSE'
                                : tabName.toUpperCase().replaceAll('_', ' '),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colorScheme.secondary,
                              fontWeight: FontWeight.bold,
                              fontSize: 10,
                            ),
                          ),
                        ),
                      ],
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: statusColor.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: statusColor.withValues(alpha: 0.2),
                        ),
                      ),
                      child: Text(
                        status,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: statusColor,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(
                      Icons.person_outline,
                      size: 16,
                      color: colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              requesterName,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: colorScheme.onSurface.withValues(
                                  alpha: 0.8,
                                ),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (requesterTerminated) ...[
                            const SizedBox(width: 8),
                            const TerminatedRequesterTag(),
                          ],
                        ],
                      ),
                    ),
                    Icon(
                      Icons.calendar_today_outlined,
                      size: 14,
                      color: colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      date,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.6),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
