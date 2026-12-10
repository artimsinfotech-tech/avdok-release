/// Stub entry point, replaced at compile time on web.
///
/// On native platforms (iOS/Android/desktop) notifications are displayed via
/// `flutter_local_notifications`, so this does nothing.
Future<void> showWebNotification({
  required String title,
  required String body,
  void Function()? onClick,
}) async {}
