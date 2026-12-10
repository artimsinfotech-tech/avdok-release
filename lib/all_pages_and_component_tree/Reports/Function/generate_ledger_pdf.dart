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

class LedgerEntry {
  final DateTime date;
  final String type;
  final String number;
  final String paymentMode;
  final double invoiceAmount;
  final double paymentAmount;
  final double balance;
  final String adjustedInvoice;

  /// Reference details of the invoice (invoice rows only).
  final Map<ReportExtraColumn, String> references;

  LedgerEntry({
    required this.date,
    required this.type,
    required this.number,
    required this.paymentMode,
    required this.invoiceAmount,
    required this.paymentAmount,
    required this.balance,
    required this.adjustedInvoice,
    this.references = const {},
  });
}

Future<Uint8List> generateLedgerPdf({
  required Client client,
  required List<LedgerEntry> entries,
  required String financialYear,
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

  // Build firm address - prefer database firm over global firm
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

  // Build client address (with referred client logic from invoice PDF)
  final bool isReferred =
      (client.clientSource?.trim().toLowerCase() ?? '') == 'referred';
  final String partyName = isReferred
      ? (client.refFirmName?.trim().isNotEmpty == true
            ? client.refFirmName!.trim()
            : (client.name ?? 'N/A'))
      : (client.name ?? 'N/A');
  final String clientAddress = isReferred
      ? (client.refFirmAddress?.trim().isNotEmpty == true
            ? client.refFirmAddress!.trim()
            : '')
      : (() {
          final parts = [
            if (client.address?.trim().isNotEmpty == true) client.address!.trim(),
            if (client.state?.trim().isNotEmpty == true) client.state!.trim(),
            if (client.pincode?.trim().isNotEmpty == true) client.pincode!.trim(),
          ];
          return parts.join(', ');
        })();
  final String partyContact = isReferred
      ? (client.firmContactNumber?.trim() ?? '')
      : (client.contactNumber1?.trim() ?? '');

  // Calculate totals
  double totalInvoice = 0;
  double totalPayment = 0;
  double finalBalance = 0;
  for (final entry in entries) {
    totalInvoice += entry.invoiceAmount;
    totalPayment += entry.paymentAmount;
    finalBalance = entry.balance;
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
            pw.SizedBox(height: 12),
            pw.Divider(color: primaryOrange, thickness: 1.5),
            pw.SizedBox(height: 8),
            pw.Text(
              'GENERAL LEDGER',
              style: pw.TextStyle(font: fontBold, fontSize: 12),
            ),
            pw.SizedBox(height: 8),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'Party Name: $partyName',
                      style: pw.TextStyle(font: fontBold, fontSize: 11),
                    ),
                    if (clientAddress.isNotEmpty)
                      pw.Text(clientAddress, style: pw.TextStyle(fontSize: 9)),
                    if (partyContact.isNotEmpty)
                      pw.Text(
                        'Phone: $partyContact',
                        style: pw.TextStyle(fontSize: 9),
                      ),
                  ],
                ),
                pw.Text(
                  'FY: $financialYear',
                  style: pw.TextStyle(font: fontBold, fontSize: 11),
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
                      'Type',
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(font: fontBold, fontSize: 9, color: PdfColors.white),
                    ),
                  ),
                  pw.Expanded(
                    flex: 2,
                    child: pw.Text(
                      'Number',
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(font: fontBold, fontSize: 9, color: PdfColors.white),
                    ),
                  ),
                  pw.Expanded(
                    flex: 2,
                    child: pw.Text(
                      'Payment Mode',
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(font: fontBold, fontSize: 9, color: PdfColors.white),
                    ),
                  ),
                  pw.Expanded(
                    flex: 2,
                    child: pw.Text(
                      'Invoice Amt',
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(font: fontBold, fontSize: 9, color: PdfColors.white),
                    ),
                  ),
                  pw.Expanded(
                    flex: 2,
                    child: pw.Text(
                      'Payment Amt',
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(font: fontBold, fontSize: 9, color: PdfColors.white),
                    ),
                  ),
                  pw.Expanded(
                    flex: 2,
                    child: pw.Text(
                      'Balance',
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(font: fontBold, fontSize: 9, color: PdfColors.white),
                    ),
                  ),
                  pw.Expanded(
                    flex: 2,
                    child: pw.Text(
                      'Adjusted Invoice',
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
                    child: pw.Text(entry.type, textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: 8)),
                  ),
                  pw.Expanded(
                    flex: 2,
                    child: pw.Text(entry.number, textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: 8)),
                  ),
                  pw.Expanded(
                    flex: 2,
                    child: pw.Text(entry.paymentMode, textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: 8)),
                  ),
                  pw.Expanded(
                    flex: 2,
                    child: pw.Text(
                      entry.invoiceAmount > 0 ? formatCurrency(entry.invoiceAmount) : '',
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(fontSize: 8),
                    ),
                  ),
                  pw.Expanded(
                    flex: 2,
                    child: pw.Text(
                      entry.paymentAmount > 0 ? formatCurrency(entry.paymentAmount) : '',
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(fontSize: 8),
                    ),
                  ),
                  pw.Expanded(
                    flex: 2,
                    child: pw.Text(
                      formatCurrency(entry.balance),
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(fontSize: 8),
                    ),
                  ),
                  pw.Expanded(
                    flex: 2,
                    child: pw.Text(
                      entry.adjustedInvoice,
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
                pw.Expanded(flex: 2, child: pw.Text('Total', style: pw.TextStyle(font: fontBold, fontSize: 9))),
                pw.Expanded(flex: 2, child: pw.SizedBox()),
                pw.Expanded(flex: 2, child: pw.SizedBox()),
                pw.Expanded(flex: 2, child: pw.SizedBox()),
                pw.Expanded(
                  flex: 2,
                  child: pw.Text(
                    formatCurrency(totalInvoice),
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(font: fontBold, fontSize: 9),
                  ),
                ),
                pw.Expanded(
                  flex: 2,
                  child: pw.Text(
                    formatCurrency(totalPayment),
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(font: fontBold, fontSize: 9),
                  ),
                ),
                pw.Expanded(
                  flex: 2,
                  child: pw.Text(
                    formatCurrency(finalBalance),
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(font: fontBold, fontSize: 9),
                  ),
                ),
                pw.Expanded(flex: 2, child: pw.SizedBox()),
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

Future<void> printLedgerPdf({
  required Client client,
  required List<LedgerEntry> entries,
  required String financialYear,
  Firm? firmDetails,
  List<ReportExtraColumn> extraColumns = const [],
}) async {
  final bytes = await generateLedgerPdf(
    client: client,
    entries: entries,
    financialYear: financialYear,
    firmDetails: firmDetails,
    extraColumns: extraColumns,
  );
  await Printing.layoutPdf(
    onLayout: (format) async => bytes,
    name: 'ledger_${client.name}_${financialYear.replaceAll('-', '_')}.pdf',
  );
}

Future<void> shareLedgerPdf({
  required Client client,
  required List<LedgerEntry> entries,
  required String financialYear,
  Firm? firmDetails,
  List<ReportExtraColumn> extraColumns = const [],
}) async {
  final bytes = await generateLedgerPdf(
    client: client,
    entries: entries,
    financialYear: financialYear,
    firmDetails: firmDetails,
    extraColumns: extraColumns,
  );
  await Printing.sharePdf(
    bytes: bytes,
    filename: 'ledger_${client.name}_${financialYear.replaceAll('-', '_')}.pdf',
  );
}

Future<void> openLedgerPdf({
  required BuildContext context,
  required Client client,
  required List<LedgerEntry> entries,
  required String financialYear,
  Firm? firmDetails,
  List<ReportExtraColumn> extraColumns = const [],
}) async {
  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (context) => const Center(child: CircularProgressIndicator()),
  );

  try {
    final bytes = await generateLedgerPdf(
      client: client,
      entries: entries,
      financialYear: financialYear,
      firmDetails: firmDetails,
      extraColumns: extraColumns,
    );

    if (context.mounted) {
      Navigator.of(context).pop();
      
      final clientName = client.name ?? 'Unknown';
      final fileName = '$clientName - Ledger ($financialYear).pdf'
          .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');

      showDialog(
        context: context,
        builder: (context) => PdfViewerWidget(
          pdfBytes: bytes,
          title: 'General Ledger - $clientName',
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
