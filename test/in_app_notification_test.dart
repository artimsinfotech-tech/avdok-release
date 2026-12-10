import 'package:avdok/Global/Components/in_app_notification_host.dart';
import 'package:avdok/services/in_app_notification/in_app_notification_controller.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _row(String id, String title) => {
  'id': id,
  'title': title,
  'body': 'Body of $title',
  'created_at': DateTime.now().toUtc().toIso8601String(),
};

class _Bell extends StatefulWidget {
  const _Bell();
  @override
  State<_Bell> createState() => _BellState();
}

class _BellState extends State<_Bell> {
  @override
  void initState() {
    super.initState();
    InAppNotificationController.instance.attachBell(context);
  }

  @override
  void dispose() {
    InAppNotificationController.instance.detachBell(context);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      const SizedBox(width: 40, height: 40, child: Icon(Icons.notifications));
}

Widget _app() => MaterialApp(
  builder: (context, child) => InAppNotificationHost(child: child!),
  home: const Scaffold(
    body: Align(
      alignment: Alignment.topRight,
      child: Padding(padding: EdgeInsets.all(20), child: _Bell()),
    ),
  ),
);

void main() {
  final controller = InAppNotificationController.instance;

  final desktop = TargetPlatformVariant.only(TargetPlatform.macOS);

  setUp(controller.reset);
  tearDown(controller.reset);

  testWidgets('cards appear from the bell and leave after the duration', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'notif_sound': 'none',
      'notif_in_app_duration_seconds': 2,
    });
    await tester.pumpWidget(_app());

    await tester.runAsync(
      () => controller.present([_row('1', 'Task assigned')]),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text('Task assigned'), findsOneWidget);
    expect(controller.displayDuration.value, const Duration(seconds: 2));

    await tester.runAsync(
      () => controller.present([
        _row('2', 'Leave request'),
        _row('3', 'Hearing tomorrow'),
      ]),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text('Leave request'), findsOneWidget);
    expect(find.text('Hearing tomorrow'), findsOneWidget);
    expect(find.text('Dismiss all'), findsOneWidget);

    // 2 s display + exit animation.
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Task assigned'), findsNothing);
    expect(find.text('Hearing tomorrow'), findsNothing);
    expect(controller.items.value, isEmpty);
  }, variant: desktop);

  testWidgets('close button dismisses a single card', (tester) async {
    SharedPreferences.setMockInitialValues({'notif_sound': 'none'});
    await tester.pumpWidget(_app());

    await tester.runAsync(() => controller.present([_row('9', 'Case update')]));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));

    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Case update'), findsNothing);
  }, variant: desktop);

  testWidgets('nothing shows when in-app notifications are off', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'notif_sound': 'none',
      'notif_in_app_enabled': false,
    });
    await tester.pumpWidget(_app());

    await tester.runAsync(() => controller.present([_row('5', 'Hidden')]));
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text('Hidden'), findsNothing);
  }, variant: desktop);

  testWidgets('card shows when the window is visible but not focused', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'notif_sound': 'none'});
    await tester.pumpWidget(_app());

    // Clicking another window (terminal, browser, dashboard) makes the app
    // "inactive" while it stays fully visible on screen.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.runAsync(() => controller.present([_row('7', 'Unfocused')]));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.text('Unfocused'), findsOneWidget);
    controller.dismissAll();
    await tester.pumpAndSettle();
  }, variant: desktop);

  testWidgets('nothing is shown while the window is hidden', (tester) async {
    SharedPreferences.setMockInitialValues({'notif_sound': 'none'});
    await tester.pumpWidget(_app());

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.runAsync(() => controller.present([_row('8', 'Minimised')]));
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.text('Minimised'), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  }, variant: desktop);

  testWidgets('push and stream for one notification show a single card', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'notif_sound': 'none'});
    await tester.pumpWidget(_app());

    // Push first, stream second.
    await tester.runAsync(() async {
      await controller.presentFromPush(title: 'Task A', body: 'Body of Task A');
      await controller.present([_row('a', 'Task A')]);
    });
    // Stream first, push second.
    await tester.runAsync(() async {
      await controller.present([_row('b', 'Task B')]);
      await controller.presentFromPush(title: 'Task B', body: 'Body of Task B');
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    expect(find.text('Task A'), findsOneWidget);
    expect(find.text('Task B'), findsOneWidget);
    expect(controller.items.value, hasLength(2));
    controller.dismissAll();
    await tester.pumpAndSettle();
  }, variant: desktop);

  testWidgets('a push message alone still shows a card', (tester) async {
    SharedPreferences.setMockInitialValues({'notif_sound': 'none'});
    await tester.pumpWidget(_app());

    await tester.runAsync(
      () => controller.presentFromPush(title: 'Push only', body: 'Hello'),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    expect(find.text('Push only'), findsOneWidget);
    controller.dismissAll();
    await tester.pumpAndSettle();
  }, variant: desktop);

  testWidgets('two identical rows from the stream both show', (tester) async {
    SharedPreferences.setMockInitialValues({'notif_sound': 'none'});
    await tester.pumpWidget(_app());

    await tester.runAsync(() async {
      await controller.present([_row('x1', 'Same')]);
      await controller.present([_row('x2', 'Same')]);
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    expect(controller.items.value, hasLength(2));
    controller.dismissAll();
    await tester.pumpAndSettle();
  }, variant: desktop);

  test('Android and iOS never use in-app cards', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(controller.isSupported, isFalse);
    expect(controller.replacesSystemNotification(), isFalse);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(controller.isSupported, isFalse);
    debugDefaultTargetPlatformOverride = null;
  });
}
