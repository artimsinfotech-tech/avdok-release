import 'package:avdok/all_pages_and_component_tree/Accounts/Invoice/Common/invoice_reference_details.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('case table keeps only the columns that have a value', () {
    final t = caseDetailsTableOf(
      caseNumber: 'CS/1/2026',
      diaryNo: '  ',
      applicant: 'A',
      respondent: null,
      ourSide: 'Applicant',
    )!;
    expect(t.headers, ['Case No.', 'Applicant']);
    expect(t.rows.single, ['CS/1/2026', 'A (Client)']);
  });

  test('case table is null when the case has nothing to print', () {
    expect(caseDetailsTableOf(caseNumber: '', applicant: ' '), isNull);
  });

  test('reference table keeps only selected fields that have a value', () {
    final t = referenceTableOf(
      cards: [
        {
          InvoiceReferenceField.fileNumber: 'F-1',
          InvoiceReferenceField.sourcingPersonName: '',
        },
      ],
      selected: InvoiceReferenceField.values.toSet(),
    )!;
    expect(t.headers, ['File No.']);
  });
}
