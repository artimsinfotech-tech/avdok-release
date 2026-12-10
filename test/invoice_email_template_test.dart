import 'package:avdok/Global/message_body/invoice_generated_body.dart';
import 'package:avdok/models/firm_model.dart';
import 'package:flutter_test/flutter_test.dart';

FirmModel _firm({
  String? landmark,
  String? city,
  String? state,
  String? pincode,
  String? phone,
  String? email,
  String? website,
}) => FirmModel(
  id: 'firm-id',
  createdAt: DateTime(2026, 10, 27),
  firmName: 'Example Firm',
  ownerId: 'owner-id',
  landmark: landmark,
  city: city,
  state: state,
  pincode: pincode,
  phone: phone,
  email: email,
  website: website,
);

String _template({FirmModel? firm, String? dueDate}) =>
    invoiceGeneratedTemplate(
      clientName: 'Client Name',
      invoiceNumber: 'INV-001',
      amount: '1500.00',
      firmName: 'Example Firm',
      advocateName: 'Sender Name',
      firmDetails: firm,
      dueDate: dueDate,
    );

void main() {
  test('invoice email uses firm branding and retains invoice details', () {
    final html = _template(dueDate: 'November 1, 2026');

    expect(html, contains('<title>Invoice Issued - Example Firm</title>'));
    expect(html, isNot(contains('Avdok')));
    expect(
      RegExp(r'font-size:18px;[^>]*>\s*Example Firm\s*</td>').hasMatch(html),
      isTrue,
    );
    expect(html, contains('Dear <strong>Client Name</strong>'));
    expect(html, contains('Rs. 1500.00'));
    expect(html, contains('Invoice No: <strong>INV-001</strong>'));
    expect(html, contains('Please find the attached invoice copy below.'));
    expect(
      html,
      contains('Payment Due Date: <strong>November 1, 2026</strong>'),
    );
  });

  test(
    'invoice signature lists the sender, firm, and saved contacts in order',
    () {
      final html = _template(
        firm: _firm(
          landmark: ' 12 Court Road ',
          city: ' Kolkata ',
          state: ' West Bengal ',
          pincode: ' 700001 ',
          phone: ' 9876543210 ',
          email: ' office@example.com ',
          website: ' https://example.com ',
        ),
      );
      final signature = html.indexOf('Regards,');
      final sender = html.indexOf('<strong>Sender Name</strong>', signature);
      final firm = html.indexOf('<strong>Example Firm</strong>', sender);
      final address = html.indexOf(
        '12 Court Road, Kolkata, West Bengal, 700001',
        firm,
      );
      final phone = html.indexOf('Phone: 9876543210', address);
      final email = html.indexOf('Email: office@example.com', phone);
      final website = html.indexOf(
        'Website: https:&#47;&#47;example.com',
        email,
      );

      expect(signature, greaterThan(html.indexOf('Dear <strong>Client Name')));
      expect(sender, greaterThan(signature));
      expect(firm, greaterThan(sender));
      expect(address, greaterThan(firm));
      expect(phone, greaterThan(address));
      expect(email, greaterThan(phone));
      expect(website, greaterThan(email));
    },
  );

  test(
    'missing firm contacts do not introduce blank lines or placeholders',
    () {
      for (final firm in [null, _firm()]) {
        final html = _template(firm: firm);
        final signature = html.substring(html.indexOf('Regards,'));

        expect(signature, contains('<strong>Sender Name</strong>'));
        expect(signature, contains('<strong>Example Firm</strong>'));
        expect(signature, isNot(contains('<strong>Example Firm</strong><br>')));
        expect(signature, isNot(contains('Phone:')));
        expect(signature, isNot(contains('Email:')));
        expect(signature, isNot(contains('Website:')));
        expect(signature, isNot(contains('null')));
      }
    },
  );

  test('whitespace-only contacts and empty address parts are omitted', () {
    final html = _template(
      firm: _firm(
        landmark: ' ',
        city: ' Kolkata ',
        state: '',
        pincode: '\n',
        phone: ' ',
        email: '\n',
        website: '',
      ),
    );
    final signature = html.substring(html.indexOf('Regards,'));

    expect(signature, contains('<strong>Example Firm</strong><br>Kolkata'));
    expect(signature, isNot(contains('Kolkata,')));
    expect(signature, isNot(contains('Phone:')));
    expect(signature, isNot(contains('Email:')));
    expect(signature, isNot(contains('Website:')));
  });

  test('each optional contact is shown independently without an address', () {
    final contacts = <FirmModel, String>{
      _firm(phone: '9876543210'): 'Phone: 9876543210',
      _firm(email: 'office@example.com'): 'Email: office@example.com',
      _firm(website: 'https://example.com'):
          'Website: https:&#47;&#47;example.com',
    };
    for (final contact in contacts.entries) {
      final html = _template(firm: contact.key);
      final signature = html.substring(html.indexOf('Regards,'));

      expect(
        signature,
        contains('<strong>Example Firm</strong><br>${contact.value}'),
      );
      expect(signature, isNot(contains('<br><br>')));
    }
  });

  test('firm names, sender names, and contact text are HTML-escaped', () {
    final html = invoiceGeneratedTemplate(
      clientName: 'Client Name',
      invoiceNumber: 'INV-001',
      amount: '1500.00',
      firmName: 'Law & <Partners>',
      advocateName: 'Sender <Name>',
      firmDetails: _firm(
        landmark: 'Court <Annex> & Office',
        website: 'https://example.com/?a=1&b=2',
      ),
    );

    expect(
      html,
      contains('<title>Invoice Issued - Law &amp; &lt;Partners&gt;</title>'),
    );
    expect(html, contains('<strong>Sender &lt;Name&gt;</strong>'));
    expect(html, contains('Court &lt;Annex&gt; &amp; Office'));
    expect(html, contains('https:&#47;&#47;example.com&#47;?a=1&amp;b=2'));
    expect(html, isNot(contains('<Partners>')));
    expect(html, isNot(contains('<Name>')));
    expect(html, isNot(contains('<Annex>')));
  });

  test('an absent due date stays omitted', () {
    expect(_template(), isNot(contains('Payment Due Date:')));
  });
}
