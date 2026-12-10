import 'dart:typed_data';

import '../Common/report_extra_columns_dialog.dart';
import 'generate_ledger_pdf.dart';
import 'generate_sale_analysis_pdf.dart';
import 'report_excel.dart';

Uint8List buildGeneralLedgerXlsx({
  required List<LedgerEntry> entries,
  required String clientName,
  required String financialYear,
  String firmName = '',
  List<ReportExtraColumn> extraColumns = const [],
}) {
  var openingBalance = 0.0;
  var periodBilled = 0.0;
  var totalReceived = 0.0;
  var closingBalance = 0.0;
  final emphasizedRows = <int>{};
  final rows = <List<Object?>>[];

  for (var i = 0; i < entries.length; i++) {
    final entry = entries[i];
    final isOpening = entry.type == 'Opening';
    if (isOpening) {
      openingBalance += entry.balance - closingBalance;
      emphasizedRows.add(i);
    } else {
      periodBilled += entry.invoiceAmount;
      totalReceived += entry.paymentAmount;
    }
    closingBalance = entry.balance;
    rows.add([
      entry.date,
      isOpening ? 'Opening Balance' : entry.type,
      entry.number,
      entry.paymentMode,
      isOpening ? null : entry.invoiceAmount,
      isOpening ? null : entry.paymentAmount,
      entry.balance,
      entry.adjustedInvoice,
      for (final f in extraColumns) entry.references[f] ?? '',
    ]);
  }

  return buildReportXlsx(
    title: 'General Ledger',
    firmName: firmName,
    metadata: {'Client': clientName, 'Financial Year': financialYear},
    summary: {
      'Opening Balance': openingBalance,
      'Period Billed': periodBilled,
      'Total Billed': openingBalance + periodBilled,
      'Total Received': totalReceived,
      'Balance': closingBalance,
    },
    tables: [
      ReportExcelTable(
        name: 'General Ledger',
        headers: [
          'Date',
          'Type',
          'Number',
          'Payment Mode',
          'Invoice Amount',
          'Payment Amount',
          'Running Balance',
          'Adjusted Invoice',
          for (final f in extraColumns) f.label,
        ],
        rows: rows,
        totals: [
          'Period Totals / Closing Balance',
          null,
          null,
          null,
          periodBilled,
          totalReceived,
          closingBalance,
          null,
          for (final _ in extraColumns) null,
        ],
        columnWidths: [
          18, 22, 26, 22, 22, 22, 22, 40,
          for (final f in extraColumns) f.isLongText ? 48 : 26,
        ],
        emphasizedRows: emphasizedRows,
        notes: const [
          'Opening balance is carried forward separately and is not a period invoice or payment.',
          'Total Billed includes the opening balance, matching the report summary.',
        ],
      ),
    ],
  );
}

Uint8List buildSaleAnalysisXlsx({
  required List<SaleAnalysisEntry> entries,
  required List<String> clientNames,
  required String period,
  DateTime? fromDate,
  DateTime? toDate,
  String firmName = '',
  List<ReportExtraColumn> extraColumns = const [],
}) {
  var totalAmount = 0.0;
  var paidCount = 0;
  var partialCount = 0;
  var unpaidCount = 0;
  final rows = <List<Object?>>[];

  for (final entry in entries) {
    totalAmount += entry.amount;
    if (entry.paymentStatus == 'Paid') {
      paidCount++;
    } else if (entry.paymentStatus == 'Partial') {
      partialCount++;
    } else {
      unpaidCount++;
    }
    rows.add([
      entry.date,
      entry.invoiceNumber,
      entry.clientName,
      entry.amount,
      entry.paymentStatus,
      for (final f in extraColumns) entry.references[f] ?? '',
    ]);
  }

  return buildReportXlsx(
    title: 'Sale Analysis',
    firmName: firmName,
    metadata: {
      'Selected Clients': clientNames.join(', '),
      'Period': period,
      'From Date': ?fromDate,
      'To Date': ?toDate,
    },
    summary: {
      'Total Invoices': entries.length,
      'Total Amount': totalAmount,
      'Paid': paidCount,
      'Partial': partialCount,
      'Unpaid': unpaidCount,
    },
    tables: [
      ReportExcelTable(
        name: 'Sale Analysis',
        headers: [
          'Invoice Date',
          'Invoice Number',
          'Client',
          'Amount',
          'Payment Status',
          for (final f in extraColumns) f.label,
        ],
        rows: rows,
        totals: [
          'Total',
          null,
          null,
          totalAmount,
          null,
          for (final _ in extraColumns) null,
        ],
        columnWidths: [
          18, 28, 48, 24, 22,
          for (final f in extraColumns) f.isLongText ? 48 : 26,
        ],
      ),
    ],
  );
}
