import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../../../Global/widgets/pdf_viewer.dart';
import '../../../../database/database.dart';
import '../../../../services/globals.dart';
import 'cash_flow_data.dart';
import 'profit_loss_data.dart' show formatInr, formatInrPlain;

/// Builds the Cash Flow Statement PDF (A4 landscape).
///
/// [fyTotal] is the whole-year column (used for the summary boxes); [columns]
/// are the statement columns of the chosen view.
Future<Uint8List> generateCashFlowPdf({
  required String financialYear,
  required String viewLabel,
  required List<CashColumn> columns,
  required CashColumn fyTotal,
  Firm? firmDetails,
}) async {
  final firmDb = firmDetails;
  final firmGlobal = Globals.firmDetails;
  final fontNormal = await PdfGoogleFonts.notoSansRegular();
  final fontBold = await PdfGoogleFonts.notoSansBold();

  final pdf = pw.Document();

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

  final green = PdfColor.fromHex('#2E7D32');
  final red = PdfColor.fromHex('#C62828');
  final primaryOrange = PdfColor.fromHex('#FF852F');
  final shade = PdfColor.fromHex('#FFF4EC');
  final sectionShade = PdfColor.fromHex('#FFEAD9');

  final f = fyTotal.figures;
  final isPositive = f.netChange >= 0;
  final netColor = isPositive ? green : red;

  pw.Widget box(String label, String value, {PdfColor? color}) {
    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(vertical: 8, horizontal: 6),
      decoration: pw.BoxDecoration(
        color: shade,
        borderRadius: pw.BorderRadius.circular(8),
        border: pw.Border.all(color: PdfColor.fromHex('#FFD1B3')),
      ),
      child: pw.Column(
        children: [
          pw.Text(
            value,
            style: pw.TextStyle(
              font: fontBold,
              fontSize: 15,
              color: color ?? PdfColors.grey900,
            ),
          ),
          pw.SizedBox(height: 3),
          pw.Text(
            label,
            style: pw.TextStyle(
              font: fontBold,
              fontSize: 7.5,
              color: PdfColor.fromHex('#9A3412'),
            ),
          ),
        ],
      ),
    );
  }

  String plainEnglish() {
    if (f.isEmpty) return 'No cash movements were recorded in this period.';
    final n = formatInr(f.netChange.abs());
    return isPositive
        ? 'More cash came in than went out - your cash grew by $n.'
        : 'More cash went out than came in - your cash shrank by $n.';
  }

  final dataCount = columns.length;
  final fs = dataCount > 8 ? 6.5 : (dataCount > 2 ? 8.0 : 9.0);

  pw.Widget cell(
    String text, {
    bool bold = false,
    PdfColor? color,
    pw.TextAlign align = pw.TextAlign.right,
    double? size,
    double indent = 0,
  }) {
    return pw.Padding(
      padding: pw.EdgeInsets.fromLTRB(4 + indent, 3.5, 4, 3.5),
      child: pw.Text(
        text,
        textAlign: align,
        style: pw.TextStyle(
          font: bold ? fontBold : null,
          fontSize: size ?? fs,
          color: color,
        ),
      ),
    );
  }

  String money(double? v, {bool zeroAsDash = true}) {
    if (v == null) return '-';
    if (zeroAsDash && v.round() == 0) return '-';
    return formatInrPlain(v);
  }

  final rows = <pw.TableRow>[
    pw.TableRow(
      decoration: pw.BoxDecoration(color: primaryOrange),
      children: [
        cell('Particulars (Rs.)', bold: true, align: pw.TextAlign.left, color: PdfColors.white),
        for (final c in columns)
          pw.Padding(
            padding: const pw.EdgeInsets.fromLTRB(4, 3.5, 4, 3.5),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Text(
                  c.label,
                  style: pw.TextStyle(font: fontBold, fontSize: fs, color: PdfColors.white),
                ),
                pw.Text(
                  c.subLabel,
                  style: pw.TextStyle(
                    fontSize: fs - 1.5,
                    color: PdfColor.fromHex('#FFF0E6'),
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  ];

  for (final row in cashStatementRows()) {
    switch (row.kind) {
      case CashRowKind.section:
        rows.add(
          pw.TableRow(
            decoration: pw.BoxDecoration(color: sectionShade),
            children: [
              cell(row.label, bold: true, align: pw.TextAlign.left),
              for (var i = 0; i < dataCount; i++) cell(''),
            ],
          ),
        );
      case CashRowKind.net:
        rows.add(
          pw.TableRow(
            decoration: pw.BoxDecoration(
              color: shade,
              border: pw.Border(
                top: pw.BorderSide(color: primaryOrange, width: 0.8),
                bottom: pw.BorderSide(color: primaryOrange, width: 0.8),
              ),
            ),
            children: [
              cell(row.label, bold: true, align: pw.TextAlign.left),
              for (final c in columns)
                () {
                  final v = row.value!(c) ?? 0;
                  return cell(
                    money(v, zeroAsDash: false),
                    bold: true,
                    color: v >= 0 ? green : red,
                  );
                }(),
            ],
          ),
        );
      case CashRowKind.balance:
        rows.add(
          pw.TableRow(
            children: [
              cell(row.label, bold: true, align: pw.TextAlign.left),
              for (final c in columns)
                cell(money(row.value!(c), zeroAsDash: false), bold: true),
            ],
          ),
        );
      case CashRowKind.total:
      case CashRowKind.subtotal:
        final isTotal = row.kind == CashRowKind.total;
        rows.add(
          pw.TableRow(
            decoration: pw.BoxDecoration(
              color: isTotal ? shade : null,
              border: const pw.Border(
                top: pw.BorderSide(color: PdfColors.grey400, width: 0.5),
              ),
            ),
            children: [
              cell(
                row.label,
                bold: true,
                align: pw.TextAlign.left,
                indent: isTotal ? 0 : 8,
              ),
              for (final c in columns)
                cell(money(row.value!(c), zeroAsDash: !isTotal), bold: true),
            ],
          ),
        );
      case CashRowKind.line:
        rows.add(
          pw.TableRow(
            children: [
              cell(row.label, align: pw.TextAlign.left, indent: 14),
              for (final c in columns) cell(money(row.value!(c))),
            ],
          ),
        );
    }
  }

  final columnWidths = <int, pw.TableColumnWidth>{
    0: pw.FlexColumnWidth(dataCount > 8 ? 3.6 : 3.0),
    for (var i = 1; i <= dataCount; i++)
      i: dataCount <= 2
          ? const pw.FixedColumnWidth(120)
          : const pw.FlexColumnWidth(1),
  };

  pdf.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.all(28),
      theme: pw.ThemeData.withFont(base: fontNormal, bold: fontBold),
      footer: (context) => pw.Column(
        children: [
          pw.Divider(),
          pw.Text(
            'Page ${context.pageNumber} of ${context.pagesCount}',
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey),
          ),
        ],
      ),
      build: (context) => [
        pw.Center(
          child: pw.Column(
            children: [
              pw.Text(
                firmName,
                style: pw.TextStyle(font: fontBold, fontSize: 18),
              ),
              pw.SizedBox(height: 4),
              if (firmAddress.isNotEmpty)
                pw.Text(firmAddress, style: const pw.TextStyle(fontSize: 10)),
              if (Globals.userDetails?.phoneNumber != null)
                pw.Text(
                  'Phone: ${Globals.userDetails!.phoneNumber}',
                  style: const pw.TextStyle(fontSize: 10),
                ),
              if (gstNumber?.trim().isNotEmpty == true)
                pw.Text(
                  'GST: $gstNumber',
                  style: const pw.TextStyle(fontSize: 10),
                ),
            ],
          ),
        ),
        pw.SizedBox(height: 10),
        pw.Divider(color: primaryOrange, thickness: 1.5),
        pw.SizedBox(height: 6),
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              'CASH FLOW STATEMENT',
              style: pw.TextStyle(font: fontBold, fontSize: 12),
            ),
            pw.Text(
              'FY $financialYear   |   $viewLabel',
              style: pw.TextStyle(font: fontBold, fontSize: 11),
            ),
          ],
        ),
        pw.SizedBox(height: 10),
        pw.Row(
          children: [
            pw.Expanded(child: box('CASH RECEIVED', formatInr(f.totalIn))),
            pw.SizedBox(width: 6),
            pw.Expanded(child: box('CASH PAID OUT', formatInr(f.totalOut))),
            pw.SizedBox(width: 6),
            pw.Expanded(
              child: box(
                isPositive ? 'NET CASH INFLOW' : 'NET CASH OUTFLOW',
                formatInr(f.netChange.abs()),
                color: netColor,
              ),
            ),
            pw.SizedBox(width: 6),
            pw.Expanded(
              child: box('CLOSING CASH (EST.)', formatInr(fyTotal.closing)),
            ),
          ],
        ),
        pw.SizedBox(height: 8),
        pw.Text(
          plainEnglish(),
          style: pw.TextStyle(
            font: fontBold,
            fontSize: 9,
            color: PdfColors.grey800,
          ),
        ),
        pw.SizedBox(height: 10),
        pw.Table(columnWidths: columnWidths, children: rows),
        pw.SizedBox(height: 12),
        pw.Text('Notes', style: pw.TextStyle(font: fontBold, fontSize: 8)),
        pw.SizedBox(height: 2),
        for (final note in const [
          'Cash basis: each amount is counted on the day the money moved - not on the invoice or expense date.',
          'Opening / closing cash is an estimate built from the cash flows recorded in the app (no bank opening balance is tracked).',
          'Salaries are counted on the salary paid date. PF is assumed deposited the same day. Other payroll recoveries are not shown.',
          'Staff loans are counted on their approval date. Amounts are rounded to the nearest rupee.',
        ])
          pw.Text(
            '- $note',
            style: const pw.TextStyle(fontSize: 7.5, color: PdfColors.grey700),
          ),
      ],
    ),
  );

  return pdf.save();
}

Future<void> openCashFlowPdf({
  required BuildContext context,
  required String financialYear,
  required String viewLabel,
  required List<CashColumn> columns,
  required CashColumn fyTotal,
  Firm? firmDetails,
}) async {
  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (context) => const Center(child: CircularProgressIndicator()),
  );

  try {
    final bytes = await generateCashFlowPdf(
      financialYear: financialYear,
      viewLabel: viewLabel,
      columns: columns,
      fyTotal: fyTotal,
      firmDetails: firmDetails,
    );

    if (context.mounted) {
      Navigator.of(context).pop();

      final fileName = 'Cash Flow (FY $financialYear - $viewLabel).pdf'
          .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');

      showDialog(
        context: context,
        builder: (context) => PdfViewerWidget(
          pdfBytes: bytes,
          title: 'Cash Flow - FY $financialYear',
          downloadFileName: fileName,
        ),
      );
    }
  } catch (e) {
    debugPrint('Error generating cash flow PDF: $e');
    if (context.mounted) {
      Navigator.of(context).pop();
    }
  }
}
