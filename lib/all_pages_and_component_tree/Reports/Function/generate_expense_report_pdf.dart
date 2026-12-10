import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../../../Global/widgets/pdf_viewer.dart';
import '../../../../database/database.dart';
import '../../../../services/globals.dart';

/// One expense row in the expense report.
class ExpenseReportEntry {
  final DateTime date;
  final String number;
  final String details;

  /// 'Cash', 'Credit' or 'Recurring'.
  final String type;

  /// Transaction mode (UPI, NEFT, ...). Empty when unknown.
  final String mode;
  final double amount;
  final double paid;

  ExpenseReportEntry({
    required this.date,
    required this.number,
    required this.details,
    required this.type,
    required this.mode,
    required this.amount,
    required this.paid,
  });

  double get balance => (amount - paid) < 0 ? 0 : amount - paid;
}

Future<Uint8List> generateExpenseReportPdf({
  required List<ExpenseReportEntry> entries,
  required String financialYear,
  required String monthLabel,
  required String typeLabel,
  Firm? firmDetails,
}) async {
  final firmDb = firmDetails;
  final firmGlobal = Globals.firmDetails;
  final fontNormal = await PdfGoogleFonts.notoSansRegular();
  final fontBold = await PdfGoogleFonts.notoSansBold();

  final pdf = pw.Document();
  final currency = NumberFormat.currency(locale: 'en_IN', symbol: '₹ ');
  String formatCurrency(double val) => currency.format(val).trim();

  // Firm info — prefer the database record over the global one.
  String firmName = 'Law Firm';
  String firmAddress = '';
  String? gstNumber;

  if (firmDb != null) {
    firmName = firmDb.firmName ?? firmName;
    firmAddress = [
      if (firmDb.landmark?.trim().isNotEmpty == true) firmDb.landmark!.trim(),
      if (firmDb.city?.trim().isNotEmpty == true) firmDb.city!.trim(),
      if (firmDb.state?.trim().isNotEmpty == true) firmDb.state!.trim(),
      if (firmDb.pincode?.trim().isNotEmpty == true) firmDb.pincode!.trim(),
    ].join(', ');
    gstNumber = firmDb.gstNumber;
  } else if (firmGlobal != null) {
    firmName = firmGlobal.firmName;
    firmAddress = [
      if (firmGlobal.landmark?.trim().isNotEmpty == true)
        firmGlobal.landmark!.trim(),
      if (firmGlobal.city?.trim().isNotEmpty == true) firmGlobal.city!.trim(),
      if (firmGlobal.state?.trim().isNotEmpty == true) firmGlobal.state!.trim(),
      if (firmGlobal.pincode?.trim().isNotEmpty == true)
        firmGlobal.pincode!.trim(),
    ].join(', ');
    gstNumber = firmGlobal.gstNumber;
  }

  double totalAmount = 0;
  double totalPaid = 0;
  for (final e in entries) {
    totalAmount += e.amount;
    totalPaid += e.paid;
  }
  final totalBalance = (totalAmount - totalPaid) < 0
      ? 0.0
      : totalAmount - totalPaid;

  pw.Widget firmHeader() {
    return pw.Center(
      child: pw.Column(
        children: [
          pw.Text(firmName, style: pw.TextStyle(font: fontBold, fontSize: 18)),
          pw.SizedBox(height: 4),
          if (firmAddress.isNotEmpty)
            pw.Text(firmAddress, style: const pw.TextStyle(fontSize: 10)),
          if (Globals.userDetails?.phoneNumber != null)
            pw.Text(
              'Phone: ${Globals.userDetails!.phoneNumber}',
              style: const pw.TextStyle(fontSize: 10),
            ),
          if (gstNumber?.trim().isNotEmpty == true)
            pw.Text('GST: $gstNumber', style: const pw.TextStyle(fontSize: 10)),
        ],
      ),
    );
  }

  pw.Widget titleRow() {
    return pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              'EXPENSE REPORT',
              style: pw.TextStyle(font: fontBold, fontSize: 12),
            ),
            pw.SizedBox(height: 4),
            pw.Text(
              'FY: $financialYear   |   Month: $monthLabel',
              style: pw.TextStyle(font: fontBold, fontSize: 11),
            ),
          ],
        ),
        pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            pw.Text(
              'Total Entries: ${entries.length}',
              style: const pw.TextStyle(fontSize: 10),
            ),
            pw.Text(
              'Type: $typeLabel',
              style: const pw.TextStyle(fontSize: 10),
            ),
          ],
        ),
      ],
    );
  }

  pw.Widget footer(pw.Context context) {
    return pw.Column(
      children: [
        pw.Divider(),
        pw.Text(
          'Page ${context.pageNumber} of ${context.pagesCount}',
          style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey),
        ),
      ],
    );
  }

  pw.Widget headCell(String text, int flex, {pw.TextAlign? align, PdfColor? color}) {
    return pw.Expanded(
      flex: flex,
      child: pw.Text(
        text,
        textAlign: align ?? pw.TextAlign.center,
        style: pw.TextStyle(font: fontBold, fontSize: 9, color: color ?? PdfColors.white),
      ),
    );
  }

  pw.Widget bodyCell(
    String text,
    int flex, {
    pw.TextAlign? align,
    bool bold = false,
  }) {
    return pw.Expanded(
      flex: flex,
      child: pw.Text(
        text,
        textAlign: align ?? pw.TextAlign.center,
        style: pw.TextStyle(font: bold ? fontBold : null, fontSize: 8),
      ),
    );
  }

  final primaryOrange = PdfColor.fromHex('#FF852F');

  // ── Detailed expense list ────────────────────────────────────────────────
  pdf.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.all(32),
      theme: pw.ThemeData.withFont(base: fontNormal, bold: fontBold),
      header: (context) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          firmHeader(),
          pw.SizedBox(height: 8),
          pw.Divider(color: primaryOrange, thickness: 1.5),
          pw.SizedBox(height: 6),
          titleRow(),
          pw.SizedBox(height: 12),
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(vertical: 6, horizontal: 4),
            decoration: pw.BoxDecoration(
              color: primaryOrange,
              borderRadius: pw.BorderRadius.circular(4),
            ),
            child: pw.Row(
              children: [
                headCell('Date', 2, align: pw.TextAlign.left),
                headCell('Expense No.', 2),
                headCell('Details', 4),
                headCell('Type', 2),
                headCell('Mode', 2),
                headCell('Amount', 2),
                headCell('Paid', 2),
                headCell('Balance', 2),
              ],
            ),
          ),
        ],
      ),
      footer: footer,
      build: (context) {
        if (entries.isEmpty) {
          return [
            pw.SizedBox(height: 24),
            pw.Center(
              child: pw.Text(
                'No expenses found for the selected period',
                style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey),
              ),
            ),
          ];
        }
        return [
          ...entries.map(
            (e) => pw.Container(
              padding: const pw.EdgeInsets.symmetric(
                vertical: 6,
                horizontal: 4,
              ),
              decoration: const pw.BoxDecoration(
                border: pw.Border(
                  bottom: pw.BorderSide(color: PdfColors.grey300, width: 0.5),
                ),
              ),
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  bodyCell(
                    DateFormat('dd/MM/yyyy').format(e.date),
                    2,
                    align: pw.TextAlign.left,
                  ),
                  bodyCell(e.number, 2),
                  bodyCell(e.details, 4),
                  bodyCell(e.type, 2),
                  bodyCell(e.mode, 2),
                  bodyCell(formatCurrency(e.amount), 2),
                  bodyCell(e.paid > 0 ? formatCurrency(e.paid) : '-', 2),
                  bodyCell(e.balance > 0 ? formatCurrency(e.balance) : '-', 2),
                ],
              ),
            ),
          ),
          pw.SizedBox(height: 8),
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(vertical: 6, horizontal: 4),
            decoration: pw.BoxDecoration(
              color: PdfColor.fromHex('#FFEAD9'),
              borderRadius: pw.BorderRadius.circular(4),
              border: pw.Border.all(color: PdfColor.fromHex('#FFD1B3')),
            ),
            child: pw.Row(
              children: [
                pw.Expanded(
                  flex: 2,
                  child: pw.Text(
                    'Total',
                    style: pw.TextStyle(font: fontBold, fontSize: 9),
                  ),
                ),
                pw.Expanded(flex: 2, child: pw.SizedBox()),
                pw.Expanded(flex: 4, child: pw.SizedBox()),
                pw.Expanded(flex: 2, child: pw.SizedBox()),
                pw.Expanded(flex: 2, child: pw.SizedBox()),
                pw.Expanded(
                  flex: 2,
                  child: pw.Text(
                    formatCurrency(totalAmount),
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(font: fontBold, fontSize: 9),
                  ),
                ),
                pw.Expanded(
                  flex: 2,
                  child: pw.Text(
                    formatCurrency(totalPaid),
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(font: fontBold, fontSize: 9),
                  ),
                ),
                pw.Expanded(
                  flex: 2,
                  child: pw.Text(
                    formatCurrency(totalBalance),
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(font: fontBold, fontSize: 9),
                  ),
                ),
              ],
            ),
          ),
        ];
      },
    ),
  );

  return pdf.save();
}

Future<void> openExpenseReportPdf({
  required BuildContext context,
  required List<ExpenseReportEntry> entries,
  required String financialYear,
  required String monthLabel,
  required String typeLabel,
  Firm? firmDetails,
}) async {
  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (context) => const Center(child: CircularProgressIndicator()),
  );

  try {
    final bytes = await generateExpenseReportPdf(
      entries: entries,
      financialYear: financialYear,
      monthLabel: monthLabel,
      typeLabel: typeLabel,
      firmDetails: firmDetails,
    );

    if (context.mounted) {
      Navigator.of(context).pop();

      final fyText = financialYear == 'All Years'
          ? 'All Years'
          : 'FY $financialYear';
      final fileName = 'Expense Report ($fyText - $monthLabel).pdf'.replaceAll(
        RegExp(r'[\\/:*?"<>|]'),
        '_',
      );

      showDialog(
        context: context,
        builder: (context) => PdfViewerWidget(
          pdfBytes: bytes,
          title: 'Expense Report - $fyText',
          downloadFileName: fileName,
        ),
      );
    }
  } catch (e) {
    debugPrint('Error generating expense report PDF: $e');
    if (context.mounted) {
      Navigator.of(context).pop();
    }
  }
}
