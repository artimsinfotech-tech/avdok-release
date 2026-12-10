import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../../../Global/widgets/pdf_viewer.dart';
import '../../../../database/database.dart';
import '../../../../services/globals.dart';
import '../Common/report_extra_columns_dialog.dart';

class SaleAnalysisEntry {
  final DateTime date;
  final String invoiceNumber;
  final String clientName;
  final double amount;
  final String paymentStatus;
  final Map<ReportExtraColumn, String> references;

  SaleAnalysisEntry({
    required this.date,
    required this.invoiceNumber,
    required this.clientName,
    required this.amount,
    required this.paymentStatus,
    this.references = const {},
  });
}

Future<Uint8List> generateSaleAnalysisPdf({
  required List<SaleAnalysisEntry> entries,
  required String period,
  Firm? firmDetails,
  List<ReportExtraColumn> extraColumns = const [],
}) async {
  final firmDb = firmDetails;
  final firmGlobal = Globals.firmDetails;
  final fontNormal = await PdfGoogleFonts.notoSansRegular();
  final fontBold = await PdfGoogleFonts.notoSansBold();

  final pdf = pw.Document();
  final currency = NumberFormat.currency(locale: 'en_IN', symbol: '₹ ');
  final primaryOrange = PdfColor.fromHex('#FF852F');

  String formatCurrency(double val) => currency.format(val).trim();

  // Build firm info
  String firmName = 'Law Firm';
  String firmAddress = '';
  String? gstNumber;

  if (firmDb != null) {
    firmName = firmDb.firmName ?? firmName;
    final parts = [
      if (firmDb.landmark?.trim().isNotEmpty == true) firmDb.landmark!.trim(),
      if (firmDb.city?.trim().isNotEmpty == true) firmDb.city!.trim(),
      if (firmDb.state?.trim().isNotEmpty == true) firmDb.state!.trim(),
      if (firmDb.pincode?.trim().isNotEmpty == true) firmDb.pincode!.trim(),
    ];
    firmAddress = parts.join(', ');
    gstNumber = firmDb.gstNumber;
  } else if (firmGlobal != null) {
    firmName = firmGlobal.firmName;
    final parts = [
      if (firmGlobal.landmark?.trim().isNotEmpty == true) firmGlobal.landmark!.trim(),
      if (firmGlobal.city?.trim().isNotEmpty == true) firmGlobal.city!.trim(),
      if (firmGlobal.state?.trim().isNotEmpty == true) firmGlobal.state!.trim(),
      if (firmGlobal.pincode?.trim().isNotEmpty == true) firmGlobal.pincode!.trim(),
    ];
    firmAddress = parts.join(', ');
    gstNumber = firmGlobal.gstNumber;
  }

  // Calculate totals
  double totalAmount = 0;
  int paidCount = 0;
  int unpaidCount = 0;
  int partialCount = 0;
  for (final entry in entries) {
    totalAmount += entry.amount;
    if (entry.paymentStatus == 'Paid') {
      paidCount++;
    } else if (entry.paymentStatus == 'Partial') {
      partialCount++;
    } else {
      unpaidCount++;
    }
  }

  pdf.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.all(32),
      theme: pw.ThemeData.withFont(base: fontNormal, bold: fontBold),
      header: (context) {
        return pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Center(
              child: pw.Column(
                children: [
                  pw.Text(
                    firmName,
                    style: pw.TextStyle(font: fontBold, fontSize: 18),
                  ),
                  pw.SizedBox(height: 4),
                  if (firmAddress.isNotEmpty)
                    pw.Text(firmAddress, style: pw.TextStyle(fontSize: 10)),
                  if (Globals.userDetails?.phoneNumber != null)
                    pw.Text(
                      'Phone: ${Globals.userDetails!.phoneNumber}',
                      style: pw.TextStyle(fontSize: 10),
                    ),
                  if (gstNumber?.trim().isNotEmpty == true)
                    pw.Text(
                      'GST: $gstNumber',
                      style: pw.TextStyle(fontSize: 10),
                    ),
                ],
              ),
            ),
            pw.SizedBox(height: 8),
            pw.Divider(color: primaryOrange, thickness: 1.5),
            pw.SizedBox(height: 6),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'SALE ANALYSIS',
                      style: pw.TextStyle(font: fontBold, fontSize: 12),
                    ),
                    pw.SizedBox(height: 4),
                    pw.Text(
                      'Period: $period',
                      style: pw.TextStyle(font: fontBold, fontSize: 11),
                    ),
                  ],
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text(
                      'Total Invoices: ${entries.length}',
                      style: pw.TextStyle(fontSize: 10),
                    ),
                    pw.Text(
                      'Paid: $paidCount | Partial: $partialCount | Unpaid: $unpaidCount',
                      style: pw.TextStyle(fontSize: 10),
                    ),
                  ],
                ),
              ],
            ),
            pw.SizedBox(height: 12),
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(vertical: 6, horizontal: 4),
              decoration: pw.BoxDecoration(
                color: primaryOrange,
                borderRadius: pw.BorderRadius.circular(4),
              ),
              child: pw.Row(
                children: [
                  pw.Expanded(
                    flex: 2,
                    child: pw.Text(
                      'Date',
                      style: pw.TextStyle(font: fontBold, fontSize: 9, color: PdfColors.white),
                    ),
                  ),
                  pw.Expanded(
                    flex: 2,
                    child: pw.Text(
                      'Invoice No.',
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(font: fontBold, fontSize: 9, color: PdfColors.white),
                    ),
                  ),
                  pw.Expanded(
                    flex: 2,
                    child: pw.Text(
                      'Status',
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(font: fontBold, fontSize: 9, color: PdfColors.white),
                    ),
                  ),
                  pw.Expanded(
                    flex: 3,
                    child: pw.Text(
                      'Client Name',
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(font: fontBold, fontSize: 9, color: PdfColors.white),
                    ),
                  ),
                  pw.Expanded(
                    flex: 2,
                    child: pw.Text(
                      'Amount',
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(font: fontBold, fontSize: 9, color: PdfColors.white),
                    ),
                  ),
                  for (final field in extraColumns)
                    pw.Expanded(
                      flex: field.pdfFlex,
                      child: pw.Text(
                        field.printLabel,
                        textAlign: field.isLongText
                            ? pw.TextAlign.left
                            : pw.TextAlign.center,
                        style: pw.TextStyle(font: fontBold, fontSize: 9, color: PdfColors.white),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
      footer: (context) {
        return pw.Column(
          children: [
            pw.Divider(),
            pw.Text(
              'Page ${context.pageNumber} of ${context.pagesCount}',
              style: pw.TextStyle(fontSize: 8, color: PdfColors.grey),
            ),
          ],
        );
      },
      build: (context) {
        return [
          ...entries.map((entry) {
            return pw.Container(
              padding: const pw.EdgeInsets.symmetric(vertical: 6, horizontal: 4),
              decoration: pw.BoxDecoration(
                border: pw.Border(bottom: pw.BorderSide(color: PdfColors.grey300, width: 0.5)),
              ),
              child: pw.Row(
                children: [
                  pw.Expanded(
                    flex: 2,
                    child: pw.Text(
                      DateFormat('dd/MM/yyyy').format(entry.date),
                      style: pw.TextStyle(fontSize: 8),
                    ),
                  ),
                  pw.Expanded(
                    flex: 2,
                    child: pw.Text(
                      entry.invoiceNumber,
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(fontSize: 8),
                    ),
                  ),
                  pw.Expanded(
                    flex: 2,
                    child: pw.Text(
                      entry.paymentStatus,
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(
                        fontSize: 8,
                        color: _statusColor(entry.paymentStatus),
                      ),
                    ),
                  ),
                  pw.Expanded(
                    flex: 3,
                    child: pw.Text(
                      entry.clientName,
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(fontSize: 8),
                    ),
                  ),
                  pw.Expanded(
                    flex: 2,
                    child: pw.Text(
                      formatCurrency(entry.amount),
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(fontSize: 8),
                    ),
                  ),
                  for (final field in extraColumns)
                    pw.Expanded(
                      flex: field.pdfFlex,
                      child: pw.Text(
                        entry.references[field] ?? '',
                        textAlign: field.isLongText
                            ? pw.TextAlign.left
                            : pw.TextAlign.center,
                        style: pw.TextStyle(fontSize: 8),
                      ),
                    ),
                ],
              ),
            );
          }),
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
                pw.Expanded(flex: 2, child: pw.SizedBox()),
                pw.Expanded(flex: 3, child: pw.SizedBox()),
                pw.Expanded(
                  flex: 2,
                  child: pw.Text(
                    formatCurrency(totalAmount),
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(font: fontBold, fontSize: 9),
                  ),
                ),
                for (final field in extraColumns)
                  pw.Expanded(flex: field.pdfFlex, child: pw.SizedBox()),
              ],
            ),
          ),
        ];
      },
    ),
  );

  return pdf.save();
}

PdfColor _statusColor(String status) {
  switch (status) {
    case 'Paid':
      return PdfColor.fromHex('#4CAF50');
    case 'Partial':
      return PdfColor.fromHex('#FF9800');
    default:
      return PdfColor.fromHex('#F44336');
  }
}

Future<void> openSaleAnalysisPdf({
  required BuildContext context,
  required List<SaleAnalysisEntry> entries,
  required String period,
  Firm? firmDetails,
  List<ReportExtraColumn> extraColumns = const [],
}) async {
  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (context) => const Center(child: CircularProgressIndicator()),
  );

  try {
    final bytes = await generateSaleAnalysisPdf(
      entries: entries,
      period: period,
      firmDetails: firmDetails,
      extraColumns: extraColumns,
    );

    if (context.mounted) {
      Navigator.of(context).pop();

      final fileName = 'Sale Analysis ($period).pdf'
          .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');

      showDialog(
        context: context,
        builder: (context) => PdfViewerWidget(
          pdfBytes: bytes,
          title: 'Sale Analysis - $period',
          downloadFileName: fileName,
        ),
      );
    }
  } catch (e) {
    if (context.mounted) {
      Navigator.of(context).pop();
    }
  }
}
