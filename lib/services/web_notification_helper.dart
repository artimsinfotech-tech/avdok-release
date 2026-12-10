import 'dart:js_interop';
import 'package:web/web.dart' as web;

/// Shows a browser notification on web when the app is in the foreground.
///
/// Browsers do not auto-display notifications for foreground FCM messages, so
/// we must create one via the browser's Notification API ourselves.
Future<void> showWebNotification({
  required String title,
  required String body,
  void Function()? onClick,
}) async {
  // Ask for permission (no-op if already granted).
  final permission = await web.Notification.requestPermission().toDart;
  if (permission.toDart != 'granted') {
    return;
  }

  final notification = web.Notification(
    title,
    web.NotificationOptions(body: body, icon: '/icons/Icon-192.png'),
  );

  // On tap: focus the app window, then [onClick] (a login approval request
  // opens the approve dialog).
  notification.addEventListener(
    'click',
    ((web.Event event) {
      web.window.focus();
      notification.close();
      onClick?.call();
    }).toJS,
  );
}
