import 'dart:typed_data';

import 'cash_flow_data.dart';
import 'generate_expense_report_pdf.dart';
import 'profit_loss_data.dart';
import 'report_excel.dart';

Uint8List buildExpenseReportXlsx({
  required List<ExpenseReportEntry> entries,
  required String financialYear,
  required String monthLabel,
  required String typeLabel,
  String firmName = '',
}) {
  final amount = entries.fold(0.0, (sum, e) => sum + e.amount);
  final paid = entries.fold(0.0, (sum, e) => sum + e.paid);
  final balance = (amount - paid).clamp(0.0, double.infinity);
  return buildReportXlsx(
    title: 'Expense Report',
    firmName: firmName,
    metadata: {
      'Financial Year': financialYear,
      'Month': monthLabel,
      'Type': typeLabel,
      'Currency': 'INR (₹)',
    },
    summary: {
      'Total Entries': entries.length,
      'Total Expenses': amount,
      'Paid': paid,
      'Balance': balance,
    },
    tables: [
      ReportExcelTable(
        name: 'Expenses',
        headers: const [
          'Date',
          'Expense Number',
          'Details',
          'Type',
          'Payment Mode',
          'Amount',
          'Paid',
          'Balance',
        ],
        rows: [
          for (final e in entries)
            [
              e.date,
              e.number,
              e.details,
              e.type,
              e.mode,
              e.amount,
              e.paid,
              e.balance,
            ],
        ],
        totals: ['Total', null, null, null, null, amount, paid, balance],
        columnWidths: const [18, 24, 54, 18, 20, 22, 22, 22],
      ),
    ],
  );
}

Uint8List buildProfitLossXlsx({
  required String financialYear,
  required String viewLabel,
  required List<PnlColumn> columns,
  required PnlFigures total,
  String firmName = '',
}) {
  final statement = pnlStatementRows();
  final showShare = columns.length == 1;
  return buildReportXlsx(
    title: 'Profit & Loss Statement',
    firmName: firmName,
    metadata: {
      'Financial Year': financialYear,
      'View': viewLabel,
      'Currency': 'INR (₹)',
    },
    summary: {
      'Total Income': total.income,
      'Total Expenses': total.totalExpenses,
      'Net Profit / (Loss)': total.profit,
      'Profit Margin (%)': total.marginPercent,
    },
    tables: [
      ReportExcelTable(
        name: 'Profit and Loss',
        headers: [
          'Particulars',
          for (final c in columns) '${c.label}\n${c.subLabel}',
          if (showShare) '% of Income',
        ],
        rows: [
          for (final row in statement)
            [
              row.kind == PnlRowKind.percent ? '${row.label} (%)' : row.label,
              for (final c in columns) row.value?.call(c.figures),
              if (showShare)
                row.value != null &&
                        row.kind != PnlRowKind.memo &&
                        row.kind != PnlRowKind.percent &&
                        total.income > 0
                    ? (row.value!(columns.single.figures) ?? 0) /
                          total.income *
                          100
                    : null,
            ],
        ],
        emphasizedRows: {
          for (var i = 0; i < statement.length; i++)
            if (statement[i].kind == PnlRowKind.section ||
                statement[i].kind == PnlRowKind.memoHeader ||
                statement[i].kind == PnlRowKind.subtotal ||
                statement[i].kind == PnlRowKind.total ||
                statement[i].kind == PnlRowKind.profit)
              i,
        },
        columnWidths: [
          48,
          for (var i = 0; i < columns.length; i++) 24,
          if (showShare) 20,
        ],
        notes: const [
          'Sales exclude GST and are counted by invoice date. Expenses are counted by expense date.',
          'Payroll uses generated payslips, by payroll month; months without a payslip are not included.',
          'Payroll cost includes salary, allowances and employer PF, less absence, leave and penalty deductions.',
          'GST, client TDS and staff loan principal/recovery are information only, not profit.',
        ],
      ),
    ],
  );
}

Uint8List buildCashFlowXlsx({
  required String financialYear,
  required String viewLabel,
  required List<CashColumn> columns,
  required CashColumn fyTotal,
  String firmName = '',
}) {
  final statement = cashStatementRows();
  final f = fyTotal.figures;
  return buildReportXlsx(
    title: 'Cash Flow Statement',
    firmName: firmName,
    metadata: {
      'Financial Year': financialYear,
      'View': viewLabel,
      'Currency': 'INR (₹)',
    },
    summary: {
      'Cash Received': f.totalIn,
      'Cash Paid Out': f.totalOut,
      'Net Change in Cash': f.netChange,
      'Opening Cash (estimated)': fyTotal.opening,
      'Closing Cash (estimated)': fyTotal.closing,
    },
    tables: [
      ReportExcelTable(
        name: 'Cash Flow',
        headers: [
          'Particulars',
          for (final c in columns) '${c.label}\n${c.subLabel}',
        ],
        rows: [
          for (final row in statement)
            [row.label, for (final c in columns) row.value?.call(c)],
        ],
        emphasizedRows: {
          for (var i = 0; i < statement.length; i++)
            if (statement[i].kind != CashRowKind.line) i,
        },
        columnWidths: [48, for (var i = 0; i < columns.length; i++) 24],
        notes: const [
          'Cash basis: receipts use payment dates; credit expenses use dated payments; salaries use salary paid dates.',
          'Opening and closing cash are estimates from recorded movements, not a reconciled bank balance.',
          'PF is assumed deposited on the salary paid date. Staff loans use approval dates.',
          'Negative statement amounts are cash outflows.',
        ],
      ),
    ],
  );
}
