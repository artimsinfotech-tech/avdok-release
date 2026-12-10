import 'package:avdok/Global/functions/financial_year.dart';
import 'dart:convert';

import '../../../../database/database.dart';
import 'profit_loss_data.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Cash Flow Statement — calculation layer (no UI).
//
// Unlike the Profit & Loss (which follows invoice / expense / payroll months),
// this is CASH-BASIS: every amount lands on the day the money really moved.
//
//   Cash in   • receipt_payment ...... payments received from clients
//             • cash-sale invoices ... paid in full on the invoice date
//             • loan EMI ............. recovered from salary
//   Cash out  • expenses ............. cash / recurring purchases on their
//                                      date; credit purchases on each dated
//                                      payment in their payment history
//             • salaries ............. net pay on the payslip's paid date
//             • PF ................... employee + employer share, same day
//             • staff loans .......... on the approval date
//
// The FY / quarter / month helpers and money formatting are shared with the
// Profit & Loss ([profit_loss_data.dart]).
// ─────────────────────────────────────────────────────────────────────────────

/// Cash figures for one slice of time. Outflows are stored as positive
/// numbers; the statement rows negate them for display.
class CashFigures {
  // Operating — in
  double clientReceipts = 0;
  double cashSales = 0;

  // Operating — out
  double regularExpensesPaid = 0;
  double recurringExpensesPaid = 0;
  double salariesPaid = 0;
  double pfDeposited = 0;

  // Staff loans
  double loansGiven = 0;
  double loanEmiRecovered = 0;

  /// Number of cash movements recorded (used to detect an empty period).
  int entries = 0;

  double get cashReceived => clientReceipts + cashSales;
  double get cashPaid =>
      regularExpensesPaid + recurringExpensesPaid + salariesPaid + pfDeposited;
  double get netOperating => cashReceived - cashPaid;
  double get netLoans => loanEmiRecovered - loansGiven;
  double get netChange => netOperating + netLoans;

  double get totalIn => cashReceived + loanEmiRecovered;
  double get totalOut => cashPaid + loansGiven;

  bool get isEmpty => entries == 0;

  CashFigures plus(CashFigures o) => CashFigures()
    ..clientReceipts = clientReceipts + o.clientReceipts
    ..cashSales = cashSales + o.cashSales
    ..regularExpensesPaid = regularExpensesPaid + o.regularExpensesPaid
    ..recurringExpensesPaid = recurringExpensesPaid + o.recurringExpensesPaid
    ..salariesPaid = salariesPaid + o.salariesPaid
    ..pfDeposited = pfDeposited + o.pfDeposited
    ..loansGiven = loansGiven + o.loansGiven
    ..loanEmiRecovered = loanEmiRecovered + o.loanEmiRecovered
    ..entries = entries + o.entries;
}

/// The 12 months of a financial year plus the money still to move.
class CashResult {
  final int fyStart;

  /// Index 0 = first month of the FY … 11 = last month.
  final List<CashFigures> months;

  /// Net cash movement of everything recorded BEFORE this financial year.
  /// The app doesn't track a bank opening balance, so this is an estimate
  /// built from the recorded flows only.
  final double opening;

  /// Invoices (credit sales) not yet collected, as of today.
  final double receivable;

  /// Credit purchases not yet paid, as of today.
  final double payable;

  /// Staff loan balance still to be repaid, as of today.
  final double loanOutstanding;

  /// Payslips generated without a paid date (no cash has moved yet).
  final int unpaidPayslips;

  CashResult({
    required this.fyStart,
    required this.months,
    required this.opening,
    required this.receivable,
    required this.payable,
    required this.loanOutstanding,
    required this.unpaidPayslips,
  });

  CashFigures sum(int from, int to) {
    var acc = CashFigures();
    for (var i = from; i <= to; i++) {
      acc = acc.plus(months[i]);
    }
    return acc;
  }

  CashFigures get total => sum(0, 11);

  /// Estimated cash at the start of month index [i] (0 = first month of the FY).
  double openingAt(int i) {
    var v = opening;
    for (var k = 0; k < i; k++) {
      v += months[k].netChange;
    }
    return v;
  }
}

/// One column of the statement, with its opening and closing cash.
class CashColumn {
  final String label;
  final String subLabel;
  final CashFigures figures;
  final double opening;
  final bool isTotal;

  const CashColumn({
    required this.label,
    required this.subLabel,
    required this.figures,
    required this.opening,
    this.isTotal = false,
  });

  double get closing => opening + figures.netChange;
}

/// Month names in the organization's financial-year order.
List<String> get _monthShort => FinancialYear.current.orderedMonthShortNames;

int _yearOfIndex(int i, int fyStart) =>
    FinancialYear.current.monthStart(fyStart, i).year;

/// Columns for [view]; quarterly / monthly end with a "FY Total" column.
List<CashColumn> buildCashColumns(CashResult r, PnlView view) {
  CashColumn period(String label, String sub, int from, int to) => CashColumn(
    label: label,
    subLabel: sub,
    figures: r.sum(from, to),
    opening: r.openingAt(from),
  );

  final fy = fyLabelOf(r.fyStart);
  final total = CashColumn(
    label: view == PnlView.year ? 'FY $fy' : 'FY Total',
    subLabel: FinancialYear.current.rangeLabel(r.fyStart),
    figures: r.total,
    opening: r.opening,
    isTotal: true,
  );

  switch (view) {
    case PnlView.year:
      return [total];
    case PnlView.quarter:
      final q = FinancialYear.current.quarters;
      return [
        for (final x in q)
          period(x.$1, '${x.$2} ${_yearOfIndex(x.$3, r.fyStart)}', x.$3, x.$4),
        total,
      ];
    case PnlView.month:
      return [
        for (var i = 0; i < 12; i++)
          period(_monthShort[i], '${_yearOfIndex(i, r.fyStart)}', i, i),
        total,
      ];
  }
}

// ── Statement rows (shared by the screen and the PDF) ───────────────────────

enum CashRowKind { section, line, subtotal, total, net, balance }

class CashRow {
  final String label;
  final CashRowKind kind;
  final double? Function(CashColumn)? value;

  const CashRow(this.label, this.kind, [this.value]);
}

List<CashRow> cashStatementRows() => [
  const CashRow('OPERATING — DAY-TO-DAY BUSINESS', CashRowKind.section),
  CashRow(
    'Received from clients',
    CashRowKind.line,
    (c) => c.figures.clientReceipts,
  ),
  CashRow('Cash sales received', CashRowKind.line, (c) => c.figures.cashSales),
  CashRow(
    'Total cash received',
    CashRowKind.subtotal,
    (c) => c.figures.cashReceived,
  ),
  CashRow(
    'Regular expenses paid',
    CashRowKind.line,
    (c) => _neg(c.figures.regularExpensesPaid),
  ),
  CashRow(
    'Recurring expenses paid',
    CashRowKind.line,
    (c) => _neg(c.figures.recurringExpensesPaid),
  ),
  CashRow(
    'Salaries & allowances paid (net)',
    CashRowKind.line,
    (c) => _neg(c.figures.salariesPaid),
  ),
  CashRow(
    'PF deposited (employee + employer share)',
    CashRowKind.line,
    (c) => _neg(c.figures.pfDeposited),
  ),
  CashRow(
    'Total cash paid',
    CashRowKind.subtotal,
    (c) => _neg(c.figures.cashPaid),
  ),
  CashRow(
    'Net cash from operations',
    CashRowKind.total,
    (c) => c.figures.netOperating,
  ),

  const CashRow('STAFF LOANS', CashRowKind.section),
  CashRow(
    'Loans given to staff',
    CashRowKind.line,
    (c) => _neg(c.figures.loansGiven),
  ),
  CashRow(
    'EMI recovered from salaries',
    CashRowKind.line,
    (c) => c.figures.loanEmiRecovered,
  ),
  CashRow(
    'Net cash from staff loans',
    CashRowKind.total,
    (c) => c.figures.netLoans,
  ),

  CashRow('NET CHANGE IN CASH', CashRowKind.net, (c) => c.figures.netChange),
  CashRow('Opening cash (estimated)', CashRowKind.balance, (c) => c.opening),
  CashRow('Closing cash (estimated)', CashRowKind.balance, (c) => c.closing),
];

/// -0.0 would print as "−0"; keep zeros positive.
double _neg(double v) => v == 0 ? 0 : -v;

// ── Parsing ─────────────────────────────────────────────────────────────────

/// One dated payment of a credit expense (creditPaymentHistory entry).
({DateTime date, double amount})? _historyPayment(
  dynamic entry,
  DateTime fallback,
) {
  if (entry is! Map) return null;
  final raw = entry['amount'];
  final amount = raw is num ? raw.toDouble() : double.tryParse('$raw');
  if (amount == null || amount == 0) return null;

  final text = entry['date']?.toString();
  DateTime? date = text == null ? null : DateTime.tryParse(text);
  if (date == null && text != null) {
    // Legacy rows hold dd/MM/yyyy.
    final m = RegExp(r'^(\d{1,2})/(\d{1,2})/(\d{4})').firstMatch(text);
    if (m != null) {
      date = DateTime(
        int.parse(m.group(3)!),
        int.parse(m.group(2)!),
        int.parse(m.group(1)!),
      );
    }
  }
  return (date: date ?? fallback, amount: amount);
}

List<dynamic> _decodeList(String? json) {
  final t = json?.trim();
  if (t == null || t.isEmpty || t == '[]') return const [];
  try {
    var d = jsonDecode(t);
    if (d is String) d = jsonDecode(d);
    return d is List ? d : const [];
  } catch (_) {
    return const [];
  }
}

/// All cash payments of one expense as (date, amount) pairs.
///
/// Cash and recurring purchases are paid on the expense date. Credit
/// purchases are paid in instalments, each on its own date; legacy credit
/// rows without a history fall back to their paid total on the expense date.
List<({DateTime date, double amount})> expensePayments(Expense e) {
  final date = e.date ?? e.createdAt;
  final isRecurring = e.recurringExpenseHeaderId != null;

  if (!isRecurring && e.purchaseType == 'Credit') {
    final history = _decodeList(e.creditPaymentHistory);
    final out = <({DateTime date, double amount})>[];
    for (final h in history) {
      final p = _historyPayment(h, date);
      if (p != null) out.add(p);
    }
    if (out.isNotEmpty) return out;
  }
  final paid = e.paymentAmount ?? 0;
  return paid > 0 ? [(date: date, amount: paid)] : const [];
}

int _monthKey(DateTime d) => d.year * 12 + d.month - 1;

/// Distinct FY starts with any cash activity, plus the current FY.
Set<int> cashFyStarts({
  required Iterable<Invoice> invoices,
  required Iterable<ReceiptPaymentData> receipts,
  required Iterable<Expense> expenses,
  required Iterable<PayslipList> payslips,
  required Iterable<Loan> loans,
}) {
  final years = <int>{fyStartOf(DateTime.now())};
  for (final i in invoices) {
    if (i.saleType == 'Cash') {
      years.add(fyStartOf(i.invoiceDate ?? i.createdAt));
    }
  }
  for (final r in receipts) {
    years.add(fyStartOf(r.paymentDate ?? r.createdAt));
  }
  for (final e in expenses) {
    for (final p in expensePayments(e)) {
      years.add(fyStartOf(p.date));
    }
  }
  for (final p in payslips) {
    final d = p.salaryPaidDate;
    if (d != null) years.add(fyStartOf(d));
  }
  for (final l in loans) {
    years.add(fyStartOf(l.approvedOrDeniedDate ?? l.createdAt));
  }
  return years;
}

/// Builds the cash flow of the FY starting in [fyStart]; everything earlier
/// feeds the estimated opening balance.
CashResult computeCashFlow({
  required int fyStart,
  required Iterable<Invoice> invoices,
  required Iterable<ReceiptPaymentData> receipts,
  required Iterable<Expense> expenses,
  required Iterable<PayslipList> payslips,
  required Iterable<Loan> loans,
}) {
  final byMonth = <int, CashFigures>{};
  CashFigures at(DateTime d) =>
      byMonth.putIfAbsent(_monthKey(d), CashFigures.new);

  double receivable = 0;
  for (final inv in invoices) {
    final total = inv.grandTotal ?? 0;
    final received = inv.receiptAmount ?? 0;
    if (inv.saleType == 'Cash') {
      // Paid in full when the invoice is raised.
      final paid = received > 0 ? received : total;
      if (paid != 0) {
        final f = at(inv.invoiceDate ?? inv.createdAt);
        f.cashSales += paid;
        f.entries++;
      }
    } else if (total > received) {
      receivable += total - received;
    }
  }

  for (final r in receipts) {
    final amount = r.paymentAmount ?? 0;
    if (amount == 0) continue;
    final f = at(r.paymentDate ?? r.createdAt);
    f.clientReceipts += amount;
    f.entries++;
  }

  double payable = 0;
  for (final e in expenses) {
    final isRecurring = e.recurringExpenseHeaderId != null;
    for (final p in expensePayments(e)) {
      final f = at(p.date);
      if (isRecurring) {
        f.recurringExpensesPaid += p.amount;
      } else {
        f.regularExpensesPaid += p.amount;
      }
      f.entries++;
    }
    if (!isRecurring && e.purchaseType == 'Credit') {
      final due = (e.expenceAmount ?? 0) - (e.paymentAmount ?? 0);
      if (due > 0) payable += due;
    }
  }

  int unpaid = 0;
  for (final p in payslips) {
    final paidOn = p.salaryPaidDate;
    if (paidOn == null) {
      unpaid++;
      continue;
    }
    final t = classifyPayslip(p.salaryAddition, p.salaryDeduction);
    final earned = t.salary + t.allowances - t.saved;
    final f = at(paidOn);
    // What the employee takes home, before the loan EMI is taken back
    // (the EMI is shown separately as cash recovered).
    f.salariesPaid += earned - t.pfEmployee - t.otherWithheld;
    f.pfDeposited += t.pfEmployee + t.employerPf;
    f.loanEmiRecovered += t.loanEmi;
    f.entries++;
  }

  double outstanding = 0;
  for (final l in loans) {
    final s = l.status;
    if (s != 'Approved' && s != 'Active' && s != 'Settled') continue;
    if (s != 'Settled') outstanding += l.balanceAmount ?? l.loanAmount ?? 0;
    final amount = l.loanAmount ?? 0;
    if (amount == 0) continue;
    final f = at(l.approvedOrDeniedDate ?? l.createdAt);
    f.loansGiven += amount;
    f.entries++;
  }

  // Everything before the first month of [fyStart] becomes the opening
  // balance.
  final fyFirstKey = fyStart * 12 + FinancialYear.current.startMonth - 1;
  double opening = 0;
  final months = List.generate(12, (_) => CashFigures());
  byMonth.forEach((key, f) {
    if (key < fyFirstKey) {
      opening += f.netChange;
    } else if (key < fyFirstKey + 12) {
      months[key - fyFirstKey] = f;
    }
  });

  return CashResult(
    fyStart: fyStart,
    months: months,
    opening: opening,
    receivable: receivable,
    payable: payable,
    loanOutstanding: outstanding,
    unpaidPayslips: unpaid,
  );
}
