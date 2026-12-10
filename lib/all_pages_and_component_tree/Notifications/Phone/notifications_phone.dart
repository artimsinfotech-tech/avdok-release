import 'package:avdok/Global/widgets/app_back_button.dart';
import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'package:material_ui/material_ui.dart';
import '../../../Global/functions/notification_routing.dart';
import '../../../services/notification_service.dart';
import '../../../services/globals.dart';
import '../Common/notification_card.dart';

class NotificationsPhone extends StatefulWidget {
  const NotificationsPhone({super.key});

  @override
  State<NotificationsPhone> createState() => _NotificationsPhoneState();
}

class _NotificationsPhoneState extends State<NotificationsPhone> {
  DateTime? get lastReadAtSnapshot => lastNotificationReadAt.value;

  @override
  void dispose() {
    // Mark all as read only when the page closes — badge clears at this point.
    NotificationService.markAllAsRead();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return PhoneScaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        leading: const AppBackButton(),
        backgroundColor: colorScheme.surface,
        elevation: 0,
        title: Align(
          alignment: Alignment.centerRight,
          child: Text(
            'Notifications',
            style: textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurface,
            ),
          ),
        ),
      ),
      body: StreamBuilder<List<Map<String, dynamic>>>(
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
                lastReadAtSnapshot: lastReadAtSnapshot,
                onTap: () {
                  final route =
                      (notification['route_page'] as String?)?.trim() ??
                      (notification['routePage'] as String?)?.trim();
                  if (NotificationRouter.canRoute(route) && context.mounted) {
                    NotificationRouter.go(Navigator.of(context), route);
                  }
                },
              );
            },
          );
        },
      ),
    );
  }
}
