import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Function/client_reports_excel.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Function/generate_ledger_pdf.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Function/generate_sale_analysis_pdf.dart';
import 'package:avdok/services/xlsx_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

LedgerEntry _ledgerEntry({
  required DateTime date,
  required double balance,
  String type = 'Invoice',
  String number = '',
  String paymentMode = '',
  double invoiceAmount = 0,
  double paymentAmount = 0,
  String adjustedInvoice = '',
}) => LedgerEntry(
  date: date,
  type: type,
  number: number,
  paymentMode: paymentMode,
  invoiceAmount: invoiceAmount,
  paymentAmount: paymentAmount,
  balance: balance,
  adjustedInvoice: adjustedInvoice,
);

XlsxRow _row(XlsxTable table, String label) =>
    table.rows.singleWhere((row) => row.cell(0) == label);

XmlDocument _sheetXml(Uint8List bytes) {
  final archive = ZipDecoder().decodeBytes(bytes);
  final sheet = archive.findFile('xl/worksheets/sheet1.xml')!;
  return XmlDocument.parse(utf8.decode(sheet.content));
}

XmlElement _cell(XmlDocument sheet, String reference) => sheet
    .findAllElements('c', namespace: '*')
    .singleWhere((cell) => cell.getAttribute('r') == reference);

void _expectNumericCell(XmlDocument sheet, String reference, num value) {
  final cell = _cell(sheet, reference);
  expect(cell.getAttribute('t'), isNot('inlineStr'));
  expect(
    num.parse(cell.findElements('v', namespace: '*').single.innerText),
    value,
  );
}

void main() {
  group('General Ledger Excel', () {
    test(
      'separates opening carry-forward and retains period totals and credit',
      () {
        final bytes = buildGeneralLedgerXlsx(
          entries: [
            _ledgerEntry(
              date: DateTime(2026, 3, 31),
              type: 'Opening',
              balance: 1250.75,
            ),
            _ledgerEntry(
              date: DateTime(2026, 4, 2),
              number: '0000123',
              invoiceAmount: 1000.5,
              balance: 2251.25,
            ),
            _ledgerEntry(
              date: DateTime(2026, 4, 3),
              type: 'Payment',
              number: '0000042',
              paymentMode: 'UPI',
              paymentAmount: 2600.25,
              balance: -349,
              adjustedInvoice: '0000123, 发票-0001',
            ),
          ],
          clientName: 'Müller & associés <法律> ⚖',
          financialYear: 'FY 26-27',
          firmName: 'न्याय & Co.',
        );
        final table = decodeXlsx(bytes);
        final sheet = _sheetXml(bytes);
        final header = _row(table, 'Date');
        final data = table.rows
            .where((row) => row.number > header.number)
            .take(3)
            .toList();
        final totals = _row(table, 'Period Totals / Closing Balance');

        expect(table.sheetName, 'General Ledger');
        expect(table.rows.first.cell(0), 'General Ledger');
        expect(table.rows[1].cell(0), 'न्याय & Co.');
        expect(_row(table, 'Client').cell(1), 'Müller & associés <法律> ⚖');
        expect(_row(table, 'Financial Year').cell(1), 'FY 26-27');
        expect(_row(table, 'Opening Balance').cell(1), '1250.75');
        expect(_row(table, 'Period Billed').cell(1), '1000.5');
        expect(_row(table, 'Total Billed').cell(1), '2251.25');
        expect(_row(table, 'Total Received').cell(1), '2600.25');
        expect(_row(table, 'Balance').cell(1), '-349');
        expect(data[0].cell(1), 'Opening Balance');
        expect(data[0].cell(4), isEmpty);
        expect(data[0].cell(5), isEmpty);
        expect(data[0].cell(6), '1250.75');
        expect(data[1].cell(2), '0000123');
        expect(data[2].cell(2), '0000042');
        expect(data[2].cell(3), 'UPI');
        expect(data[2].cell(7), '0000123, 发票-0001');
        expect(totals.cell(4), '1000.5');
        expect(totals.cell(5), '2600.25');
        expect(totals.cell(6), '-349');
        expect(data.map((row) => xlsxSerialToDate(num.parse(row.cell(0)))), [
          DateTime(2026, 3, 31),
          DateTime(2026, 4, 2),
          DateTime(2026, 4, 3),
        ]);
        expect(
          _cell(sheet, 'A${header.number}').getAttribute('s'),
          XlsxStyle.headerAccent.xfId.toString(),
        );
        expect(
          _cell(sheet, 'B${data[0].number}').getAttribute('s'),
          XlsxStyle.labelAccent.xfId.toString(),
        );
        expect(
          _cell(sheet, 'A${data[1].number}').getAttribute('s'),
          XlsxStyle.date.xfId.toString(),
        );
        expect(
          _cell(sheet, 'C${data[1].number}').getAttribute('t'),
          'inlineStr',
        );
        _expectNumericCell(
          sheet,
          'A${data[1].number}',
          num.parse(data[1].cell(0)),
        );
        _expectNumericCell(sheet, 'E${data[1].number}', 1000.5);
        _expectNumericCell(sheet, 'F${data[2].number}', 2600.25);
        _expectNumericCell(sheet, 'G${totals.number}', -349);
      },
    );

    test(
      'a negative opening is not counted as a payment or current invoice',
      () {
        final table = decodeXlsx(
          buildGeneralLedgerXlsx(
            entries: [
              _ledgerEntry(
                date: DateTime(2026, 3, 31),
                type: 'Opening',
                balance: -500,
              ),
              _ledgerEntry(
                date: DateTime(2026, 4, 1),
                type: 'Payment',
                paymentAmount: 250,
                balance: -750,
              ),
            ],
            clientName: 'Client',
            financialYear: 'FY 26-27',
          ),
        );

        expect(_row(table, 'Opening Balance').cell(1), '-500');
        expect(_row(table, 'Period Billed').cell(1), '0');
        expect(_row(table, 'Total Billed').cell(1), '-500');
        expect(_row(table, 'Total Received').cell(1), '250');
        expect(_row(table, 'Balance').cell(1), '-750');
        expect(_row(table, 'Period Totals / Closing Balance').cell(4), '0');
      },
    );

    test('retains invoice-row payments without adding another receipt row', () {
      final table = decodeXlsx(
        buildGeneralLedgerXlsx(
          entries: [
            _ledgerEntry(
              date: DateTime(2026, 4, 1),
              number: '0001',
              invoiceAmount: 750,
              paymentAmount: 750,
              balance: 0,
            ),
            _ledgerEntry(
              date: DateTime(2026, 4, 2),
              number: '0002',
              invoiceAmount: 250,
              balance: 250,
            ),
          ],
          clientName: 'Client',
          financialYear: 'All Years',
        ),
      );

      expect(_row(table, 'Total Billed').cell(1), '1000');
      expect(_row(table, 'Total Received').cell(1), '750');
      expect(_row(table, 'Balance').cell(1), '250');
      expect(table.rows.where((row) => row.cell(1) == 'Invoice'), hasLength(2));
      expect(table.rows.where((row) => row.cell(1) == 'Payment'), isEmpty);
    });

    test('an opening-only ledger has zero period totals', () {
      final table = decodeXlsx(
        buildGeneralLedgerXlsx(
          entries: [
            _ledgerEntry(
              date: DateTime(2026, 3, 31),
              type: 'Opening',
              balance: 82.5,
            ),
          ],
          clientName: 'Opening only',
          financialYear: 'FY 26-27',
        ),
      );
      final totals = _row(table, 'Period Totals / Closing Balance');

      expect(_row(table, 'Total Billed').cell(1), '82.5');
      expect(_row(table, 'Total Received').cell(1), '0');
      expect(totals.cell(4), '0');
      expect(totals.cell(5), '0');
      expect(totals.cell(6), '82.5');
    });

    test(
      'empty ledgers still contain headers, zero totals, and an empty message',
      () {
        final bytes = buildGeneralLedgerXlsx(
          entries: [],
          clientName: 'No entries',
          financialYear: 'All Years',
        );
        final table = decodeXlsx(bytes);
        final totals = _row(table, 'Period Totals / Closing Balance');

        expect(_row(table, 'Date').cell(6), 'Running Balance');
        for (final label in [
          'Opening Balance',
          'Period Billed',
          'Total Billed',
          'Total Received',
          'Balance',
        ]) {
          expect(_row(table, label).cell(1), '0');
        }
        expect(totals.cell(4), '0');
        expect(totals.cell(5), '0');
        expect(totals.cell(6), '0');
        expect(_row(table, 'No entries for this period.'), isNotNull);
        _expectNumericCell(_sheetXml(bytes), 'G${totals.number}', 0);
      },
    );
  });

  group('Sale Analysis Excel', () {
    test(
      'exports selected clients, period, statuses, typed dates and amounts',
      () {
        final bytes = buildSaleAnalysisXlsx(
          entries: [
            SaleAnalysisEntry(
              date: DateTime(2026, 10, 31),
              invoiceNumber: '0000123',
              clientName: '李 & 李 <法律>',
              amount: 500.75,
              paymentStatus: 'Paid',
            ),
            SaleAnalysisEntry(
              date: DateTime(2026, 10, 20),
              invoiceNumber: 'INV-00002',
              clientName: 'Élodie ⚖',
              amount: 125.5,
              paymentStatus: 'Partial',
            ),
            SaleAnalysisEntry(
              date: DateTime(2026, 10, 1),
              invoiceNumber: '00000',
              clientName: '李 & 李 <法律>',
              amount: -25,
              paymentStatus: 'Unpaid',
            ),
          ],
          clientNames: ['李 & 李 <法律>', 'Élodie ⚖', 'No invoices client'],
          period: 'Custom',
          fromDate: DateTime(2026, 10, 1),
          toDate: DateTime(2026, 10, 31, 23, 59, 59),
          firmName: 'न्याय & Co.',
        );
        final table = decodeXlsx(bytes);
        final sheet = _sheetXml(bytes);
        final header = _row(table, 'Invoice Date');
        final data = table.rows
            .where((row) => row.number > header.number)
            .take(3)
            .toList();
        final totals = _row(table, 'Total');

        expect(table.sheetName, 'Sale Analysis');
        expect(table.rows.first.cell(0), 'Sale Analysis');
        expect(table.rows[1].cell(0), 'न्याय & Co.');
        expect(
          _row(table, 'Selected Clients').cell(1),
          '李 & 李 <法律>, Élodie ⚖, No invoices client',
        );
        expect(_row(table, 'Period').cell(1), 'Custom');
        expect(
          xlsxSerialToDate(num.parse(_row(table, 'From Date').cell(1))),
          DateTime(2026, 10, 1),
        );
        expect(
          xlsxSerialToDate(num.parse(_row(table, 'To Date').cell(1))),
          DateTime(2026, 10, 31),
        );
        expect(_row(table, 'Total Invoices').cell(1), '3');
        expect(_row(table, 'Total Amount').cell(1), '601.25');
        expect(_row(table, 'Paid').cell(1), '1');
        expect(_row(table, 'Partial').cell(1), '1');
        expect(_row(table, 'Unpaid').cell(1), '1');
        expect(data.map((row) => row.cell(1)), [
          '0000123',
          'INV-00002',
          '00000',
        ]);
        expect(data.map((row) => row.cell(4)), ['Paid', 'Partial', 'Unpaid']);
        expect(data[0].cell(2), '李 & 李 <法律>');
        expect(totals.cell(3), '601.25');
        expect(
          _cell(sheet, 'A${header.number}').getAttribute('s'),
          XlsxStyle.headerAccent.xfId.toString(),
        );
        expect(
          _cell(sheet, 'B${data[0].number}').getAttribute('t'),
          'inlineStr',
        );
        expect(
          _cell(sheet, 'A${data[0].number}').getAttribute('s'),
          XlsxStyle.date.xfId.toString(),
        );
        _expectNumericCell(
          sheet,
          'A${data[0].number}',
          num.parse(data[0].cell(0)),
        );
        _expectNumericCell(sheet, 'D${data[0].number}', 500.75);
        _expectNumericCell(sheet, 'D${data[2].number}', -25);
        _expectNumericCell(sheet, 'D${totals.number}', 601.25);
        _expectNumericCell(
          sheet,
          'B${_row(table, 'Total Invoices').number}',
          3,
        );
      },
    );

    test('empty sales retain selected filters and zero numeric totals', () {
      final bytes = buildSaleAnalysisXlsx(
        entries: [],
        clientNames: ['Client without invoices'],
        period: 'Today',
      );
      final table = decodeXlsx(bytes);
      final totals = _row(table, 'Total');

      expect(
        _row(table, 'Selected Clients').cell(1),
        'Client without invoices',
      );
      expect(_row(table, 'Period').cell(1), 'Today');
      expect(table.rows.any((row) => row.cell(0) == 'From Date'), isFalse);
      expect(table.rows.any((row) => row.cell(0) == 'To Date'), isFalse);
      for (final label in [
        'Total Invoices',
        'Total Amount',
        'Paid',
        'Partial',
        'Unpaid',
      ]) {
        expect(_row(table, label).cell(1), '0');
      }
      expect(_row(table, 'Invoice Date').cell(4), 'Payment Status');
      expect(_row(table, 'No entries for this period.'), isNotNull);
      _expectNumericCell(_sheetXml(bytes), 'D${totals.number}', 0);
    });

    test('preserves unknown statuses and counts them as unpaid like PDF', () {
      final table = decodeXlsx(
        buildSaleAnalysisXlsx(
          entries: [
            SaleAnalysisEntry(
              date: DateTime(2026, 10, 1),
              invoiceNumber: '=00001',
              clientName: 'Unknown Client',
              amount: 0,
              paymentStatus: 'Pending review',
            ),
          ],
          clientNames: [],
          period: 'This Month',
        ),
      );
      final invoice = table.rows.singleWhere((row) => row.cell(1) == '=00001');

      expect(_row(table, 'Total Invoices').cell(1), '1');
      expect(_row(table, 'Total Amount').cell(1), '0');
      expect(_row(table, 'Unpaid').cell(1), '1');
      expect(invoice.cell(2), 'Unknown Client');
      expect(invoice.cell(4), 'Pending review');
    });
  });
}
