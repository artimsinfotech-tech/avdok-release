import 'package:material_ui/material_ui.dart';
import '../../../../services/notification_service.dart';

class NotificationCard extends StatelessWidget {
  final Map<String, dynamic> notification;
  final DateTime? lastReadAtSnapshot;
  final VoidCallback? onTap;

  const NotificationCard({
    super.key,
    required this.notification,
    this.lastReadAtSnapshot,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final title = notification['title'] as String? ?? 'Notification';
    final body =
        notification['body'] as String? ??
        notification['text'] as String? ??
        '';
    final createdAtStr = notification['created_at'] as String?;

    // Get dynamic icon and color based on notification category
    final notificationIcon = iconFor(title);
    final iconColor = colorFor(title, colorScheme);

    // Stable snapshot passed via constructor ensures unread indicators
    // persist through background syncs while the panel is open.
    final bool isUnread = NotificationService.isUnread(
      notification,
      lastReadAtSnapshot,
    );

    String timeAgo = '';
    if (createdAtStr != null) {
      final cleanStr = createdAtStr.endsWith('Z') || createdAtStr.contains('+')
          ? createdAtStr
          : '${createdAtStr}Z';
      final createdAt = DateTime.tryParse(cleanStr);
      if (createdAt != null) {
        final diff = DateTime.now().difference(createdAt.toLocal());
        if (diff.inDays > 0) {
          timeAgo = '${diff.inDays}d ago';
        } else if (diff.inHours > 0) {
          timeAgo = '${diff.inHours}h ago';
        } else if (diff.inMinutes > 0) {
          timeAgo = '${diff.inMinutes}m ago';
        } else {
          timeAgo = 'Just now';
        }
      }
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          // Custom background highlight for unread state
          decoration: BoxDecoration(
            color: isUnread
                ? colorScheme.primary.withValues(alpha: 0.08)
                : null,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Custom structured leading
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: isUnread
                      ? iconColor.withValues(alpha: 0.8)
                      : iconColor.withValues(alpha: 0.2),
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Icon(
                  notificationIcon,
                  color: isUnread ? colorScheme.onPrimary : iconColor,
                  size: 18,
                ),
              ),
              const SizedBox(width: 16),
              // Custom structured content
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              height: 1.2,
                              fontWeight: isUnread
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                              color: isUnread
                                  ? colorScheme.onSurface
                                  : colorScheme.onSurface.withValues(
                                      alpha: 0.8,
                                    ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          timeAgo,
                          style: TextStyle(
                            fontSize: 11,
                            color: isUnread
                                ? colorScheme.primary
                                : colorScheme.onSurface.withValues(alpha: 0.5),
                            fontWeight: isUnread
                                ? FontWeight.w600
                                : FontWeight.normal,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      body,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: isUnread
                            ? colorScheme.onSurface.withValues(alpha: 0.85)
                            : colorScheme.onSurface.withValues(alpha: 0.7),
                        height: 1.4,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // Helper: Get icon based on notification title/category
  static IconData iconFor(String title) {
    final lowerTitle = title.toLowerCase();

    // Approval notifications
    if (lowerTitle.contains('request approved') ||
        lowerTitle.contains('approved')) {
      return Icons.check_circle_outline;
    }
    if (lowerTitle.contains('request denied') ||
        lowerTitle.contains('denied')) {
      return Icons.cancel_outlined;
    }
    if (lowerTitle.contains('approval') || lowerTitle.contains('request')) {
      return Icons.approval_rounded;
    }

    // Task notifications
    if (lowerTitle.contains('task') || lowerTitle.contains('assigned')) {
      return Icons.task_alt;
    }
    if (lowerTitle.contains('completed') || lowerTitle.contains('done')) {
      return Icons.check_circle;
    }

    // Case notifications
    if (lowerTitle.contains('case') || lowerTitle.contains('matter')) {
      return Icons.gavel;
    }

    // Hearing/Court notifications
    if (lowerTitle.contains('hearing') ||
        lowerTitle.contains('court') ||
        lowerTitle.contains('date')) {
      return Icons.calendar_today;
    }

    // District/Master notifications
    if (lowerTitle.contains('district') || lowerTitle.contains('master')) {
      return Icons.location_city;
    }

    // Permission notifications
    if (lowerTitle.contains('permission') || lowerTitle.contains('access')) {
      return Icons.security;
    }

    // Document notifications
    if (lowerTitle.contains('document') || lowerTitle.contains('file')) {
      return Icons.description;
    }

    // User/Client notifications
    if (lowerTitle.contains('client') || lowerTitle.contains('user')) {
      return Icons.person_outline;
    }

    // Warning/Important notifications
    if (lowerTitle.contains('warning') ||
        lowerTitle.contains('urgent') ||
        lowerTitle.contains('important')) {
      return Icons.warning_amber;
    }

    // Default icon
    return Icons.notifications_none;
  }

  // Helper: Get color based on notification category
  static Color colorFor(String title, ColorScheme colorScheme) {
    final lowerTitle = title.toLowerCase();

    // Approval - Green for approved, Red for denied, Orange for pending
    if (lowerTitle.contains('approved')) {
      return Colors.green;
    }
    if (lowerTitle.contains('denied')) {
      return colorScheme.error;
    }
    if (lowerTitle.contains('approval') || lowerTitle.contains('request')) {
      return Colors.orange;
    }

    // Task - Blue
    if (lowerTitle.contains('task') ||
        lowerTitle.contains('assigned') ||
        lowerTitle.contains('completed')) {
      return Colors.blue;
    }

    // Case/Hearing - Purple
    if (lowerTitle.contains('case') ||
        lowerTitle.contains('hearing') ||
        lowerTitle.contains('court')) {
      return Colors.purple;
    }

    // District/Location - Teal
    if (lowerTitle.contains('district')) {
      return Colors.teal;
    }

    // Permission/Security - Red/Orange
    if (lowerTitle.contains('permission') || lowerTitle.contains('access')) {
      return Colors.deepOrange;
    }

    // Warning - Amber
    if (lowerTitle.contains('warning') || lowerTitle.contains('urgent')) {
      return Colors.amber;
    }

    // Default - Primary color
    return colorScheme.primary;
  }
}
