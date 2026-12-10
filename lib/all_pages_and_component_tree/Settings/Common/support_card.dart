import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../../Global/Components/confirmation_dialog.dart';

class SupportCard extends StatelessWidget {
  final Map<String, dynamic> ticket;
  final int index;
  final VoidCallback? onDelete;

  const SupportCard({
    super.key,
    required this.ticket,
    required this.index,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    final subject = ticket['subject'] as String? ?? '';
    final category = ticket['category'] as String? ?? 'General';
    final priority = ticket['priority'] as String? ?? 'Medium';
    final status = ticket['status'] as String? ?? 'open';
    final description = ticket['description'] as String? ?? '';
    final createdAt = ticket['created_at'] as String?;

    Color statusColor;
    IconData statusIcon;
    switch (status.toLowerCase()) {
      case 'open':
        statusColor = Colors.blue.shade600;
        statusIcon = Icons.circle;
        break;
      case 'in_progress':
        statusColor = Colors.orange.shade600;
        statusIcon = Icons.hourglass_top_rounded;
        break;
      case 'resolved':
        statusColor = Colors.green.shade600;
        statusIcon = Icons.check_circle_rounded;
        break;
      case 'closed':
        statusColor = Colors.grey.shade500;
        statusIcon = Icons.cancel_rounded;
        break;
      default:
        statusColor = Colors.blue.shade600;
        statusIcon = Icons.circle;
    }

    Color priorityColor;
    switch (priority.toLowerCase()) {
      case 'urgent':
        priorityColor = Colors.red.shade600;
        break;
      case 'high':
        priorityColor = Colors.orange.shade600;
        break;
      case 'medium':
        priorityColor = Colors.blue.shade600;
        break;
      default:
        priorityColor = Colors.grey.shade500;
    }

    String formattedDate = '';
    if (createdAt != null) {
      final dt = DateTime.tryParse(createdAt);
      if (dt != null) {
        formattedDate = DateFormat('dd MMM yyyy, hh:mm a').format(dt);
      }
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.8)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top row: subject + status + delete
            Row(
              children: [
                Expanded(
                  child: Text(
                    subject,
                    style: textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(statusIcon, size: 10, color: statusColor),
                      const SizedBox(width: 4),
                      Text(
                        status.replaceAll('_', ' ').toUpperCase(),
                        style: textTheme.labelSmall?.copyWith(
                          color: statusColor,
                          fontWeight: FontWeight.w700,
                          fontSize: 10,
                        ),
                      ),
                    ],
                  ),
                ),
                if (onDelete != null) ...[
                  const SizedBox(width: 8),
                  _DeleteButton(onDelete: onDelete!),
                ],
              ],
            ),
            const SizedBox(height: 8),

            // Tags row
            Row(
              children: [
                _buildTag(category, colorScheme.tertiary, colorScheme),
                const SizedBox(width: 8),
                _buildTag(priority, priorityColor, colorScheme),
                const Spacer(),
                if (formattedDate.isNotEmpty)
                  Text(
                    formattedDate,
                    style: textTheme.labelSmall?.copyWith(
                      color: colorScheme.onSurface.withValues(alpha: 0.4),
                    ),
                  ),
              ],
            ),

            // Description preview
            if (description.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                description,
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurface.withValues(alpha: 0.6),
                  height: 1.4,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTag(String label, Color color, ColorScheme colorScheme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

class _DeleteButton extends StatelessWidget {
  final VoidCallback onDelete;
  const _DeleteButton({required this.onDelete});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: Icon(
        Icons.delete_outline_rounded,
        size: 18,
        color: Theme.of(context).colorScheme.error,
      ),
      tooltip: 'Delete ticket',
      onPressed: () async {
        final confirmed = await ConfirmationDialog.show(
          context: context,
          title: 'Delete Ticket',
          message:
              'Are you sure you want to delete this support ticket? This action cannot be undone.',
          confirmText: 'Delete',
          loadingText: 'Deleting...',
          onConfirm: () {},
          isDestructive: true,
          icon: Icons.delete_forever_rounded,
        );
        if (confirmed == true) {
          onDelete();
        }
      },
    );
  }
}
