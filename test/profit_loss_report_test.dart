import 'dart:convert';

import 'package:avdok/all_pages_and_component_tree/Reports/Common/profit_loss_report.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Function/profit_loss_data.dart';
import 'package:avdok/database/database.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

// All data is placed inside the *current* financial year so the report's
// default selection shows it, whenever the test runs.
final int _fy = fyStartOf(DateTime.now());
String _monthKey(int month) =>
    '${month >= 4 ? _fy : _fy + 1}-${month.toString().padLeft(2, '0')}';
DateTime _date(int month, int day) =>
    DateTime(month >= 4 ? _fy : _fy + 1, month, day);

Invoice _invoice(String id, int month, double net, {double gst = 0, int? tds}) {
  final d = _date(month, 10);
  return Invoice(
    id: id,
    createdAt: d,
    rowDeleted: false,
    invoiceNumber: 'INV-$id',
    invoiceDate: d,
    items: jsonEncode([
      {'total': net, 'gst_amount': gst},
    ]),
    grandTotal: net + gst,
    tdsPercentage: tds,
    firmId: 'f',
    saleType: 'Credit',
  );
}

Expense _expense(
  String id,
  int month,
  double amount, {
  bool recurring = false,
}) {
  final d = _date(month, 12);
  return Expense(
    id: id,
    createdAt: d,
    rowDeleted: false,
    firmId: 'f',
    expenceAmount: amount,
    date: d,
    recurringExpenseHeaderId: recurring ? 'h' : null,
  );
}

PayslipList _payslip(String id, int month) => PayslipList(
  id: id,
  createdAt: _date(month, 28),
  rowDeleted: false,
  firmId: 'f',
  employeeId: 'e',
  monthYear: _monthKey(month),
  salaryAddition: jsonEncode([
    {'name': 'Basic Salary', 'amount': 30000},
    {'name': 'Internet', 'amount': 2000, 'kind': 'other_addition'},
  ]),
  salaryDeduction: jsonEncode([
    {'name': 'Provident Fund (EPF)', 'amount': 3600},
    {'name': 'Loan Recovery (EMI)', 'amount': 1000},
    {'name': 'Absent Deduction', 'amount': 1000},
  ]),
);

Loan _loan(String id, double amount, double balance) => Loan(
  id: id,
  createdAt: _date(6, 1),
  rowDeleted: false,
  firmId: 'f',
  employeeId: 'e',
  loanAmount: amount,
  balanceAmount: balance,
  status: 'Active',
  approvedOrDeniedDate: _date(6, 2),
);

Widget _host(ProfitLossReport report) {
  return MaterialApp(
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
    ),
    // The test font (Ahem) is far wider than the app's real font; scale text
    // down so only genuine layout problems are reported.
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: const TextScaler.linear(0.6)),
      child: child!,
    ),
    home: Scaffold(body: report),
  );
}

void main() {
  Future<void> setSize(WidgetTester tester, double w, double h) async {
    tester.view.physicalSize = Size(w, h);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  testWidgets('profit scenario renders in every view without overflow', (
    tester,
  ) async {
    await setSize(tester, 1000, 900);
    await tester.pumpWidget(
      _host(
        ProfitLossReport(
          testData: (
            invoices: [
              _invoice('1', 5, 100000, gst: 18000, tds: 10),
              _invoice('2', 6, 50000),
            ],
            expenses: [
              _expense('1', 5, 20000),
              _expense('2', 6, 5000, recurring: true),
            ],
            payslips: [_payslip('1', 5)],
            loans: [_loan('1', 20000, 15000)],
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);

    // income 150,000 − (25,000 operating + 34,600 payroll) = 90,400
    expect(find.text('Net Profit'), findsOneWidget);
    expect(find.text('₹90,400'), findsWidgets);
    expect(find.text('Where the money went'), findsOneWidget);

    await tester.tap(find.text('Quarterly'));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    expect(find.text('Q1'), findsWidgets);

    // Focus the first quarter via its chip.
    await tester.tap(find.text('Q1').first);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Monthly'));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Whole year').first);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Full Year'));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow panel still lays out', (tester) async {
    await setSize(tester, 620, 900);
    await tester.pumpWidget(
      _host(
        ProfitLossReport(
          testData: (
            invoices: [_invoice('1', 5, 1234567.89, gst: 222222)],
            expenses: [_expense('1', 5, 20000)],
            payslips: [_payslip('1', 5)],
            loans: [_loan('1', 20000, 15000)],
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Monthly'));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('loss scenario shows Net Loss', (tester) async {
    await setSize(tester, 1000, 900);
    await tester.pumpWidget(
      _host(
        ProfitLossReport(
          testData: (
            invoices: const [],
            expenses: [_expense('1', 5, 20000)],
            payslips: const [],
            loans: const [],
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    expect(find.text('Net Loss'), findsOneWidget);
    expect(find.text('₹20,000'), findsWidgets);
  });

  testWidgets('empty year shows the empty state', (tester) async {
    await setSize(tester, 1000, 900);
    await tester.pumpWidget(
      _host(
        const ProfitLossReport(
          testData: (invoices: [], expenses: [], payslips: [], loans: []),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    expect(
      find.textContaining('No sales, expenses or payroll'),
      findsOneWidget,
    );
  });
}
