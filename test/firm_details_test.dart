import 'dart:convert';

import 'package:avdok/Global/widgets/custom_textfield.dart';
import 'package:avdok/all_pages_and_component_tree/Onboarding/Web/firm_details_comp_common_child.dart';
import 'package:avdok/all_pages_and_component_tree/Settings/Phone/view_or_edit.dart';
import 'package:avdok/models/firm_model.dart';
import 'package:avdok/services/globals.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

FirmModel _firm({String? phone = '9876543210'}) => FirmModel(
  id: 'test-firm',
  createdAt: DateTime.utc(2026, 10, 27),
  firmName: 'Example Firm',
  email: 'office@example.com',
  phone: phone,
  website: 'https://example.com',
  establishmentDate: DateTime(2020, 1, 1),
  landmark: 'Example Landmark',
  city: 'Kolkata',
  pincode: '700001',
  state: 'West Bengal',
  ownerId: 'test-owner',
  usedStorage: 1024,
  allocatedStorage: 4096,
  subscriptionId: 'test-subscription',
  paidUptoDate: DateTime(2026, 12, 31),
);

Finder _input(String title) => find.descendant(
  of: find.byWidgetPredicate(
    (widget) => widget is CustomTextField && widget.title == title,
  ),
  matching: find.byType(TextFormField),
);

ElevatedButton _saveButton(WidgetTester tester) =>
    tester.widget<ElevatedButton>(
      find.widgetWithText(ElevatedButton, 'Save Changes'),
    );

Future<void> _pumpEditor(WidgetTester tester, {required bool phone}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => phone
                    ? const ViewOrEditPage(type: ViewOrEditType.firm)
                    : const Scaffold(
                        body: SingleChildScrollView(
                          padding: EdgeInsets.all(24),
                          child: FirmDetailsCompCommonChild(
                            hideHeading: true,
                            prefill: true,
                          ),
                        ),
                      ),
              ),
            ),
            child: const Text('Open editor'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open editor'));
  await tester.pumpAndSettle();
}

Future<void> _enterContactDetails(
  WidgetTester tester, {
  required String email,
  required String firmPhone,
  required String website,
}) async {
  for (final (title, value) in [
    ('Email', email),
    ('Phone', firmPhone),
    ('Website', website),
  ]) {
    final input = _input(title);
    await tester.ensureVisible(input);
    await tester.enterText(input, value);
    await tester.pump();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final requests = <http.Request>[];

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://example.supabase.co',
      anonKey: 'test-anon-key',
      httpClient: MockClient((request) async {
        if (request.method == 'PATCH' && request.url.path == '/rest/v1/firms') {
          requests.add(request);
          return http.Response('', 204, request: request);
        }
        throw StateError(
          'Unexpected request: ${request.method} ${request.url}',
        );
      }),
      authOptions: const FlutterAuthClientOptions(autoRefreshToken: false),
    );
    await Globals.init();
  });

  setUp(() {
    requests.clear();
    Globals.internet.value = true;
    Globals.firmDetails = _firm();
  });

  tearDown(() {
    Globals.firmDetails = null;
  });

  tearDownAll(() async {
    await Supabase.instance.dispose();
  });

  testWidgets('onboarding includes optional email, phone and website fields', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: FirmDetailsCompCommonChild()),
        ),
      ),
    );

    for (final title in ['Email', 'Phone', 'Website']) {
      final input = tester.widget<TextFormField>(_input(title));
      expect(input.controller!.text, isEmpty);
      expect(input.validator!(''), isNull);
    }
    expect(
      tester
          .widget<TextField>(
            find.descendant(
              of: _input('Email'),
              matching: find.byType(TextField),
            ),
          )
          .keyboardType,
      TextInputType.emailAddress,
    );
    expect(
      tester
          .widget<TextField>(
            find.descendant(
              of: _input('Phone'),
              matching: find.byType(TextField),
            ),
          )
          .keyboardType,
      TextInputType.phone,
    );
    final phoneInput = tester.widget<TextFormField>(_input('Phone'));
    expect(phoneInput.validator!('9876543210'), isNull);
    expect(phoneInput.validator!('987654321'), isNotNull);
    expect(phoneInput.validator!('98765432101'), isNotNull);
  });

  for (final phone in [false, true]) {
    final platform = phone ? 'phone' : 'shared';

    testWidgets('$platform editor prefills and tracks all contact fields', (
      tester,
    ) async {
      await _pumpEditor(tester, phone: phone);
      expect(_saveButton(tester).onPressed, isNull);

      for (final (title, expected) in [
        ('Email', _firm().email),
        ('Phone', _firm().phone),
        ('Website', _firm().website),
      ]) {
        final input = _input(title);
        final field = tester.widget<TextFormField>(input);
        final original = field.controller!.text;
        expect(original, expected);

        await tester.ensureVisible(input);
        await tester.enterText(input, '');
        await tester.pump();
        expect(_saveButton(tester).onPressed, isNotNull);

        await tester.enterText(input, original);
        await tester.pump();
        expect(_saveButton(tester).onPressed, isNull);
      }
    });

    testWidgets(
      '$platform editor saves contact details and preserves metadata',
      (tester) async {
        await _pumpEditor(tester, phone: phone);
        await _enterContactDetails(
          tester,
          email: 'new@example.com',
          firmPhone: '9123456780',
          website: '  https://new.example.com  ',
        );
        final save = find.widgetWithText(ElevatedButton, 'Save Changes');
        await tester.ensureVisible(save);
        await tester.tap(save);
        await tester.pumpAndSettle();

        expect(requests, hasLength(1));
        expect(requests.single.url.queryParameters['id'], 'eq.test-firm');
        final payload =
            jsonDecode(requests.single.body) as Map<String, dynamic>;
        expect(payload['email'], 'new@example.com');
        expect(payload['phone'], '9123456780');
        expect(payload['website'], 'https://new.example.com');
        expect(payload.containsKey('firm_logo'), isFalse);
        expect(Globals.firmDetails!.email, payload['email']);
        expect(Globals.firmDetails!.phone, payload['phone']);
        expect(Globals.firmDetails!.website, payload['website']);
        expect(Globals.firmDetails!.subscriptionId, _firm().subscriptionId);
        expect(Globals.firmDetails!.usedStorage, _firm().usedStorage);
        expect(Globals.firmDetails!.allocatedStorage, _firm().allocatedStorage);
        expect(Globals.firmDetails!.paidUptoDate, _firm().paidUptoDate);

        final prefs = await SharedPreferences.getInstance();
        final cached =
            jsonDecode(prefs.getString('firmDetails')!) as Map<String, dynamic>;
        expect(cached['email'], payload['email']);
        expect(cached['phone'], payload['phone']);
        expect(cached['website'], payload['website']);
      },
    );

    testWidgets('$platform editor clears saved contact details with nulls', (
      tester,
    ) async {
      await _pumpEditor(tester, phone: phone);
      await _enterContactDetails(tester, email: '', firmPhone: '', website: '');
      final save = find.widgetWithText(ElevatedButton, 'Save Changes');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();

      expect(requests, hasLength(1));
      final payload = jsonDecode(requests.single.body) as Map<String, dynamic>;
      expect(payload, containsPair('email', null));
      expect(payload, containsPair('phone', null));
      expect(payload, containsPair('website', null));
      expect(Globals.firmDetails!.email, isNull);
      expect(Globals.firmDetails!.phone, isNull);
      expect(Globals.firmDetails!.website, isNull);
      final prefs = await SharedPreferences.getInstance();
      final cached =
          jsonDecode(prefs.getString('firmDetails')!) as Map<String, dynamic>;
      expect(cached, containsPair('phone', null));
    });

    testWidgets('$platform editor leaves an absent phone optional', (
      tester,
    ) async {
      Globals.firmDetails = _firm(phone: null);
      await _pumpEditor(tester, phone: phone);
      final field = tester.widget<TextFormField>(_input('Phone'));
      expect(field.controller!.text, isEmpty);
      expect(field.validator!(''), isNull);
      expect(_saveButton(tester).onPressed, isNull);
    });

    testWidgets('$platform editor rejects an invalid non-empty phone', (
      tester,
    ) async {
      await _pumpEditor(tester, phone: phone);
      final input = _input('Phone');
      await tester.ensureVisible(input);
      await tester.enterText(input, '987654321');
      await tester.pump();
      expect(_saveButton(tester).onPressed, isNotNull);

      final save = find.widgetWithText(ElevatedButton, 'Save Changes');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();

      expect(requests, isEmpty);
      expect(Globals.firmDetails!.phone, _firm().phone);
      expect(tester.state<FormFieldState<String>>(input).hasError, isTrue);
    });

    testWidgets('$platform editor restricts phone input to ten digits', (
      tester,
    ) async {
      await _pumpEditor(tester, phone: phone);
      final input = _input('Phone');
      await tester.ensureVisible(input);
      await tester.enterText(input, '');
      await tester.pump();
      await tester.enterText(input, '12a345678901');
      await tester.pump();

      final field = tester.widget<TextFormField>(input);
      expect(field.controller!.text, '1234567890');
      expect(field.validator!(field.controller!.text), isNull);
    });

    testWidgets('$platform editor rejects an invalid non-empty email', (
      tester,
    ) async {
      await _pumpEditor(tester, phone: phone);
      await _enterContactDetails(
        tester,
        email: 'not-an-email',
        firmPhone: _firm().phone!,
        website: 'https://example.com',
      );
      final save = find.widgetWithText(ElevatedButton, 'Save Changes');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();

      expect(requests, isEmpty);
      expect(Globals.firmDetails!.email, _firm().email);
    });
  }
}
