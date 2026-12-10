import 'package:avdok/all_pages_and_component_tree/Accounts/Invoice/Common/invoice_reference_details.dart';
import 'package:avdok/database/database.dart';
import 'package:flutter_test/flutter_test.dart';

Invoice _invoice({String? file, String? extras, String? caseId}) => Invoice(
  id: 'i1',
  createdAt: DateTime(2026, 1, 1),
  rowDeleted: false,
  fileNumber: file,
  referenceDetails: extras,
  caseId: caseId,
);

void main() {
  test(
    'first card lives in the legacy columns, the rest in reference_details',
    () {
      final c = InvoiceReferenceControllers();
      c.cards.first[InvoiceReferenceField.fileNumber].text = ' fn-1 ';
      c.addCard();
      c.cards[1][InvoiceReferenceField.loanAccountNumber].text = 'la-2';
      c.cards[1][InvoiceReferenceField.sourcingPersonPhoneNumber].text = '99';
      c.addCard(); // stays empty: not stored

      final payload = c.toPayload();
      expect(payload['file_number'], 'FN-1');
      expect(parseExtraReferenceCards(payload['reference_details']), [
        {
          'file_number': null,
          'sourcing_person_name': null,
          'sourcing_person_phone_number': '99',
          'loan_account_number': 'LA-2',
        },
      ]);
    },
  );

  test('no extra cards: reference_details is not sent at all', () {
    final c = InvoiceReferenceControllers();
    c.cards.first[InvoiceReferenceField.fileNumber].text = 'a';
    expect(c.toPayload().containsKey('reference_details'), isFalse);
  });

  test('loading then removing every extra card clears the column', () {
    final c = InvoiceReferenceControllers();
    c.loadFrom(
      _invoice(file: 'A', extras: '[{"file_number":"B"},{"file_number":"C"}]'),
    );
    expect(c.cards.length, 3);
    c.removeCard(c.cards[2]);
    c.removeCard(c.cards[1]);
    final payload = c.toPayload();
    expect(payload.containsKey('reference_details'), isTrue);
    expect(payload['reference_details'], isNull);
  });

  test('referenceCardsOf lists non-empty cards in order', () {
    final cards = referenceCardsOf(
      _invoice(file: 'A', extras: '[{},{"file_number":"C"}]'),
    );
    expect(cards.map((m) => m[InvoiceReferenceField.fileNumber]), ['A', 'C']);
    expect(parseExtraReferenceCards('not json'), isEmpty);
  });
}
