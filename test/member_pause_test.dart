import 'package:avdok/Global/toast/toast_service.dart';
import 'package:avdok/all_pages_and_component_tree/Encryption/e2ee_account_sections.dart';
import 'package:avdok/services/globals.dart';
import 'package:avdok/services/member_pause.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    Globals.internet.value = true;
  });

  Future<Future<bool>> open(
    WidgetTester tester,
    Future<void> Function(String) action,
  ) async {
    late Future<bool> result;
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: ToastService.navigatorKey,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => result = confirmWithPassword(
                context,
                icon: Icons.pause_circle_outline_rounded,
                title: 'Pause User',
                message: 'Asha will be signed out of every device.',
                actionLabel: 'Pause',
                destructive: true,
                action: action,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('password dialog: empty, wrong, then right', (tester) async {
    final tried = <String>[];
    final result = await open(tester, (password) async {
      tried.add(password);
      if (password != 'right') {
        throw PasswordCheckFailed('The password is not correct.');
      }
    });
    expect(find.text('Pause User'), findsOneWidget);
    expect(
      find.text('Asha will be signed out of every device.'),
      findsOneWidget,
    );

    await tester.tap(find.text('Pause'));
    await tester.pumpAndSettle();
    expect(find.text('Enter your password.'), findsOneWidget);
    expect(tried, isEmpty);

    await tester.enterText(find.byType(TextField), 'wrong');
    await tester.tap(find.text('Pause'));
    await tester.pumpAndSettle();
    expect(find.text('The password is not correct.'), findsOneWidget);
    expect(find.text('Pause User'), findsOneWidget, reason: 'stays open');

    await tester.enterText(find.byType(TextField), 'right');
    await tester.tap(find.text('Pause'));
    await tester.pumpAndSettle();
    expect(tried, ['wrong', 'right']);
    expect(find.text('Pause User'), findsNothing);
    expect(await result, isTrue);
    // Let the font loading the dialog started finish.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
  });

  testWidgets('password dialog: cancel does nothing', (tester) async {
    var ran = false;
    final result = await open(tester, (_) async => ran = true);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await result, isFalse);
    expect(ran, isFalse);
  });

  testWidgets('password dialog: other errors are shown too', (tester) async {
    await open(tester, (_) async => throw 'This user is terminated.');
    await tester.enterText(find.byType(TextField), 'x');
    await tester.tap(find.text('Pause'));
    await tester.pumpAndSettle();
    expect(find.text('This user is terminated.'), findsOneWidget);
  });

  test('a paused login is recognised at sign-in', () {
    expect(
      PausedAccountGuard.isPausedError(
        const AuthException(
          'User is banned',
          statusCode: '400',
          code: 'user_banned',
        ),
      ),
      isTrue,
    );
    expect(
      PausedAccountGuard.isPausedError(
        const AuthException(
          'Invalid login credentials',
          code: 'invalid_credentials',
        ),
      ),
      isFalse,
    );
    expect(PausedAccountGuard.isPausedError(Exception('x')), isFalse);
  });
}
