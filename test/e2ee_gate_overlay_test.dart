import 'dart:typed_data';

import 'package:avdok/Global/toast/toast_service.dart';
import 'package:avdok/all_pages_and_component_tree/Encryption/e2ee_gate_overlay.dart';
import 'package:avdok/all_pages_and_component_tree/Encryption/e2ee_ui.dart';
import 'package:avdok/services/e2ee/e2ee.dart';
import 'package:avdok/services/e2ee/e2ee_crypto.dart';
import 'package:avdok/services/e2ee/e2ee_key_material.dart';
import 'package:avdok/services/e2ee/e2ee_session.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app({required ValueNotifier<int> logouts}) => MaterialApp(
  navigatorKey: ToastService.navigatorKey,
  builder: (context, child) =>
      E2eeGateOverlay(onLogout: () async => logouts.value++, child: child!),
  home: const Scaffold(body: Text('HOME')),
);

void main() {
  tearDown(() {
    E2eeSession.screen.value = E2eeScreen.none;
    E2eeSession.waitingList.value = const [];
  });

  testWidgets('no screen: the app is shown and usable', (tester) async {
    await tester.pumpWidget(_app(logouts: ValueNotifier(0)));
    expect(find.text('HOME'), findsOneWidget);
    expect(find.text('Unlock your firm data'), findsNothing);
  });

  testWidgets('unlock screen covers the app; fields work above the Navigator', (
    tester,
  ) async {
    final logouts = ValueNotifier(0);
    await tester.pumpWidget(_app(logouts: logouts));
    E2eeSession.screen.value = E2eeScreen.unlock;
    await tester.pumpAndSettle();
    expect(find.text('Unlock your firm data'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'my password');
    await tester.tap(find.byTooltip('Show'));
    await tester.pump();
    expect(find.text('my password'), findsOneWidget);

    expect(find.textContaining('Forgot your password?'), findsOneWidget);

    await tester.tap(find.text('Log out'));
    await tester.pump();
    expect(logouts.value, 1);

    E2eeSession.screen.value = E2eeScreen.none;
    await tester.pumpAndSettle();
    expect(find.text('Unlock your firm data'), findsNothing);
    expect(find.text('HOME'), findsOneWidget);
  });

  testWidgets('waiting screen: choose ONE approver, then sent state', (
    tester,
  ) async {
    final asked = <String>[];
    e2eeLoadApprovers = () async => [
      E2eeApprover(userId: 'a1', name: 'Admin One', email: null, isAdmin: true),
      E2eeApprover(
        userId: 'm1',
        name: 'Maya Manager',
        email: null,
        isAdmin: false,
        designationName: 'Manager',
      ),
    ];
    E2eeApprovalRequest? request;
    e2eeLoadApprovalRequest = () async => request;
    addTearDown(() {
      e2eeLoadApprovers = E2ee.myApprovers;
      e2eeLoadApprovalRequest = E2ee.myApprovalRequest;
    });

    await tester.pumpWidget(_app(logouts: ValueNotifier(0)));
    E2eeSession.screen.value = E2eeScreen.waitingApproval;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // The list: admin and manager (with designation), single choice.
    expect(find.text('Admin One'), findsOneWidget);
    expect(find.text('Maya Manager'), findsOneWidget);
    expect(find.text('Manager'), findsOneWidget);
    expect(find.byType(RadioListTile<String>), findsNWidgets(2));
    expect(find.textContaining('afety code'), findsNothing);

    // Nothing chosen yet: "Send request" is off.
    final send = find.widgetWithText(E2eeButton, 'Send request');
    expect(tester.widget<E2eeButton>(send).onPressed, isNull);
    await tester.tap(find.text('Maya Manager'));
    await tester.pump();
    expect(tester.widget<E2eeButton>(send).onPressed, isNotNull);
    // Choosing another replaces the choice (one at a time).
    await tester.tap(find.text('Admin One'));
    await tester.pump();
    final group = tester.widget<RadioGroup<String>>(
      find.byType(RadioGroup<String>),
    );
    expect(group.groupValue, 'a1');
    asked.add(group.groupValue!);

    // Once sent: who it went to, resend, send to someone else.
    request = E2eeApprovalRequest(
      approverId: 'm1',
      approverName: 'Maya Manager',
      requestedAt: DateTime(2026, 12, 9, 10, 30),
    );
    E2eeSession.screen.value = E2eeScreen.none;
    await tester.pump();
    E2eeSession.screen.value = E2eeScreen.waitingApproval;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Request sent to Maya Manager'), findsOneWidget);
    expect(find.text('Resend request'), findsOneWidget);
    expect(find.text('Send to someone else'), findsOneWidget);

    await tester.tap(find.text('Send to someone else'));
    await tester.pump();
    expect(find.byType(RadioListTile<String>), findsNWidgets(2));
    expect(find.text('Cancel'), findsOneWidget);

    E2eeSession.screen.value = E2eeScreen.none;
    await tester.pumpAndSettle();
  });

  testWidgets('starting password screen checks the new password', (
    tester,
  ) async {
    await tester.pumpWidget(_app(logouts: ValueNotifier(0)));
    E2eeSession.screen.value = E2eeScreen.setPassword;
    await tester.pumpAndSettle();
    expect(find.text('Choose your password'), findsOneWidget);
    // No way around it but logging out.
    expect(find.text('Log out'), findsOneWidget);

    Future<void> submit(String a, String b) async {
      await tester.enterText(find.byType(TextField).first, a);
      await tester.enterText(find.byType(TextField).last, b);
      await tester.tap(find.text('Set password'));
      await tester.pump();
    }

    await submit('short', 'short');
    expect(find.text('Use at least 8 characters.'), findsOneWidget);
    await submit('12345678', '12345678');
    expect(
      find.text('Choose a password other than the starting one.'),
      findsOneWidget,
    );
    await submit('correct horse', 'correct house');
    expect(find.text('The two passwords do not match.'), findsOneWidget);
    expect(E2eeSession.screen.value, E2eeScreen.setPassword);
  });

  testWidgets('securing wizard: optional one can be closed', (tester) async {
    await tester.pumpWidget(_app(logouts: ValueNotifier(0)));
    E2eeSession.openSecureFirm();
    await tester.pumpAndSettle();
    expect(find.text('Secure your firm data'), findsOneWidget);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(E2eeSession.screen.value, E2eeScreen.none);
  });

  testWidgets('mandatory wizard has no way out', (tester) async {
    await tester.pumpWidget(_app(logouts: ValueNotifier(0)));
    E2eeSession.secureFirmOptional = false;
    E2eeSession.screen.value = E2eeScreen.secureFirm;
    await tester.pumpAndSettle();
    // Starts by itself (here it fails: no server), with no way to skip it.
    expect(find.text('Encrypting your firm data'), findsOneWidget);
    expect(find.text('Not now'), findsNothing);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('admin after a password reset: recovery key, no way around', (
    tester,
  ) async {
    final logouts = ValueNotifier(0);
    await tester.pumpWidget(_app(logouts: logouts));
    E2eeSession.screen.value = E2eeScreen.passwordReset;
    await tester.pumpAndSettle();
    expect(find.text('Restore access to your firm data'), findsOneWidget);
    expect(find.text('Choose the recovery key file'), findsOneWidget);
    // (No server here: no other admin found, so the warning shows.)
    expect(find.textContaining('You are the only admin'), findsOneWidget);
    await tester.tap(find.text('Restore with this key'));
    await tester.pump();
    expect(find.text('Enter or choose your recovery key.'), findsOneWidget);
    await tester.ensureVisible(find.text('Log out'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Log out'));
    await tester.pump();
    expect(logouts.value, 1);
  });

  testWidgets('approval pop-up: once per member, waits for a clear screen', (
    tester,
  ) async {
    await tester.pumpWidget(_app(logouts: ValueNotifier(0)));
    E2eeMember member(String id, String name) => E2eeMember(
      memberId: 'm$id',
      userId: id,
      name: name,
      email: null,
      isAdmin: false,
      publicKey: Uint8List(32),
      hasCurrentKey: false,
    );

    // An encryption screen is up: the pop-up waits.
    E2eeSession.screen.value = E2eeScreen.waitingApproval;
    await tester.pump();
    E2eeSession.waitingList.value = [member('u1', 'Asha')];
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Approval needed'), findsNothing);

    E2eeSession.screen.value = E2eeScreen.none;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Approval needed'), findsOneWidget);
    expect(find.textContaining('Asha asked you'), findsOneWidget);
    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();

    // Same member again: no second pop-up; a new one: pop-up.
    E2eeSession.waitingList.value = [member('u1', 'Asha')];
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Approval needed'), findsNothing);
    E2eeSession.waitingList.value = [
      member('u1', 'Asha'),
      member('u2', 'Ravi'),
    ];
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('Ravi asked you'), findsOneWidget);
    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();
  });

  test('recovery key is found in the downloaded file and typed text', () {
    final key = E2eeKeyMaterial.formatRecoveryKey(
      List<int>.generate(16, (i) => i * 13 % 256),
    );
    expect(e2eeRecoveryKeyFromText(e2eeRecoveryKeyFileText(key)), key);
    expect(e2eeRecoveryKeyFromText('  ${key.toLowerCase()} '), key);
    expect(
      E2eeKeyMaterial.parseRecoveryKey(e2eeRecoveryKeyFromText(key)!),
      isNotNull,
    );
    expect(
      e2eeRecoveryKeyFromText('Avdok - recovery key\nCreated: 2026'),
      isNull,
    );
    expect(E2eeCrypto.b64([1]), isNotEmpty);
  });
}
