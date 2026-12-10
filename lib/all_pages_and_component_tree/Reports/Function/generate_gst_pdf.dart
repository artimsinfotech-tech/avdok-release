import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../../../Global/widgets/pdf_viewer.dart';
import '../../../../database/database.dart';
import '../../../../services/globals.dart';
import 'gst_returns.dart';

/// Builds a GST report PDF (A4 landscape): firm header, a centred report
/// title and period, then every table in the layout of the GSTR-1 summary —
/// orange header row, grid, bold totals.
Future<Uint8List> generateGstPdf({
  required String reportTitle,
  required String periodLabel,
  required List<GstTable> tables,
  Firm? firmDetails,

  /// Fonts to use instead of the downloaded Noto Sans (tests, offline use).
  pw.Font? baseFont,
  pw.Font? boldFont,
  pw.Font? italicFont,
}) async {
  final firmDb = firmDetails;
  final firmGlobal = Globals.firmDetails;
  final fontNormal = baseFont ?? await PdfGoogleFonts.notoSansRegular();
  final fontBold = boldFont ?? await PdfGoogleFonts.notoSansBold();
  final fontItalic = italicFont ?? await PdfGoogleFonts.notoSansItalic();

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

  final primaryColor = PdfColor.fromHex('#FF852F');
  final totalShade = PdfColor.fromHex('#FFEAD9');
  const grid = PdfColors.grey300;

  pw.Widget cell(
    String text, {
    required double size,
    bool bold = false,
    bool right = false,
    PdfColor? color,
  }) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
      child: pw.Text(
        text,
        textAlign: right ? pw.TextAlign.right : pw.TextAlign.left,
        style: pw.TextStyle(
          font: bold ? fontBold : null,
          fontSize: size,
          color: color,
        ),
      ),
    );
  }

  /// Widgets of one table. Short tables are one unsplittable block (kept on
  /// a single page with their heading); long tables are emitted as separate
  /// top-level widgets so MultiPage can break the Table across pages — a
  /// Table nested in a Column cannot be split by the pdf package.
  List<pw.Widget> tableWidgets(
    GstTable t, {
    required bool first,
    required bool last,

    /// The table is the whole report: its header repeats through the page
    /// header, so the rows can go out as one table.
    required bool repeatHeaderOnEveryPage,
  }) {
    final n = t.columns.length;
    final size = n <= 6 ? 8.5 : (n <= 10 ? 7.5 : 6.3);

    pw.TableRow headerRow() => pw.TableRow(
      decoration: pw.BoxDecoration(color: primaryColor),
      children: [
        for (final c in t.columns)
          cell(
            c.label,
            size: size,
            bold: true,
            right: c.numeric,
            color: PdfColors.white,
          ),
      ],
    );

    pw.TableRow dataRow(List<Object?> r) => pw.TableRow(
      children: [
        for (var i = 0; i < n; i++)
          cell(
            gstCell(i < r.length ? r[i] : null),
            size: size,
            right: t.columns[i].numeric,
          ),
      ],
    );

    pw.TableRow totalRow() => pw.TableRow(
      decoration: pw.BoxDecoration(color: totalShade),
      children: [
        for (var i = 0; i < n; i++)
          cell(
            gstCell(i < t.total!.length ? t.total![i] : null),
            size: size,
            bold: true,
            right: t.columns[i].numeric,
          ),
      ],
    );

    pw.Table tableOf(List<pw.TableRow> rows) => pw.Table(
      border: pw.TableBorder.all(color: grid, width: 0.4),
      columnWidths: {
        for (var i = 0; i < n; i++) i: pw.FlexColumnWidth(t.columns[i].width),
      },
      children: rows,
    );

    final heading = <pw.Widget>[
      pw.Text(t.title, style: pw.TextStyle(font: fontBold, fontSize: 10.5)),
      if (t.subtitle != null)
        pw.Text(
          t.subtitle!,
          style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
        ),
      pw.SizedBox(height: 4),
    ];
    final empty = pw.Text(
      t.emptyText,
      style: pw.TextStyle(
        font: fontItalic,
        fontSize: 8.5,
        color: PdfColors.grey700,
      ),
    );
    final notes = <pw.Widget>[
      for (final note in t.notes)
        pw.Padding(
          padding: const pw.EdgeInsets.only(top: 3),
          child: pw.Text(
            'Note: $note',
            style: pw.TextStyle(
              font: fontItalic,
              fontSize: 7.5,
              color: PdfColors.grey700,
            ),
          ),
        ),
      // Space before the next table — not after the last one, where it
      // could spill onto an otherwise blank page.
      if (!last) pw.SizedBox(height: 16),
    ];

    // Padding is not a spanning widget, so MultiPage never splits it (a
    // Container with only a child would collapse to the splittable Column).
    // The limit stays low so such a block always fits on one page.
    if (t.rows.length <= 12) {
      return [
        pw.Padding(
          padding: pw.EdgeInsets.zero,
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              ...heading,
              if (t.rows.isEmpty)
                empty
              else
                tableOf([
                  headerRow(),
                  for (final r in t.rows) dataRow(r),
                  if (t.total != null) totalRow(),
                ]),
              ...notes,
            ],
          ),
        ),
      ];
    }

    if (repeatHeaderOnEveryPage) {
      return [
        ...heading,
        tableOf([
          headerRow(),
          for (final r in t.rows) dataRow(r),
          if (t.total != null) totalRow(),
        ]),
        ...notes,
      ];
    }

    // Long table among other tables: the pdf package cannot repeat a table
    // header, so the rows go out in chunks that each carry the header.
    const chunk = 28;
    final chunks = <pw.Widget>[];
    for (var start = 0; start < t.rows.length; start += chunk) {
      final end = math.min(start + chunk, t.rows.length);
      chunks.add(
        tableOf([
          headerRow(),
          for (final r in t.rows.sublist(start, end)) dataRow(r),
          if (end == t.rows.length && t.total != null) totalRow(),
        ]),
      );
    }
    return [if (!first) pw.NewPage(), ...heading, ...chunks, ...notes];
  }

  // One long table (Tax Register, Internal Audit): MultiPage repeats its
  // header row at the top of every page after the first.
  final singleLongTable = tables.length == 1 && tables.first.rows.length > 12;
  pw.Widget pageHeader(pw.Context context) {
    if (!singleLongTable || context.pageNumber == 1) return pw.SizedBox();
    final t = tables.first;
    final size = t.columns.length <= 6
        ? 8.5
        : (t.columns.length <= 10 ? 7.5 : 6.3);
    return pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 4),
      child: pw.Table(
        border: pw.TableBorder.all(color: grid, width: 0.4),
        columnWidths: {
          for (var i = 0; i < t.columns.length; i++)
            i: pw.FlexColumnWidth(t.columns[i].width),
        },
        children: [
          pw.TableRow(
            decoration: pw.BoxDecoration(color: primaryColor),
            children: [
              for (final c in t.columns)
                cell(
                  c.label,
                  size: size,
                  bold: true,
                  right: c.numeric,
                  color: PdfColors.white,
                ),
            ],
          ),
        ],
      ),
    );
  }

  pdf.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      maxPages: 500,
      header: pageHeader,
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
              pw.SizedBox(height: 3),
              if (firmAddress.isNotEmpty)
                pw.Text(firmAddress, style: const pw.TextStyle(fontSize: 10)),
              if (gstNumber?.trim().isNotEmpty == true)
                pw.Text(
                  'GSTIN: $gstNumber',
                  style: const pw.TextStyle(fontSize: 10),
                ),
              pw.SizedBox(height: 6),
              pw.Divider(color: primaryColor, thickness: 1.5),
              pw.SizedBox(height: 6),
              pw.Text(
                '$reportTitle  $periodLabel',
                style: pw.TextStyle(font: fontBold, fontSize: 12),
              ),
            ],
          ),
        ),
        pw.SizedBox(height: 10),
        for (var i = 0; i < tables.length; i++)
          ...tableWidgets(
            tables[i],
            first: i == 0,
            last: i == tables.length - 1,
            repeatHeaderOnEveryPage: singleLongTable,
          ),
      ],
    ),
  );

  return pdf.save();
}

Future<void> openGstPdf({
  required BuildContext context,
  required String reportTitle,
  required String periodLabel,
  required List<GstTable> tables,
  required String fileName,
  Firm? firmDetails,
}) async {
  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (context) => const Center(child: CircularProgressIndicator()),
  );

  try {
    final bytes = await generateGstPdf(
      reportTitle: reportTitle,
      periodLabel: periodLabel,
      tables: tables,
      firmDetails: firmDetails,
    );

    if (context.mounted) {
      Navigator.of(context).pop();
      showDialog(
        context: context,
        builder: (context) => PdfViewerWidget(
          pdfBytes: bytes,
          title: '$reportTitle - $periodLabel',
          downloadFileName: fileName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_'),
        ),
      );
    }
  } catch (e) {
    debugPrint('Error generating GST PDF: $e');
    if (context.mounted) {
      Navigator.of(context).pop();
    }
  }
}
