import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Common/report_excel_button.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Function/cash_flow_data.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Function/financial_reports_excel.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Function/generate_expense_report_pdf.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Function/gst_core.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Function/gst_export.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Function/gst_returns.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Function/profit_loss_data.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Function/report_excel.dart';
import 'package:avdok/services/xlsx_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

String _xml(Uint8List bytes, String path) => utf8.decode(
  ZipDecoder().decodeBytes(bytes).findFile(path)!.content as List<int>,
);

XlsxRow _row(XlsxTable table, String label) =>
    table.rows.firstWhere((r) => r.cell(0) == label);

XlsxRow _statementRow(XlsxTable table, String label) {
  final header = table.rows.firstWhere((r) => r.cell(0) == 'Particulars');
  return table.rows.firstWhere(
    (r) => r.number > header.number && r.cell(0) == label,
  );
}

Uint8List _sample(double amount) => buildReportXlsx(
  title: 'Test Report',
  firmName: 'Law Firm',
  tables: [
    ReportExcelTable(
      name: 'Data',
      headers: const ['Number', 'Date', 'Amount', 'Text'],
      rows: [
        ['000123', DateTime(2026, 10, 3), amount, '=SUM(A1:A2)'],
      ],
      totals: ['Total', null, amount, null],
    ),
  ],
);

void main() {
  group('shared Excel workbook', () {
    test('uses orange headers and pale orange totals, also for GST', () {
      final workbook = _sample(12345.67);
      final g = buildGstr1(
        buildGstDataset(
          firmGstin: '19AAUCA4952G1Z6',
          invoices: const [],
          clients: const [],
        ),
        GstPeriod.month(2026, 6),
      );
      for (final bytes in [
        workbook,
        buildGstr1Xlsx(g),
        buildTablesXlsx([gstr1SummaryTable(g)]),
      ]) {
        final styles = _xml(bytes, 'xl/styles.xml');
        expect(styles, contains('FFFF852F'));
        expect(styles, contains('FFFFEAD9'));
        expect(styles, isNot(contains('FF3F7EBF')));
        expect(styles, isNot(contains('FFDCE6F1')));
      }
    });

    test(
      'preserves typed dates and numbers, text IDs, and formula-like text',
      () {
        final bytes = _sample(12345.67);
        final table = decodeXlsx(bytes, sheetName: 'Data');
        final row = _row(table, '000123');
        expect(row.cell(2), '12345.67');
        expect(row.cell(3), '=SUM(A1:A2)');
        expect(xlsxSerialToDate(num.parse(row.cell(1))), DateTime(2026, 10, 3));
        final xml = _xml(bytes, 'xl/worksheets/sheet1.xml');
        expect(xml, contains('s="8"><v>46298</v>'));
        expect(xml, contains('s="6"><v>12345.67</v>'));
        expect(xml, contains('s="11"><v>12345.67</v>'));
        expect(xml, isNot(contains('<f>')));
      },
    );

    test('sanitizes filenames and makes safe unique worksheet names', () {
      final bytes = buildReportXlsx(
        title: 'Report',
        tables: [
          for (final name in ['A/B', 'a:b', '', "'name'"])
            ReportExcelTable(name: name, headers: const ['ID'], rows: const []),
        ],
      );
      final workbook = _xml(bytes, 'xl/workbook.xml');
      expect(workbook, contains('name="A B"'));
      expect(workbook, contains('name="a b 2"'));
      expect(workbook, contains('name="Report"'));
      expect(workbook, contains('name="name"'));
      expect(
        reportExcelFileName(
          'General Ledger',
          subject: 'A/B:Client',
          period: '2026-27',
        ),
        'General Ledger - A_B_Client - 2026-27.xlsx',
      );
    });
  });

  group('expense report Excel', () {
    test('exports details and totals, with no monthly breakdown', () {
      final bytes = buildExpenseReportXlsx(
        financialYear: '2026-27',
        monthLabel: 'October 2026',
        typeLabel: 'All Types',
        entries: [
          ExpenseReportEntry(
            date: DateTime(2026, 10, 3),
            number: 'EXP-001',
            details: 'Court fees',
            type: 'Cash',
            mode: 'UPI',
            amount: 12500.75,
            paid: 12500.75,
          ),
          ExpenseReportEntry(
            date: DateTime(2026, 10, 5),
            number: 'EXP-002',
            details: 'Office rent',
            type: 'Credit',
            mode: 'Bank',
            amount: 10000,
            paid: 3000,
          ),
        ],
      );
      final table = decodeXlsx(bytes, sheetName: 'Expenses');
      final detail = table.rows.firstWhere((r) => r.cell(1) == 'EXP-002');
      expect(detail.cells.sublist(5), ['10000', '3000', '7000']);
      expect(_row(table, 'Total').cells.sublist(5), [
        '22500.75',
        '15500.75',
        '7000',
      ]);
      expect(_row(table, 'Month').cell(1), 'October 2026');
      final workbook = _xml(bytes, 'xl/workbook.xml');
      expect(RegExp('<sheet name=').allMatches(workbook), hasLength(1));
      expect(workbook, isNot(contains('Breakdown')));
    });

    test('empty periods export headings and zero totals', () {
      final table = decodeXlsx(
        buildExpenseReportXlsx(
          entries: const [],
          financialYear: '2026-27',
          monthLabel: 'November 2026',
          typeLabel: 'Cash',
        ),
      );
      expect(_row(table, 'Total Entries').cell(1), '0');
      expect(_row(table, 'Total').cell(5), '0');
      expect(
        table.rows.any((r) => r.cell(0) == 'No entries for this period.'),
        isTrue,
      );
    });
  });

  group('financial statements Excel', () {
    final months = List.generate(12, (_) => PnlFigures());
    months[0] = PnlFigures()
      ..sales = 100000.50
      ..regularExpenses = 10000
      ..salary = 30000
      ..employerPf = 3600
      ..deductionsSaved = 1000;
    months[3] = PnlFigures()..regularExpenses = 5000;
    final pnl = PnlResult(fyStart: 2026, months: months, loanOutstanding: 0);

    for (final view in PnlView.values) {
      test(
        'profit and loss exports $view columns and underlying calculations',
        () {
          final columns = buildPnlColumns(pnl, view);
          final table = decodeXlsx(
            buildProfitLossXlsx(
              financialYear: '2026-27',
              viewLabel: view.name,
              columns: columns,
              total: pnl.total,
            ),
          );
          final totalIndex = columns.indexWhere((c) => c.isTotal) + 1;
          expect(
            num.parse(_row(table, 'NET PROFIT / (LOSS)').cell(totalIndex)),
            52400.50,
          );
          expect(
            num.parse(_statementRow(table, 'Total Expenses').cell(totalIndex)),
            47600,
          );
          expect(_row(table, 'Total Expenses').cell(1), '47600');
          expect(
            _row(
              table,
              'Less: absence, leave & penalty deductions',
            ).cell(totalIndex),
            '-1000',
          );
          if (view == PnlView.year) {
            final profit = _row(table, 'NET PROFIT / (LOSS)');
            expect(
              num.parse(profit.cell(2)),
              closeTo(pnl.total.marginPercent!, 0.001),
            );
          }
        },
      );
    }

    for (final view in PnlView.values) {
      test(
        'cash flow exports $view with chained opening and closing balances',
        () {
          final months = List.generate(12, (_) => CashFigures());
          months[0] = CashFigures()
            ..clientReceipts = 10000
            ..regularExpensesPaid = 3000;
          months[3] = CashFigures()..loansGiven = 2000;
          final result = CashResult(
            fyStart: 2026,
            months: months,
            opening: 500,
            receivable: 0,
            payable: 0,
            loanOutstanding: 0,
            unpaidPayslips: 0,
          );
          final columns = buildCashColumns(result, view);
          final table = decodeXlsx(
            buildCashFlowXlsx(
              financialYear: '2026-27',
              viewLabel: view.name,
              columns: columns,
              fyTotal: columns.last,
            ),
          );
          final totalIndex = columns.length;
          expect(_row(table, 'NET CHANGE IN CASH').cell(totalIndex), '5000');
          expect(
            _row(table, 'Opening cash (estimated)').cell(totalIndex),
            '500',
          );
          expect(
            _row(table, 'Closing cash (estimated)').cell(totalIndex),
            '5500',
          );
          expect(_row(table, 'Loans given to staff').cell(totalIndex), '-2000');
          if (view == PnlView.quarter) {
            expect(_row(table, 'Opening cash (estimated)').cell(2), '7500');
            expect(_row(table, 'Closing cash (estimated)').cell(2), '5500');
          }
        },
      );
    }

    test(
      'profit margin stays blank with no revenue and losses stay negative',
      () {
        final figures = PnlFigures()..regularExpenses = 1500.75;
        final table = decodeXlsx(
          buildProfitLossXlsx(
            financialYear: '2026-27',
            viewLabel: 'Full Year',
            total: figures,
            columns: [
              PnlColumn(
                label: 'FY',
                subLabel: '2026-27',
                figures: figures,
                isTotal: true,
              ),
            ],
          ),
        );
        expect(_row(table, 'NET PROFIT / (LOSS)').cell(1), '-1500.75');
        expect(_row(table, 'Profit margin (%)').cell(1), isEmpty);
      },
    );
  });

  group('Excel action button', () {
    testWidgets(
      'tap generates current data, saves bytes, and prevents duplicate taps',
      (tester) async {
        final completion = Completer<String?>();
        var calls = 0;
        double currentAmount = 100;
        Uint8List? downloaded;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ReportExcelButton(
                fileName: 'Report.xlsx',
                buildBytes: () => _sample(currentAmount),
                saveFile: (bytes, name) {
                  calls++;
                  downloaded = bytes;
                  expect(name, 'Report.xlsx');
                  return completion.future;
                },
              ),
            ),
          ),
        );
        final style = tester.widget<IconButton>(find.byType(IconButton)).style!;
        expect(style.foregroundColor!.resolve({}), Colors.green);
        expect(
          style.backgroundColor!.resolve({}),
          Colors.green.withValues(alpha: 0.08),
        );
        currentAmount = 250.75;
        await tester.tap(find.byTooltip('Export Excel'));
        await tester.pump();
        await tester.tap(find.byType(IconButton));
        expect(calls, 1);
        expect(_row(decodeXlsx(downloaded!), '000123').cell(2), '250.75');
        completion.complete('web_download');
        await tester.pump();
        expect(
          tester.widget<IconButton>(find.byType(IconButton)).onPressed,
          isNotNull,
        );
      },
    );

    testWidgets('cancel and failure leave the button usable', (tester) async {
      var fail = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReportExcelButton(
              fileName: 'Report.xlsx',
              buildBytes: () => _sample(100),
              saveFile: (bytes, name) async {
                if (fail) throw StateError('Save failed');
                return null;
              },
            ),
          ),
        ),
      );
      await tester.tap(find.byTooltip('Export Excel'));
      await tester.pump();
      expect(
        tester.widget<IconButton>(find.byType(IconButton)).onPressed,
        isNotNull,
      );
      fail = true;
      await tester.tap(find.byTooltip('Export Excel'));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(
        tester.widget<IconButton>(find.byType(IconButton)).onPressed,
        isNotNull,
      );
    });
  });
}
