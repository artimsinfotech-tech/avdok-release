import 'package:avdok/Global/toast/toast_service.dart';
import 'package:avdok/all_pages_and_component_tree/Encryption/e2ee_account_sections.dart';
import 'package:avdok/models/firm_model.dart';
import 'package:avdok/models/user_model.dart';
import 'package:avdok/services/e2ee/e2ee.dart';
import 'package:avdok/services/globals.dart';
import 'dart:typed_data';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

FirmModel _firm(String state) => FirmModel(
  id: 'firm-1',
  createdAt: DateTime.utc(2026),
  firmName: 'Test firm',
  ownerId: 'owner-1',
  e2eeState: state,
);

UserModel _user({required bool admin}) => UserModel(
  id: 'u-1',
  createdAt: DateTime.utc(2026),
  userId: 'uid-1',
  name: 'Test User',
  admin: admin,
  // A member has a designation (no designation means owner/admin).
  designationId: admin ? null : 'dsg-1',
);

Widget _app(Widget Function(BuildContext) body) => MaterialApp(
  navigatorKey: ToastService.navigatorKey,
  home: Scaffold(
    body: Builder(
      builder: (context) => SingleChildScrollView(child: body(context)),
    ),
  ),
);

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  tearDown(() {
    Globals.userDetails = null;
    Globals.firmDetails = null;
  });

  testWidgets('member without the permission sees no recovery, no approvals', (
    tester,
  ) async {
    Globals.userDetails = _user(admin: false);
    Globals.firmDetails = _firm('on');
    await tester.pumpWidget(_app((_) => const E2eeAccountSections()));
    await tester.pumpAndSettle();

    expect(find.text('ACCOUNT RECOVERY'), findsNothing);
    expect(find.text('Create a new recovery key'), findsNothing);
    expect(find.text('MEMBER APPROVALS'), findsNothing);
  });

  testWidgets('admin, firm not encrypted: offers to secure the firm', (
    tester,
  ) async {
    Globals.userDetails = _user(admin: true);
    Globals.firmDetails = _firm('off');
    await tester.pumpWidget(_app((_) => const E2eeAccountSections()));
    await tester.pumpAndSettle();

    expect(find.text('ACCOUNT RECOVERY'), findsOneWidget);
    expect(find.text('Secure your firm data'), findsOneWidget);
    // Needs the firm encrypted and unlocked on this device.
    expect(find.text('Create a new recovery key'), findsNothing);
  });

  testWidgets('new recovery key asks for the login password first', (
    tester,
  ) async {
    Globals.userDetails = _user(admin: true);
    Globals.firmDetails = _firm('on');
    await tester.pumpWidget(
      _app(
        (context) => TextButton(
          onPressed: () => E2eeAccountActions.newRecoveryKey(context),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('New Recovery Key'), findsOneWidget);
    expect(find.text('Login Password'), findsOneWidget);

    // No password: nothing is created, the dialog stays with a message.
    await tester.tap(find.text('Verify & Create'));
    await tester.pumpAndSettle();
    expect(find.text('Enter your login password.'), findsOneWidget);
    expect(find.text('Your New Recovery Key'), findsNothing);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('New Recovery Key'), findsNothing);
    // Let the dialog fonts finish loading before the tree is torn down.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
  });

  testWidgets('change password checks the new password before sending', (
    tester,
  ) async {
    Globals.userDetails = _user(admin: false);
    await tester.pumpWidget(
      _app(
        (context) => TextButton(
          onPressed: () => E2eeAccountActions.changePassword(context),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final fields = find.byType(EditableText);
    expect(fields, findsNWidgets(3));
    await tester.enterText(fields.at(0), 'old-password');
    await tester.enterText(fields.at(1), 'new-password-1');
    await tester.enterText(fields.at(2), 'new-password-2');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Change Password'));
    await tester.pumpAndSettle();
    expect(find.textContaining('match'), findsOneWidget);

    await tester.enterText(fields.at(1), 'old-password');
    await tester.enterText(fields.at(2), 'old-password');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Change Password'));
    await tester.pumpAndSettle();
    expect(
      find.text('Choose a password different from the current one.'),
      findsOneWidget,
    );
  });

  testWidgets('approve asks for the login password, never a code', (
    tester,
  ) async {
    Globals.userDetails = _user(admin: true);
    Globals.firmDetails = _firm('on');
    final member = E2eeMember(
      memberId: 'm-1',
      userId: 'uid-2',
      name: 'Riya',
      email: 'riya@example.com',
      isAdmin: false,
      publicKey: Uint8List.fromList(List.generate(32, (i) => i)),
      hasCurrentKey: false,
    );
    bool? approved;
    await tester.pumpWidget(
      _app(
        (context) => TextButton(
          onPressed: () async =>
              approved = await E2eeAccountActions.approve(context, member),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Approve Riya?'), findsOneWidget);
    expect(find.text('Your Login Password'), findsOneWidget);
    expect(find.textContaining('afety code'), findsNothing);

    // No password: nothing is approved, the dialog stays.
    await tester.tap(find.widgetWithText(ElevatedButton, 'Approve'));
    await tester.pumpAndSettle();
    expect(find.text('Enter your login password.'), findsOneWidget);
    expect(find.text('Approve Riya?'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(approved, isFalse);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
  });
}
