import 'package:material_ui/material_ui.dart';
import '../../../services/notification_service.dart';
import '../../../services/in_app_notification/in_app_notification_controller.dart';
import '../../../Global/functions/notification_routing.dart';
import '../Common/notification_card.dart';

class NotificationsWeb extends StatefulWidget {
  final DateTime? lastReadAtSnapshot;
  const NotificationsWeb({super.key, this.lastReadAtSnapshot});

  @override
  State<NotificationsWeb> createState() => _NotificationsWebState();
}

class _NotificationsWebState extends State<NotificationsWeb> {
  @override
  void initState() {
    super.initState();
    // The list shows arrivals itself — clear and hold back the live cards.
    InAppNotificationController.instance.setPanelOpen(true);
  }

  @override
  void dispose() {
    InAppNotificationController.instance.setPanelOpen(false);
    // Mark all as read only when the panel closes — badge clears at this point.
    NotificationService.markAllAsRead();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      width: 450,
      height: 500,
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.1)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 20,
            spreadRadius: 2,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        children: [
          // Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: colorScheme.outline.withValues(alpha: 0.1),
                ),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.notifications_active_rounded,
                  size: 24,
                  color: colorScheme.primary,
                ),
                const SizedBox(width: 12),
                Text(
                  'Notifications',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const Spacer(),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded, size: 20),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  splashRadius: 20,
                  tooltip: 'Close',
                ),
              ],
            ),
          ),
          Expanded(
            child: StreamBuilder<List<Map<String, dynamic>>>(
              stream: NotificationService.notificationsStream,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting &&
                    !snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }

                final notifications = snapshot.data ?? [];
                if (notifications.isEmpty) {
                  return Center(
                    child: Text(
                      'No new notifications',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.6),
                      ),
                    ),
                  );
                }

                return ListView.separated(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: notifications.length,
                  separatorBuilder: (context, index) => Divider(
                    color: colorScheme.outline.withValues(alpha: 0.1),
                    height: 1,
                    indent: 16,
                    endIndent: 16,
                  ),
                  itemBuilder: (context, index) {
                    final notification = notifications[index];
                    return NotificationCard(
                      notification: notification,
                      lastReadAtSnapshot: widget.lastReadAtSnapshot,
                      onTap: () {
                        final route =
                            (notification['route_page'] as String?)?.trim() ??
                            (notification['routePage'] as String?)?.trim();
                        if (NotificationRouter.canRoute(route)) {
                          // Closes this popup and opens the matching section.
                          NotificationRouter.go(Navigator.of(context), route);
                        }
                      },
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
