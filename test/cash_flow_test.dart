import 'dart:convert';

import 'package:avdok/all_pages_and_component_tree/Reports/Common/cash_flow_report.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Function/cash_flow_data.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Function/profit_loss_data.dart';
import 'package:avdok/database/database.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

// FY 2025-26 → April 2025 … March 2026 (month index 0 … 11).
const _fy = 2025;

Invoice _invoice({
  required String id,
  required DateTime date,
  required double total,
  double? received,
  String saleType = 'Credit',
}) => Invoice(
  id: id,
  createdAt: date,
  rowDeleted: false,
  invoiceDate: date,
  grandTotal: total,
  receiptAmount: received,
  saleType: saleType,
  firmId: 'f',
);

ReceiptPaymentData _receipt(String id, DateTime date, double amount) =>
    ReceiptPaymentData(
      id: id,
      createdAt: date,
      rowDeleted: false,
      firmId: 'f',
      paymentDate: date,
      paymentAmount: amount,
    );

Expense _expense({
  required String id,
  required DateTime date,
  required double amount,
  double? paid,
  String purchaseType = 'Cash',
  bool recurring = false,
  String? history,
}) => Expense(
  id: id,
  createdAt: date,
  rowDeleted: false,
  firmId: 'f',
  date: date,
  expenceAmount: amount,
  paymentAmount: paid,
  purchaseType: purchaseType,
  recurringExpenseHeaderId: recurring ? 'h' : null,
  creditPaymentHistory: history,
);

PayslipList _payslip({required DateTime? paidOn, String month = '2025-06'}) =>
    PayslipList(
      id: 'p-$month-${paidOn?.month}',
      createdAt: DateTime(2025, 7, 1),
      rowDeleted: false,
      firmId: 'f',
      employeeId: 'e',
      monthYear: month,
      salaryPaidDate: paidOn,
      salaryAddition: jsonEncode([
        {'name': 'Basic', 'amount': 30000},
        {'name': 'Bonus', 'amount': 2000, 'kind': 'other_addition'},
      ]),
      salaryDeduction: jsonEncode([
        {'name': 'Provident Fund (EPF)', 'amount': 3600},
        {'name': 'Loan Recovery (EMI)', 'amount': 1000},
        {'name': 'Absent Deduction', 'amount': 1000},
        {
          'name': 'Insurance',
          'amount': 500,
          'kind': 'other_deduction',
          'category': 'Insurance Premium',
        },
      ]),
    );

Loan _loan(DateTime approved, double amount, double balance, String status) =>
    Loan(
      id: 'l',
      createdAt: approved,
      rowDeleted: false,
      firmId: 'f',
      loanAmount: amount,
      balanceAmount: balance,
      status: status,
      approvedOrDeniedDate: approved,
    );

CashResult _compute({
  List<Invoice> invoices = const [],
  List<ReceiptPaymentData> receipts = const [],
  List<Expense> expenses = const [],
  List<PayslipList> payslips = const [],
  List<Loan> loans = const [],
}) => computeCashFlow(
  fyStart: _fy,
  invoices: invoices,
  receipts: receipts,
  expenses: expenses,
  payslips: payslips,
  loans: loans,
);

void main() {
  group('cash inflows', () {
    test('cash sales count on the invoice date; credit invoices do not', () {
      final r = _compute(
        invoices: [
          _invoice(
            id: '1',
            date: DateTime(2025, 7, 10),
            total: 5000,
            received: 5000,
            saleType: 'Cash',
          ),
          _invoice(
            id: '2',
            date: DateTime(2025, 7, 12),
            total: 8000,
            received: 3000,
          ),
        ],
      );
      expect(r.months[3].cashSales, 5000); // July
      expect(r.total.cashSales, 5000);
      expect(r.total.clientReceipts, 0);
      expect(r.receivable, 5000); // 8000 − 3000 still to collect
    });

    test('client receipts count on the receipt date', () {
      final r = _compute(receipts: [_receipt('1', DateTime(2025, 6, 3), 3000)]);
      expect(r.months[2].clientReceipts, 3000); // June
      expect(r.total.cashReceived, 3000);
    });
  });

  group('cash outflows', () {
    test('cash and recurring expenses are paid on the expense date', () {
      final r = _compute(
        expenses: [
          _expense(
            id: '1',
            date: DateTime(2025, 5, 31),
            amount: 50000,
            paid: 50000,
          ),
          _expense(
            id: '2',
            date: DateTime(2025, 6, 8),
            amount: 400,
            paid: 400,
            recurring: true,
          ),
        ],
      );
      expect(r.months[1].regularExpensesPaid, 50000);
      expect(r.months[2].recurringExpensesPaid, 400);
    });

    test(
      'credit expenses leave cash on each payment date, not the bill date',
      () {
        final history = jsonEncode([
          {'date': '2025-06-01T19:54:19.165372', 'amount': 300, 'mode': 'UPI'},
        ]);
        final r = _compute(
          expenses: [
            _expense(
              id: '1',
              date: DateTime(2025, 5, 31),
              amount: 3000,
              paid: 300,
              purchaseType: 'Credit',
              history: history,
            ),
          ],
        );
        expect(r.months[1].regularExpensesPaid, 0); // May: billed, not paid
        expect(r.months[2].regularExpensesPaid, 300); // June: first instalment
        expect(r.payable, 2700);
      },
    );

    test('credit expense without history falls back to its paid total', () {
      final r = _compute(
        expenses: [
          _expense(
            id: '1',
            date: DateTime(2025, 5, 31),
            amount: 3000,
            paid: 1000,
            purchaseType: 'Credit',
            history: '[]',
          ),
        ],
      );
      expect(r.months[1].regularExpensesPaid, 1000);
    });

    test(
      'payslip: net pay + PF on the paid date, EMI recovered, unpaid skipped',
      () {
        final r = _compute(
          payslips: [
            _payslip(paidOn: DateTime(2025, 7, 5)),
            _payslip(paidOn: null, month: '2025-07'),
          ],
        );
        final jul = r.months[3];
        // earned 32,000 − absence 1,000 = 31,000; minus PF 3,600 and the
        // 500 insurance recovery that is not shown as cash out.
        expect(jul.salariesPaid, 31000 - 3600 - 500);
        // employee 3,600 + employer 3,600
        expect(jul.pfDeposited, closeTo(7200, 0.01));
        expect(jul.loanEmiRecovered, 1000);
        expect(r.unpaidPayslips, 1);
      },
    );

    test(
      'staff loans leave cash on the approval date; rejected ones never',
      () {
        final r = _compute(
          loans: [
            _loan(DateTime(2025, 8, 2), 20000, 15000, 'Active'),
            _loan(DateTime(2025, 8, 3), 99999, 99999, 'Rejected'),
          ],
        );
        expect(r.months[4].loansGiven, 20000); // August
        expect(r.loanOutstanding, 15000);
      },
    );
  });

  group('balances and columns', () {
    test('everything before the FY becomes the opening cash', () {
      final r = _compute(
        receipts: [
          _receipt('old', DateTime(2025, 3, 20), 10000), // previous FY
          _receipt('new', DateTime(2025, 4, 2), 500),
        ],
        expenses: [
          _expense(
            id: 'e',
            date: DateTime(2025, 2, 1),
            amount: 4000,
            paid: 4000,
          ),
        ],
      );
      expect(r.opening, 6000); // 10,000 in − 4,000 out
      expect(r.total.netChange, 500);
    });

    test('opening chains through quarters and closing = opening + net', () {
      final r = _compute(
        receipts: [
          _receipt('1', DateTime(2025, 5, 1), 1000), // Q1
          _receipt('2', DateTime(2025, 8, 1), 2000), // Q2
        ],
      );
      final cols = buildCashColumns(r, PnlView.quarter);
      expect(cols.map((c) => c.label), ['Q1', 'Q2', 'Q3', 'Q4', 'FY Total']);
      expect(cols[0].opening, 0);
      expect(cols[0].closing, 1000);
      expect(cols[1].opening, 1000);
      expect(cols[1].closing, 3000);
      expect(cols[3].closing, 3000);
      expect(cols.last.closing, 3000);
    });

    test('monthly view has 12 months plus a total', () {
      final cols = buildCashColumns(_compute(), PnlView.month);
      expect(cols, hasLength(13));
      expect(cols.first.label, 'Apr');
      expect(cols.last.isTotal, isTrue);
    });

    test('loans shown as separate lines keep the totals consistent', () {
      final f = CashFigures()
        ..clientReceipts = 1000
        ..regularExpensesPaid = 300
        ..loansGiven = 200
        ..loanEmiRecovered = 50;
      expect(f.netOperating, 700);
      expect(f.netLoans, -150);
      expect(f.netChange, 550);
      expect(f.totalIn - f.totalOut, f.netChange);
    });
  });

  group('screen', () {
    final fy = fyStartOf(DateTime.now());
    DateTime d(int month, int day) =>
        DateTime(month >= 4 ? fy : fy + 1, month, day);

    Widget host(CashFlowReport w) => MaterialApp(
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: const TextScaler.linear(0.6)),
        child: child!,
      ),
      home: Scaffold(body: w),
    );

    Future<void> size(WidgetTester t, double w) async {
      t.view.physicalSize = Size(w, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
    }

    CashFlowReport sample() => CashFlowReport(
      testData: (
        invoices: [
          _invoice(
            id: '1',
            date: d(7, 10),
            total: 5000,
            received: 5000,
            saleType: 'Cash',
          ),
          _invoice(id: '2', date: d(7, 12), total: 80000, received: 30000),
        ],
        receipts: [_receipt('1', d(6, 3), 3000000)],
        expenses: [
          _expense(id: '1', date: d(5, 31), amount: 50000, paid: 50000),
          _expense(
            id: '2',
            date: d(6, 8),
            amount: 400,
            paid: 400,
            recurring: true,
          ),
        ],
        payslips: [_payslip(paidOn: d(7, 5))],
        loans: [_loan(d(8, 2), 20000, 15000, 'Active')],
      ),
    );

    testWidgets('renders every view at wide and narrow widths', (tester) async {
      await size(tester, 1000);
      await tester.pumpWidget(host(sample()));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(find.text('Net Cash Inflow'), findsOneWidget);
      expect(find.text('Where the cash came from'), findsOneWidget);
      expect(find.text('Where the cash went'), findsOneWidget);

      await tester.tap(find.text('Quarterly'));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Q1').first);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Monthly'));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Whole year').first);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);

      await size(tester, 620);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('outflow-only year shows Net Cash Outflow', (tester) async {
      await size(tester, 1000);
      await tester.pumpWidget(
        host(
          CashFlowReport(
            testData: (
              invoices: const [],
              receipts: const [],
              expenses: [
                _expense(id: '1', date: d(5, 31), amount: 20000, paid: 20000),
              ],
              payslips: const [],
              loans: const [],
            ),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(find.text('Net Cash Outflow'), findsOneWidget);
      expect(find.text('₹20,000'), findsWidgets);
    });

    testWidgets('empty year shows the empty state', (tester) async {
      await size(tester, 1000);
      await tester.pumpWidget(
        host(
          const CashFlowReport(
            testData: (
              invoices: [],
              receipts: [],
              expenses: [],
              payslips: [],
              loans: [],
            ),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(find.textContaining('No cash movements recorded'), findsOneWidget);
    });
  });
}
