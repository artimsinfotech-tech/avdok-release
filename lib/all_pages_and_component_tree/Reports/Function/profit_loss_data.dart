import 'package:avdok/Global/functions/financial_year.dart';
import 'dart:convert';

import 'package:intl/intl.dart';

import '../../../../database/database.dart';
import '../../People/Payroll/Common/add_or_edit_pf.dart'
    show kEmployeePfPct, kEmployerEpsPct, kEmployerEpfPct;

// ─────────────────────────────────────────────────────────────────────────────
// Profit & Loss — calculation layer (no UI).
//
// Where the money is read from:
//   • Income ........ invoices        → sale value WITHOUT GST (items[].total)
//   • Expenses ...... expenses        → regular + recurring office expenses
//   • Payroll ....... payslip_list    → salary components, allowances / bonus,
//                                       employer PF share, less the salary that
//                                       was NOT paid (absence, leave, penalty)
//   • Not in profit . GST collected, TDS deducted by clients, staff loans
//                     given and the EMI recovered through payroll.
//
// Everything is bucketed into the 12 months of the organization's financial
// year (FinancialYear.current, e.g. April–March).
// ─────────────────────────────────────────────────────────────────────────────

/// Which column layout the statement uses.
enum PnlView { year, quarter, month }

/// Money figures for one slice of time (a month, a quarter or a full year).
class PnlFigures {
  // Income
  double sales = 0;
  int invoiceCount = 0;

  // Operating expenses
  double regularExpenses = 0;
  double recurringExpenses = 0;
  int expenseCount = 0;

  // Payroll
  double salary = 0;
  double allowances = 0;
  double employerPf = 0;
  double deductionsSaved = 0;
  int payslipCount = 0;

  // Memo — not part of profit
  double gstCollected = 0;
  double tdsDeducted = 0;
  double loansGiven = 0;
  double loanEmiRecovered = 0;

  double get income => sales;
  double get operatingExpenses => regularExpenses + recurringExpenses;
  double get payrollCost => salary + allowances + employerPf - deductionsSaved;
  double get totalExpenses => operatingExpenses + payrollCost;
  double get profit => income - totalExpenses;

  /// Profit as a % of income, or null when there is no income to compare to.
  double? get marginPercent => income > 0 ? profit / income * 100 : null;

  bool get isEmpty =>
      invoiceCount == 0 &&
      expenseCount == 0 &&
      payslipCount == 0 &&
      loansGiven == 0 &&
      loanEmiRecovered == 0;

  PnlFigures plus(PnlFigures o) => PnlFigures()
    ..sales = sales + o.sales
    ..invoiceCount = invoiceCount + o.invoiceCount
    ..regularExpenses = regularExpenses + o.regularExpenses
    ..recurringExpenses = recurringExpenses + o.recurringExpenses
    ..expenseCount = expenseCount + o.expenseCount
    ..salary = salary + o.salary
    ..allowances = allowances + o.allowances
    ..employerPf = employerPf + o.employerPf
    ..deductionsSaved = deductionsSaved + o.deductionsSaved
    ..payslipCount = payslipCount + o.payslipCount
    ..gstCollected = gstCollected + o.gstCollected
    ..tdsDeducted = tdsDeducted + o.tdsDeducted
    ..loansGiven = loansGiven + o.loansGiven
    ..loanEmiRecovered = loanEmiRecovered + o.loanEmiRecovered;
}

/// The 12 months of one financial year plus today's staff-loan exposure.
class PnlResult {
  /// Calendar year in which the FY starts (FY 2025-26 → 2025).
  final int fyStart;

  /// Index 0 = first month of the FY … 11 = last month.
  final List<PnlFigures> months;

  /// Sum of the still-unpaid balance of all approved / active staff loans
  /// as of today (not limited to the financial year).
  final double loanOutstanding;

  PnlResult({
    required this.fyStart,
    required this.months,
    required this.loanOutstanding,
  });

  PnlFigures sum(int from, int to) {
    var acc = PnlFigures();
    for (var i = from; i <= to; i++) {
      acc = acc.plus(months[i]);
    }
    return acc;
  }

  PnlFigures get total => sum(0, 11);
}

/// One column of the statement (a month, a quarter or the whole year).
class PnlColumn {
  final String label;
  final String subLabel;
  final PnlFigures figures;
  final bool isTotal;

  const PnlColumn({
    required this.label,
    required this.subLabel,
    required this.figures,
    this.isTotal = false,
  });
}

// ── Financial-year helpers ──────────────────────────────────────────────────

/// Start year of the organization's financial year containing [d].
int fyStartOf(DateTime d) => FinancialYear.current.startYearOf(d);

/// "2025-26" (or "2025" for a January start).
String fyLabelOf(int fyStart) => FinancialYear.current.label(fyStart);

/// Month index inside the FY (first month = 0 … last = 11), or null when [d]
/// falls outside the financial year starting in [fyStart].
int? fyMonthIndex(DateTime d, int fyStart) {
  final i =
      (d.year - fyStart) * 12 + d.month - FinancialYear.current.startMonth;
  return (i >= 0 && i < 12) ? i : null;
}

/// Month names in the organization's financial-year order.
List<String> get _monthShort => FinancialYear.current.orderedMonthShortNames;

/// Calendar year of FY month index [i].
int _yearOfIndex(int i, int fyStart) =>
    FinancialYear.current.monthStart(fyStart, i).year;

/// Columns for the chosen [view]. For quarterly / monthly views the list ends
/// with a "FY" total column.
List<PnlColumn> buildPnlColumns(PnlResult r, PnlView view) {
  final fy = fyLabelOf(r.fyStart);
  final total = PnlColumn(
    label: view == PnlView.year ? 'FY $fy' : 'FY Total',
    subLabel: FinancialYear.current.rangeLabel(r.fyStart),
    figures: r.total,
    isTotal: true,
  );

  switch (view) {
    case PnlView.year:
      return [total];
    case PnlView.quarter:
      final names = FinancialYear.current.quarters;
      return [
        for (final q in names)
          PnlColumn(
            label: q.$1,
            subLabel: '${q.$2} ${_yearOfIndex(q.$3, r.fyStart)}',
            figures: r.sum(q.$3, q.$4),
          ),
        total,
      ];
    case PnlView.month:
      return [
        for (var i = 0; i < 12; i++)
          PnlColumn(
            label: _monthShort[i],
            subLabel: '${_yearOfIndex(i, r.fyStart)}',
            figures: r.months[i],
          ),
        total,
      ];
  }
}

// ── Statement rows (shared by the screen and the PDF) ───────────────────────

enum PnlRowKind {
  section,
  line,
  deduction,
  subtotal,
  total,
  profit,
  percent,
  memoHeader,
  memo,
}

class PnlRow {
  final String label;
  final PnlRowKind kind;
  final double? Function(PnlFigures)? value;

  const PnlRow(this.label, this.kind, [this.value]);
}

List<PnlRow> pnlStatementRows() => [
  const PnlRow('INCOME', PnlRowKind.section),
  PnlRow('Sales (excluding GST)', PnlRowKind.line, (f) => f.sales),
  PnlRow('Total Income', PnlRowKind.total, (f) => f.income),

  const PnlRow('EXPENSES', PnlRowKind.section),
  PnlRow('Regular expenses', PnlRowKind.line, (f) => f.regularExpenses),
  PnlRow('Recurring expenses', PnlRowKind.line, (f) => f.recurringExpenses),
  PnlRow('Operating expenses', PnlRowKind.subtotal, (f) => f.operatingExpenses),
  PnlRow('Salary (fixed components)', PnlRowKind.line, (f) => f.salary),
  PnlRow(
    'Allowances, bonus & incentives',
    PnlRowKind.line,
    (f) => f.allowances,
  ),
  PnlRow('Employer PF contribution', PnlRowKind.line, (f) => f.employerPf),
  PnlRow(
    'Less: absence, leave & penalty deductions',
    PnlRowKind.deduction,
    (f) => f.deductionsSaved == 0 ? 0 : -f.deductionsSaved,
  ),
  PnlRow('Payroll cost', PnlRowKind.subtotal, (f) => f.payrollCost),
  PnlRow('Total Expenses', PnlRowKind.total, (f) => f.totalExpenses),

  PnlRow('NET PROFIT / (LOSS)', PnlRowKind.profit, (f) => f.profit),
  PnlRow('Profit margin', PnlRowKind.percent, (f) => f.marginPercent),

  const PnlRow(
    'FOR INFORMATION — these do not change your profit',
    PnlRowKind.memoHeader,
  ),
  PnlRow('GST collected on sales', PnlRowKind.memo, (f) => f.gstCollected),
  PnlRow('TDS deducted by clients', PnlRowKind.memo, (f) => f.tdsDeducted),
  PnlRow('Staff loans given', PnlRowKind.memo, (f) => f.loansGiven),
  PnlRow(
    'Loan EMI recovered via payroll',
    PnlRowKind.memo,
    (f) => f.loanEmiRecovered,
  ),
];

// ── Money formatting ────────────────────────────────────────────────────────

final NumberFormat _inr = NumberFormat('#,##,##0');

/// "₹1,23,456" or "−₹1,23,456" — rounded to the nearest rupee.
String formatInr(double v) {
  final r = v.round();
  if (r == 0) return '₹0';
  return '${r < 0 ? '−' : ''}₹${_inr.format(r.abs())}';
}

/// Same without the currency symbol (for table cells).
String formatInrPlain(double v) {
  final r = v.round();
  if (r == 0) return '0';
  return '${r < 0 ? '−' : ''}${_inr.format(r.abs())}';
}

/// "₹4.25 L" / "₹1.20 Cr" for headline numbers.
String formatInrCompact(double v) {
  final a = v.abs();
  final String s;
  if (a >= 1e7) {
    s = '${(a / 1e7).toStringAsFixed(2)} Cr';
  } else if (a >= 1e5) {
    s = '${(a / 1e5).toStringAsFixed(2)} L';
  } else {
    s = _inr.format(a.round());
  }
  final neg = v < 0 && a.round() != 0;
  return '${neg ? '−' : ''}₹$s';
}

// ── Parsing helpers ─────────────────────────────────────────────────────────

double? _num(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString());
}

List<dynamic> _decodeList(String? json) {
  final t = json?.trim();
  if (t == null || t.isEmpty || t == '[]') return const [];
  try {
    var d = jsonDecode(t);
    // Some rows hold a JSON string that itself contains the JSON array.
    if (d is String) d = jsonDecode(d);
    return d is List ? d : const [];
  } catch (_) {
    return const [];
  }
}

/// Sale value (before GST) and GST of one invoice.
///
/// Read from the stored line items (`total` = after discount, before GST;
/// `gst_amount`). `grand_total` can't be used for revenue because it already
/// has GST added and TDS taken off. Invoices without readable line items fall
/// back to the grand total.
({double net, double gst}) invoiceAmountsFrom(
  String? itemsJson,
  double? grandTotal,
) {
  double net = 0;
  double gst = 0;
  var any = false;
  for (final item in _decodeList(itemsJson)) {
    if (item is! Map) continue;
    final total = _num(item['total']);
    if (total != null) {
      net += total;
      any = true;
    }
    gst += _num(item['gst_amount']) ?? 0;
  }
  if (!any) return (net: grandTotal ?? 0, gst: 0);
  return (net: net, gst: gst);
}

/// How one payslip splits into P&L buckets.
class PayslipTotals {
  double salary = 0;
  double allowances = 0;
  double pfEmployee = 0;
  double loanEmi = 0;

  /// Absent / paid-leave / not-employed deductions and penalties: salary the
  /// firm did not have to pay.
  double saved = 0;

  /// Insurance, advance & asset recovery etc. — money withheld from the
  /// employee and passed on or recovered, neutral for profit.
  double otherWithheld = 0;

  /// Employer's 8.33% EPS + 3.67% EPF on top of the employee's 12%, derived
  /// from the employee share that was deducted on the payslip.
  double get employerPf =>
      pfEmployee * (kEmployerEpsPct + kEmployerEpfPct) / kEmployeePfPct;
}

PayslipTotals classifyPayslip(String? additionsJson, String? deductionsJson) {
  final t = PayslipTotals();

  for (final item in _decodeList(additionsJson)) {
    if (item is! Map) continue;
    final amount = _num(item['amount'] ?? item['value'] ?? item['total']) ?? 0;
    if (item['kind'] == 'other_addition') {
      t.allowances += amount;
    } else {
      t.salary += amount;
    }
  }

  for (final item in _decodeList(deductionsJson)) {
    if (item is! Map) continue;
    final amount = _num(item['amount'] ?? item['value'] ?? item['total']) ?? 0;
    final name = (item['name'] ?? item['label'] ?? item['title'] ?? '')
        .toString();
    final category = (item['category'] ?? '').toString();

    if (name == 'Provident Fund (EPF)') {
      t.pfEmployee += amount;
    } else if (name == 'Loan Recovery (EMI)') {
      t.loanEmi += amount;
    } else if (name == 'Absent Deduction' ||
        name == 'Paid Leave' ||
        name.startsWith('Not Employed') ||
        (item['kind'] == 'other_deduction' && category == 'Penalty')) {
      t.saved += amount;
    } else {
      t.otherWithheld += amount;
    }
  }
  return t;
}

/// 'yyyy-MM' → (year, month), or null.
({int year, int month})? _parseMonthKey(String? key) {
  if (key == null) return null;
  final p = key.split('-');
  if (p.length < 2) return null;
  final y = int.tryParse(p[0]);
  final m = int.tryParse(p[1]);
  if (y == null || m == null || m < 1 || m > 12) return null;
  return (year: y, month: m);
}

/// Distinct FY start years that have any activity, plus the current FY.
Set<int> pnlFyStarts({
  required Iterable<Invoice> invoices,
  required Iterable<Expense> expenses,
  required Iterable<PayslipList> payslips,
  required Iterable<Loan> loans,
}) {
  final years = <int>{fyStartOf(DateTime.now())};
  for (final i in invoices) {
    years.add(fyStartOf(i.invoiceDate ?? i.createdAt));
  }
  for (final e in expenses) {
    years.add(fyStartOf(e.date ?? e.createdAt));
  }
  for (final p in payslips) {
    final m = _parseMonthKey(p.monthYear);
    if (m != null) years.add(fyStartOf(DateTime(m.year, m.month)));
  }
  for (final l in loans) {
    years.add(fyStartOf(l.approvedOrDeniedDate ?? l.createdAt));
  }
  return years;
}

/// Builds the month-by-month figures for the FY starting in [fyStart].
PnlResult computePnl({
  required int fyStart,
  required Iterable<Invoice> invoices,
  required Iterable<Expense> expenses,
  required Iterable<PayslipList> payslips,
  required Iterable<Loan> loans,
}) {
  final months = List.generate(12, (_) => PnlFigures());

  // Income — by invoice date.
  for (final inv in invoices) {
    final idx = fyMonthIndex(inv.invoiceDate ?? inv.createdAt, fyStart);
    if (idx == null) continue;
    final a = invoiceAmountsFrom(inv.items, inv.grandTotal);
    final f = months[idx];
    f.sales += a.net;
    f.gstCollected += a.gst;
    f.invoiceCount++;
    final tds = inv.tdsPercentage;
    if (tds != null && tds > 0) {
      f.tdsDeducted += (a.net + a.gst) * tds / 100;
    }
  }

  // Operating expenses — by expense date.
  for (final e in expenses) {
    final idx = fyMonthIndex(e.date ?? e.createdAt, fyStart);
    if (idx == null) continue;
    final f = months[idx];
    final amount = e.expenceAmount ?? 0;
    if (e.recurringExpenseHeaderId != null) {
      f.recurringExpenses += amount;
    } else {
      f.regularExpenses += amount;
    }
    f.expenseCount++;
  }

  // Payroll — by payroll month of each generated payslip.
  for (final p in payslips) {
    final m = _parseMonthKey(p.monthYear);
    if (m == null) continue;
    final idx = fyMonthIndex(DateTime(m.year, m.month), fyStart);
    if (idx == null) continue;
    final t = classifyPayslip(p.salaryAddition, p.salaryDeduction);
    final f = months[idx];
    f.salary += t.salary;
    f.allowances += t.allowances;
    f.employerPf += t.employerPf;
    f.deductionsSaved += t.saved;
    f.loanEmiRecovered += t.loanEmi;
    f.payslipCount++;
  }

  // Staff loans — disbursed on the approval date; outstanding is "today".
  double outstanding = 0;
  for (final l in loans) {
    final status = l.status;
    final sanctioned =
        status == 'Approved' || status == 'Active' || status == 'Settled';
    if (!sanctioned) continue;
    if (status != 'Settled') {
      outstanding += l.balanceAmount ?? l.loanAmount ?? 0;
    }
    final idx = fyMonthIndex(l.approvedOrDeniedDate ?? l.createdAt, fyStart);
    if (idx == null) continue;
    months[idx].loansGiven += l.loanAmount ?? 0;
  }

  return PnlResult(
    fyStart: fyStart,
    months: months,
    loanOutstanding: outstanding,
  );
}
