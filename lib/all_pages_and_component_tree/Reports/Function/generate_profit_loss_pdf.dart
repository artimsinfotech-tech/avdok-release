import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../../../Global/widgets/pdf_viewer.dart';
import '../../../../database/database.dart';
import '../../../../services/globals.dart';
import 'profit_loss_data.dart';

/// Builds the Profit & Loss statement PDF (A4 landscape).
///
/// [columns] are the statement columns for the chosen view; with a single
/// column (the full-year view) a "% of Income" column is added automatically.
Future<Uint8List> generateProfitLossPdf({
  required String financialYear,
  required String viewLabel,
  required List<PnlColumn> columns,
  required PnlFigures total,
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

  final isProfit = total.profit >= 0;
  final profitColor = isProfit ? green : red;

  // ── Summary boxes ─────────────────────────────────────────────────────────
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

  final margin = total.marginPercent;
  String plainEnglish() {
    if (total.income <= 0 && total.totalExpenses <= 0) {
      return 'No income or expenses were recorded in this period.';
    }
    if (total.income <= 0) {
      return 'No sales were recorded in this period, so the expenses of '
          '${formatInr(total.totalExpenses)} show up as a loss.';
    }
    final spent = (total.totalExpenses / total.income * 100).round();
    if (isProfit) {
      return 'For every Rs. 100 earned, Rs. $spent went on expenses and '
          'Rs. ${100 - spent} stayed as profit.';
    }
    return 'Expenses were $spent% of income - for every Rs. 100 earned, '
        'Rs. ${spent - 100} more than that was spent.';
  }

  // ── Statement table ───────────────────────────────────────────────────────
  final showPct = columns.length == 1;
  final dataCount = columns.length + (showPct ? 1 : 0);
  final fs = dataCount > 8 ? 6.5 : (dataCount > 2 ? 8.0 : 9.0);
  final rows = pnlStatementRows();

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

  String moneyCell(double? v, {bool zeroAsDash = true}) {
    if (v == null) return '-';
    if (zeroAsDash && v.round() == 0) return '-';
    return formatInrPlain(v);
  }

  final headerRow = pw.TableRow(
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
      if (showPct) cell('% of Income', bold: true, color: PdfColors.white),
    ],
  );

  final tableRows = <pw.TableRow>[headerRow];
  for (final row in rows) {
    switch (row.kind) {
      case PnlRowKind.section:
        tableRows.add(
          pw.TableRow(
            decoration: pw.BoxDecoration(color: sectionShade),
            children: [
              cell(row.label, bold: true, align: pw.TextAlign.left),
              for (var i = 0; i < dataCount; i++) cell(''),
            ],
          ),
        );
      case PnlRowKind.memoHeader:
        tableRows.add(
          pw.TableRow(
            decoration: pw.BoxDecoration(color: shade),
            children: [
              cell(
                row.label,
                bold: true,
                align: pw.TextAlign.left,
                size: fs - 0.5,
                color: PdfColors.grey700,
              ),
              for (var i = 0; i < dataCount; i++) cell(''),
            ],
          ),
        );
      case PnlRowKind.profit:
        tableRows.add(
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
                  final v = row.value!(c.figures) ?? 0;
                  return cell(
                    moneyCell(v, zeroAsDash: false),
                    bold: true,
                    color: v >= 0 ? green : red,
                  );
                }(),
              if (showPct)
                cell(
                  total.income > 0
                      ? '${(total.profit / total.income * 100).toStringAsFixed(1)}%'
                      : '-',
                  bold: true,
                  color: profitColor,
                ),
            ],
          ),
        );
      case PnlRowKind.percent:
        tableRows.add(
          pw.TableRow(
            children: [
              cell(
                row.label,
                align: pw.TextAlign.left,
                color: PdfColors.grey700,
              ),
              for (final c in columns)
                () {
                  final v = row.value!(c.figures);
                  return cell(
                    v == null ? '-' : '${v.toStringAsFixed(1)}%',
                    color: PdfColors.grey700,
                  );
                }(),
              if (showPct) cell(''),
            ],
          ),
        );
      case PnlRowKind.total:
      case PnlRowKind.subtotal:
        final isTotal = row.kind == PnlRowKind.total;
        tableRows.add(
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
                cell(
                  moneyCell(row.value!(c.figures), zeroAsDash: !isTotal),
                  bold: true,
                ),
              if (showPct)
                cell(
                  total.income > 0
                      ? '${((row.value!(columns.first.figures) ?? 0) / total.income * 100).toStringAsFixed(1)}%'
                      : '-',
                  bold: true,
                ),
            ],
          ),
        );
      case PnlRowKind.deduction:
      case PnlRowKind.line:
      case PnlRowKind.memo:
        final isMemo = row.kind == PnlRowKind.memo;
        final isDeduction = row.kind == PnlRowKind.deduction;
        final color = isMemo ? PdfColors.grey700 : (isDeduction ? green : null);
        tableRows.add(
          pw.TableRow(
            children: [
              cell(
                row.label,
                align: pw.TextAlign.left,
                indent: 14,
                color: color,
              ),
              for (final c in columns)
                cell(moneyCell(row.value!(c.figures)), color: color),
              if (showPct)
                cell(
                  !isMemo && total.income > 0
                      ? () {
                          final v = row.value!(columns.first.figures) ?? 0;
                          return v.round() == 0
                              ? '-'
                              : '${(v / total.income * 100).toStringAsFixed(1)}%';
                        }()
                      : '',
                  color: color,
                ),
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
              'PROFIT & LOSS STATEMENT',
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
            pw.Expanded(child: box('TOTAL INCOME', formatInr(total.income))),
            pw.SizedBox(width: 6),
            pw.Expanded(
              child: box('TOTAL EXPENSES', formatInr(total.totalExpenses)),
            ),
            pw.SizedBox(width: 6),
            pw.Expanded(
              child: box(
                isProfit ? 'NET PROFIT' : 'NET LOSS',
                formatInr(total.profit.abs()),
                color: profitColor,
              ),
            ),
            pw.SizedBox(width: 6),
            pw.Expanded(
              child: box(
                'PROFIT MARGIN',
                margin == null ? '-' : '${margin.toStringAsFixed(1)}%',
                color: margin == null ? null : profitColor,
              ),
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
        pw.Table(columnWidths: columnWidths, children: tableRows),
        pw.SizedBox(height: 12),
        pw.Text('Notes', style: pw.TextStyle(font: fontBold, fontSize: 8)),
        pw.SizedBox(height: 2),
        for (final note in const [
          'Sales exclude GST. GST collected and TDS deducted by clients are shown for information only.',
          'Payroll uses generated payslips (by payroll month). Months without a generated payslip are not included.',
          'Staff loans and their EMI recovery are balance-sheet items - they do not change profit.',
          'Amounts are rounded to the nearest rupee.',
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

Future<void> openProfitLossPdf({
  required BuildContext context,
  required String financialYear,
  required String viewLabel,
  required List<PnlColumn> columns,
  required PnlFigures total,
  Firm? firmDetails,
}) async {
  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (context) => const Center(child: CircularProgressIndicator()),
  );

  try {
    final bytes = await generateProfitLossPdf(
      financialYear: financialYear,
      viewLabel: viewLabel,
      columns: columns,
      total: total,
      firmDetails: firmDetails,
    );

    if (context.mounted) {
      Navigator.of(context).pop();

      final fileName = 'Profit and Loss (FY $financialYear - $viewLabel).pdf'
          .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');

      showDialog(
        context: context,
        builder: (context) => PdfViewerWidget(
          pdfBytes: bytes,
          title: 'Profit & Loss - FY $financialYear',
          downloadFileName: fileName,
        ),
      );
    }
  } catch (e) {
    debugPrint('Error generating profit & loss PDF: $e');
    if (context.mounted) {
      Navigator.of(context).pop();
    }
  }
}
