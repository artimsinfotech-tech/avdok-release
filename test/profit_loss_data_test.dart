import 'dart:convert';

import 'package:avdok/all_pages_and_component_tree/Reports/Function/profit_loss_data.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('financial-year helpers', () {
    test('April starts a new FY, March belongs to the previous one', () {
      expect(fyStartOf(DateTime(2026, 3, 31)), 2025);
      expect(fyStartOf(DateTime(2026, 4, 1)), 2026);
      expect(fyLabelOf(2025), '2025-26');
      expect(fyLabelOf(2099), '2099-00');
    });

    test('fyMonthIndex maps April=0 … March=11 and rejects other FYs', () {
      expect(fyMonthIndex(DateTime(2025, 4, 10), 2025), 0);
      expect(fyMonthIndex(DateTime(2025, 12, 31), 2025), 8);
      expect(fyMonthIndex(DateTime(2026, 1, 1), 2025), 9);
      expect(fyMonthIndex(DateTime(2026, 3, 31), 2025), 11);
      expect(fyMonthIndex(DateTime(2025, 3, 31), 2025), isNull);
      expect(fyMonthIndex(DateTime(2026, 4, 1), 2025), isNull);
    });
  });

  group('invoiceAmountsFrom', () {
    test('sums line totals (ex-GST) and GST, ignoring grand total', () {
      final items = jsonEncode([
        {'total': 1000.0, 'gst_amount': 180.0, 'total_with_gst': 1180.0},
        {'total': 500, 'gst_amount': 90},
      ]);
      final a = invoiceAmountsFrom(items, 1500); // grand total is TDS-reduced
      expect(a.net, 1500);
      expect(a.gst, 270);
    });

    test('reads items stored as a JSON string inside a JSON string', () {
      final inner = jsonEncode([
        {'total': 19699.2, 'gst': 0, 'gst_amount': 0.0},
      ]);
      final a = invoiceAmountsFrom(jsonEncode(inner), 17729);
      expect(a.net, closeTo(19699.2, 0.001));
    });

    test('older items without gst fields still give the sale value', () {
      final items = jsonEncode([
        {'rate': 400.0, 'qty': 1.0, 'total': 400.0},
      ]);
      final a = invoiceAmountsFrom(items, 360); // 10% TDS taken off
      expect(a.net, 400);
      expect(a.gst, 0);
    });

    test('falls back to grand total when items are missing or unreadable', () {
      expect(invoiceAmountsFrom(null, 750).net, 750);
      expect(invoiceAmountsFrom('not json', 750).net, 750);
      expect(invoiceAmountsFrom('[]', null).net, 0);
      expect(invoiceAmountsFrom('[]', 750).gst, 0);
    });
  });

  group('classifyPayslip', () {
    test('splits salary, allowances, PF, loan EMI and savings', () {
      final additions = jsonEncode([
        {'name': 'Basic Salary', 'amount': 30000},
        {'name': 'HRA', 'amount': 10000},
        {'name': 'Internet', 'amount': 1000, 'kind': 'other_addition'},
      ]);
      final deductions = jsonEncode([
        {'name': 'Provident Fund (EPF)', 'amount': 3600},
        {'name': 'Loan Recovery (EMI)', 'amount': 2000},
        {'name': 'Absent Deduction', 'amount': 1500},
        {'name': 'Paid Leave', 'amount': 500},
        {'name': 'Not Employed (After Last Working Day)', 'amount': 800},
        {
          'name': 'Late fine',
          'amount': 200,
          'kind': 'other_deduction',
          'category': 'Penalty',
        },
        {
          'name': 'Insurance',
          'amount': 700,
          'kind': 'other_deduction',
          'category': 'Insurance Premium',
        },
      ]);

      final t = classifyPayslip(additions, deductions);

      expect(t.salary, 40000);
      expect(t.allowances, 1000);
      expect(t.pfEmployee, 3600);
      expect(t.loanEmi, 2000);
      expect(t.saved, 1500 + 500 + 800 + 200);
      expect(t.otherWithheld, 700);
      // 8.33% + 3.67% = 12% → equals the employee's 12% share.
      expect(t.employerPf, closeTo(3600, 0.01));
    });

    test('tolerates empty / malformed JSON', () {
      final t = classifyPayslip(null, 'oops');
      expect(t.salary, 0);
      expect(t.saved, 0);
      expect(t.employerPf, 0);
    });
  });

  group('PnlFigures', () {
    PnlFigures sample() => PnlFigures()
      ..sales = 100000
      ..invoiceCount = 4
      ..regularExpenses = 10000
      ..recurringExpenses = 5000
      ..expenseCount = 3
      ..salary = 40000
      ..allowances = 2000
      ..employerPf = 4800
      ..deductionsSaved = 1000
      ..payslipCount = 1;

    test('derives payroll cost, total expenses, profit and margin', () {
      final f = sample();
      expect(f.payrollCost, 40000 + 2000 + 4800 - 1000);
      expect(f.operatingExpenses, 15000);
      expect(f.totalExpenses, 15000 + 45800);
      expect(f.profit, 100000 - 60800);
      expect(f.marginPercent, closeTo(39.2, 0.001));
    });

    test('margin is null with no income, and loans never touch profit', () {
      final f = PnlFigures()
        ..regularExpenses = 500
        ..loansGiven = 100000
        ..loanEmiRecovered = 5000
        ..gstCollected = 999;
      expect(f.marginPercent, isNull);
      expect(f.profit, -500);
    });

    test('plus() adds every field', () {
      final a = sample();
      final b = sample();
      final c = a.plus(b);
      expect(c.sales, 200000);
      expect(c.invoiceCount, 8);
      expect(c.profit, a.profit * 2);
    });
  });

  group('columns', () {
    PnlResult result() {
      final months = List.generate(12, (_) => PnlFigures());
      months[0].sales = 100; // Apr
      months[3].sales = 200; // Jul → Q2
      months[11].sales = 400; // Mar → Q4
      return PnlResult(fyStart: 2025, months: months, loanOutstanding: 0);
    }

    test('year view is a single total column', () {
      final cols = buildPnlColumns(result(), PnlView.year);
      expect(cols, hasLength(1));
      expect(cols.single.figures.sales, 700);
      expect(cols.single.label, 'FY 2025-26');
    });

    test('quarterly view has Q1–Q4 plus a total', () {
      final cols = buildPnlColumns(result(), PnlView.quarter);
      expect(cols.map((c) => c.label), ['Q1', 'Q2', 'Q3', 'Q4', 'FY Total']);
      expect(cols.map((c) => c.figures.sales), [100, 200, 0, 400, 700]);
      expect(cols[3].subLabel, 'Jan–Mar 2026');
    });

    test('monthly view runs April → March plus a total', () {
      final cols = buildPnlColumns(result(), PnlView.month);
      expect(cols, hasLength(13));
      expect(cols.first.label, 'Apr');
      expect(cols[9].subLabel, '2026'); // January
      expect(cols[11].label, 'Mar');
      expect(cols.last.isTotal, isTrue);
    });
  });

  group('formatting', () {
    test('rupee amounts use Indian grouping and never show −₹0', () {
      expect(formatInr(1234567), '₹12,34,567');
      expect(formatInr(-1500), '−₹1,500');
      expect(formatInr(-0.4), '₹0');
      expect(formatInrCompact(425000), '₹4.25 L');
      expect(formatInrCompact(12000000), '₹1.20 Cr');
      expect(formatInrCompact(-8500), '−₹8,500');
    });
  });
}
