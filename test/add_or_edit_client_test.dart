import 'package:avdok/Global/widgets/custom_dropdown.dart';
import 'package:avdok/Global/widgets/custom_textfield.dart';
import 'package:avdok/all_pages_and_component_tree/Master/Clients/Common/add_or_edit_client.dart';
import 'package:avdok/database/database.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Client _client({bool organization = false, bool emptyFatherName = false}) {
  return Client(
    id: 'test-client',
    createdAt: DateTime(2026, 10, 24),
    org: organization,
    rowDeleted: false,
    name: organization ? 'Example Organization' : 'Example Client',
    email: 'client@example.com',
    contactNumber1: '9876543210',
    contactNumber2: '9876543211',
    balance: '100',
    address: 'Example Address',
    state: 'West Bengal',
    pincode: '700001',
    fathersName: organization || emptyFatherName ? '' : 'Example Father',
    spouseName: emptyFatherName ? 'Example Spouse' : null,
    contactPersonNameForOrg: organization ? 'Example Contact' : null,
    contactPersonDesignationForOrg: organization ? 'Manager' : null,
    clientSource: 'Referred',
    refFirmName: 'Example Firm',
    firmContactNumber: '9876543212',
    refFirmContactPersonName: 'Example Referrer',
    refFirmAddress: 'Example Firm Address',
    refFirmEmail: 'firm@example.com',
  );
}

Future<void> _pumpEditor(WidgetTester tester, Client client) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: AddOrEditClient(edit: true, client: client)),
    ),
  );
  await tester.pumpAndSettle();
}

ElevatedButton _updateButton(WidgetTester tester) {
  return tester.widget<ElevatedButton>(
    find.widgetWithText(ElevatedButton, 'Update Client'),
  );
}

void main() {
  testWidgets('new client form does not show a balance field', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: AddOrEditClient())),
    );
    expect(find.text('Enter balance amount'), findsNothing);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is CustomTextField && widget.title == 'Balance',
      ),
      findsNothing,
    );
  });

  for (final organization in [false, true]) {
    testWidgets(
      'text edits enable Update Client and reverting disables it for ${organization ? 'organizations' : 'individuals'}',
      (tester) async {
        await _pumpEditor(tester, _client(organization: organization));
        expect(_updateButton(tester).onPressed, isNull);
        expect(find.text('Enter balance amount'), findsNothing);
        expect(
          find.byWidgetPredicate(
            (widget) => widget is CustomTextField && widget.title == 'Balance',
          ),
          findsNothing,
        );

        final fields = tester
            .widgetList<CustomTextField>(find.byType(CustomTextField))
            .toList();
        for (final field in fields) {
          final original = field.controller!.text;
          final input = find.descendant(
            of: find.byWidgetPredicate(
              (widget) =>
                  widget is CustomTextField &&
                  widget.controller == field.controller,
            ),
            matching: find.byType(TextFormField),
          );
          await tester.ensureVisible(input);
          await tester.enterText(input, '');
          await tester.pump();
          expect(
            _updateButton(tester).onPressed,
            isNotNull,
            reason: 'Clearing ${field.title} should enable Update Client',
          );

          await tester.enterText(input, original);
          await tester.pump();
          expect(
            _updateButton(tester).onPressed,
            isNull,
            reason: 'Restoring ${field.title} should disable Update Client',
          );
        }
      },
    );
  }

  testWidgets('contact type changes enable Update Client without text edits', (
    tester,
  ) async {
    await _pumpEditor(tester, _client());
    expect(_updateButton(tester).onPressed, isNull);

    final dropdown = find.byWidgetPredicate(
      (widget) =>
          widget is CustomDropdown<String> && widget.title == 'Contact Type',
    );
    await tester.ensureVisible(dropdown);
    await tester.tap(
      find.descendant(of: dropdown, matching: find.text('Father')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Spouse').last);
    await tester.pumpAndSettle();
    expect(_updateButton(tester).onPressed, isNotNull);

    await tester.tap(
      find.descendant(of: dropdown, matching: find.text('Spouse')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Father').last);
    await tester.pumpAndSettle();
    expect(_updateButton(tester).onPressed, isNull);
  });

  testWidgets('empty father name with a spouse starts without changes', (
    tester,
  ) async {
    await _pumpEditor(tester, _client(emptyFatherName: true));
    expect(_updateButton(tester).onPressed, isNull);
  });
}
