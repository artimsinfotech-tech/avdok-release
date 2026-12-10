import 'package:avdok/Global/message_body/appointment_booked_body.dart';
import 'package:avdok/Global/message_body/appointment_cancelled_body.dart';
import 'package:avdok/Global/message_body/appointment_rescheduled_body.dart';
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

void main() {
  final templates = <String, String Function(FirmModel?)>{
    'confirmation': (firm) => appointmentBookedTemplate(
      customerName: 'Client Name',
      appointmentDate: 'October 28, 2026',
      startTime: '10:00 AM',
      endTime: '11:00 AM',
      firmName: 'Example Firm',
      advocateName: 'Advocate Name',
      firmDetails: firm,
    ),
    'cancellation': (firm) => appointmentCancelledTemplate(
      customerName: 'Client Name',
      appointmentDate: 'October 28, 2026',
      startTime: '10:00 AM',
      endTime: '11:00 AM',
      firmName: 'Example Firm',
      advocateName: 'Advocate Name',
      firmDetails: firm,
    ),
    'rescheduling': (firm) => appointmentRescheduledTemplate(
      customerName: 'Client Name',
      oldAppointmentDate: 'October 28, 2026',
      oldStartTime: '10:00 AM',
      oldEndTime: '11:00 AM',
      newAppointmentDate: 'October 29, 2026',
      newStartTime: '12:00 PM',
      newEndTime: '1:00 PM',
      firmName: 'Example Firm',
      advocateName: 'Advocate Name',
      firmDetails: firm,
    ),
  };

  for (final entry in templates.entries) {
    group('Appointment ${entry.key}', () {
      test('starts with the firm and ends with advocate and firm contacts', () {
        final html = entry.value(
          _firm(
            landmark: ' 12 Court Road ',
            city: ' Kolkata ',
            state: ' West Bengal ',
            pincode: ' 700001 ',
            phone: ' 9876543210 ',
            email: ' office@example.com ',
            website: ' https://example.com ',
          ),
        );

        expect(html, isNot(contains('Avdok')));
        expect(
          RegExp(
            r'font-size:18px;[^>]*>\s*Example Firm\s*</td>',
          ).hasMatch(html),
          isTrue,
        );
        final greeting = html.indexOf('Dear <strong>Client Name</strong>');
        final signature = html.indexOf('Regards,');
        final advocate = html.indexOf(
          '<strong>Advocate Name</strong>',
          signature,
        );
        final firm = html.indexOf('<strong>Example Firm</strong>', advocate);
        final address = html.indexOf(
          '12 Court Road, Kolkata, West Bengal, 700001',
          firm,
        );
        expect(greeting, greaterThan(0));
        expect(signature, greaterThan(greeting));
        expect(advocate, greaterThan(signature));
        expect(firm, greaterThan(advocate));
        expect(address, greaterThan(firm));
        expect(html, contains('Phone: 9876543210'));
        expect(html, contains('Email: office@example.com'));
        expect(html, contains('Website: https:&#47;&#47;example.com'));
      });

      test('omits absent contact details', () {
        for (final firm in [null, _firm()]) {
          final html = entry.value(firm);
          final signature = html.substring(html.indexOf('Regards,'));
          expect(signature, contains('<strong>Advocate Name</strong>'));
          expect(signature, contains('<strong>Example Firm</strong>'));
          expect(signature, isNot(contains('Phone:')));
          expect(signature, isNot(contains('Email:')));
          expect(signature, isNot(contains('Website:')));
          expect(signature, isNot(contains('null')));
          expect(
            signature,
            isNot(contains('<strong>Example Firm</strong><br>')),
          );
        }
      });

      test('omits whitespace-only contacts and empty address components', () {
        final html = entry.value(
          _firm(
            landmark: ' ',
            city: ' Kolkata ',
            state: '',
            pincode: ' ',
            phone: ' ',
            email: '\n',
            website: ' ',
          ),
        );
        final signature = html.substring(html.indexOf('Regards,'));
        expect(signature, contains('<strong>Example Firm</strong><br>Kolkata'));
        expect(signature, isNot(contains('Kolkata,')));
        expect(signature, isNot(contains('Phone:')));
        expect(signature, isNot(contains('Email:')));
        expect(signature, isNot(contains('Website:')));
      });

      test(
        'shows each optional contact independently without a blank address',
        () {
          final contacts = <FirmModel, String>{
            _firm(phone: '9876543210'): 'Phone: 9876543210',
            _firm(email: 'office@example.com'): 'Email: office@example.com',
            _firm(website: 'https://example.com'):
                'Website: https:&#47;&#47;example.com',
          };
          for (final contact in contacts.entries) {
            final html = entry.value(contact.key);
            final signature = html.substring(html.indexOf('Regards,'));
            expect(
              signature,
              contains('<strong>Example Firm</strong><br>${contact.value}'),
            );
            expect(signature, isNot(contains('<br><br>')));
          }
        },
      );

      test('escapes saved contact text as HTML', () {
        final html = entry.value(
          _firm(
            landmark: 'Court <Annex> & Office',
            website: 'https://example.com/?a=1&b=2',
          ),
        );
        final signature = html.substring(html.indexOf('Regards,'));
        expect(signature, contains('Court &lt;Annex&gt; &amp; Office'));
        expect(
          signature,
          contains('https:&#47;&#47;example.com&#47;?a=1&amp;b=2'),
        );
        expect(signature, isNot(contains('<Annex>')));
      });
    });
  }

  group('Appointment message', () {
    const raw = 'Bring ID <b>proof</b> & papers.\nCome 10 min early.';

    final withMessage = <String, String>{
      'confirmation': appointmentBookedTemplate(
        customerName: 'Client Name',
        appointmentDate: 'October 28, 2026',
        startTime: '10:00 AM',
        endTime: '11:00 AM',
        firmName: 'Example Firm',
        advocateName: 'Advocate Name',
        message: raw,
      ),
      'rescheduling': appointmentRescheduledTemplate(
        customerName: 'Client Name',
        oldAppointmentDate: 'October 28, 2026',
        oldStartTime: '10:00 AM',
        oldEndTime: '11:00 AM',
        newAppointmentDate: 'October 29, 2026',
        newStartTime: '12:00 PM',
        newEndTime: '1:00 PM',
        firmName: 'Example Firm',
        advocateName: 'Advocate Name',
        message: raw,
      ),
    };

    for (final entry in withMessage.entries) {
      test('${entry.key} shows the escaped message with line breaks', () {
        expect(entry.value, contains('Bring ID &lt;b&gt;proof&lt;&#47;b&gt;'));
        expect(entry.value, isNot(contains('<b>proof')));
        expect(entry.value, contains('<br>Come 10 min early.'));
      });
    }

    test('blank or missing message adds no message row', () {
      for (final m in <String?>[null, '', '   \n ']) {
        final html = appointmentBookedTemplate(
          customerName: 'Client Name',
          appointmentDate: 'October 28, 2026',
          startTime: '10:00 AM',
          endTime: '11:00 AM',
          firmName: 'Example Firm',
          advocateName: 'Advocate Name',
          message: m,
        );
        expect(html, isNot(contains('Message:')));
      }
    });
  });
}
