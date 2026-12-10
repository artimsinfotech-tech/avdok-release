import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../../../Global/widgets/pdf_viewer.dart';
import '../../../../database/database.dart';
import '../../../../services/globals.dart';

/// One leave application row.
class LeaveReportEntry {
  final DateTime from;
  final DateTime upto;
  final String leaveType;
  final double days;

  /// 'Approved' | 'Pending' | 'Denied'
  final String status;
  final String remark;

  const LeaveReportEntry({
    required this.from,
    required this.upto,
    required this.leaveType,
    required this.days,
    required this.status,
    required this.remark,
  });
}

/// One leave type line of the FY balance table.
class LeaveReportBalance {
  final String leaveType;
  final double total;
  final double carryForward;
  final double used;
  final double pending;
  final double left;

  const LeaveReportBalance({
    required this.leaveType,
    required this.total,
    required this.carryForward,
    required this.used,
    required this.pending,
    required this.left,
  });
}

/// Totals for the selected period (shown as boxes at the top).
class LeaveReportSummary {
  final int applications;
  final double approvedDays;
  final double pendingDays;
  final double deniedDays;

  const LeaveReportSummary({
    required this.applications,
    required this.approvedDays,
    required this.pendingDays,
    required this.deniedDays,
  });
}

String _fmtDays(double d) =>
    d == d.roundToDouble() ? d.toInt().toString() : d.toStringAsFixed(1);

Future<Uint8List> generateLeaveReportPdf({
  required String employeeName,
  String? designationName,
  String? employeeCode,
  required String financialYear,
  required String monthLabel,
  required LeaveReportSummary summary,
  required List<LeaveReportBalance> balances,
  required List<LeaveReportEntry> entries,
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

  final primaryOrange = PdfColor.fromHex('#FF852F');
  final shade = PdfColor.fromHex('#FFF4EC');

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
    PdfColor? color,
    bool bold = false,
  }) {
    return pw.Expanded(
      flex: flex,
      child: pw.Text(
        text,
        textAlign: align ?? pw.TextAlign.center,
        style: pw.TextStyle(
          font: bold ? fontBold : null,
          fontSize: 8,
          color: color,
        ),
      ),
    );
  }

  pw.Widget summaryBox(String label, String value) {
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
              fontSize: 16,
              color: PdfColors.grey900,
            ),
          ),
          pw.SizedBox(height: 3),
          pw.Text(
            label,
            textAlign: pw.TextAlign.center,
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

  PdfColor statusColor(String status) {
    switch (status) {
      case 'Approved':
        return PdfColor.fromHex('#4CAF50');
      case 'Denied':
        return PdfColor.fromHex('#F44336');
      default:
        return PdfColor.fromHex('#FF9800');
    }
  }

  final titleBlock = pw.Column(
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
      pw.SizedBox(height: 12),
      pw.Divider(color: primaryOrange, thickness: 1.5),
      pw.SizedBox(height: 8),
      pw.Text(
        'LEAVE REPORT',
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
                'Employee: $employeeName',
                style: pw.TextStyle(font: fontBold, fontSize: 11),
              ),
              if (designationName != null)
                pw.Text(
                  'Designation: $designationName',
                  style: const pw.TextStyle(fontSize: 9),
                ),
              if (employeeCode != null && employeeCode.isNotEmpty)
                pw.Text(
                  'Employee Code: $employeeCode',
                  style: const pw.TextStyle(fontSize: 9),
                ),
            ],
          ),
          pw.Text(
            'FY: $financialYear   |   Month: $monthLabel',
            style: pw.TextStyle(font: fontBold, fontSize: 11),
          ),
        ],
      ),
      pw.SizedBox(height: 12),
      pw.Row(
        children: [
          pw.Expanded(
            child: summaryBox('Applications', '${summary.applications}'),
          ),
          pw.SizedBox(width: 6),
          pw.Expanded(
            child: summaryBox('Approved Days', _fmtDays(summary.approvedDays)),
          ),
          pw.SizedBox(width: 6),
          pw.Expanded(
            child: summaryBox('Pending Days', _fmtDays(summary.pendingDays)),
          ),
          pw.SizedBox(width: 6),
          pw.Expanded(
            child: summaryBox('Denied Days', _fmtDays(summary.deniedDays)),
          ),
        ],
      ),
      pw.SizedBox(height: 14),
    ],
  );

  final balanceTable = pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Text(
        'LEAVE BALANCE - FY $financialYear',
        style: pw.TextStyle(font: fontBold, fontSize: 10),
      ),
      pw.SizedBox(height: 6),
      pw.Container(
        padding: const pw.EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        decoration: pw.BoxDecoration(
          color: primaryOrange,
          borderRadius: pw.BorderRadius.circular(4),
        ),
        child: pw.Row(
          children: [
            headCell('Leave Type', 4, align: pw.TextAlign.left),
            headCell('Entitled', 2),
            headCell('Carry Fwd', 2),
            headCell('Used', 2),
            headCell('Pending', 2),
            headCell('Balance', 2),
          ],
        ),
      ),
      ...balances.map(
        (b) => pw.Container(
          padding: const pw.EdgeInsets.symmetric(vertical: 6, horizontal: 4),
          decoration: const pw.BoxDecoration(
            border: pw.Border(
              bottom: pw.BorderSide(color: PdfColors.grey300, width: 0.5),
            ),
          ),
          child: pw.Row(
            children: [
              bodyCell(b.leaveType, 4, align: pw.TextAlign.left),
              bodyCell(_fmtDays(b.total), 2),
              bodyCell(_fmtDays(b.carryForward), 2),
              bodyCell(_fmtDays(b.used), 2),
              bodyCell(_fmtDays(b.pending), 2),
              bodyCell(_fmtDays(b.left), 2, bold: true),
            ],
          ),
        ),
      ),
      pw.SizedBox(height: 16),
    ],
  );

  final entriesTitle = pw.Padding(
    padding: const pw.EdgeInsets.only(bottom: 6),
    child: pw.Text(
      'LEAVE APPLICATIONS',
      style: pw.TextStyle(font: fontBold, fontSize: 10),
    ),
  );

  final tableHeader = pw.Container(
    padding: const pw.EdgeInsets.symmetric(vertical: 6, horizontal: 4),
    decoration: pw.BoxDecoration(
      color: primaryOrange,
      borderRadius: pw.BorderRadius.circular(4),
    ),
    child: pw.Row(
      children: [
        headCell('From', 2, align: pw.TextAlign.left),
        headCell('To', 2),
        headCell('Leave Type', 3),
        headCell('Days', 1),
        headCell('Status', 2),
        headCell('Details / Remarks', 5),
      ],
    ),
  );

  pdf.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.all(32),
      theme: pw.ThemeData.withFont(base: fontNormal, bold: fontBold),
      // Continuation pages repeat the applications table header; page 1
      // draws it inline after the title / balance blocks.
      header: (context) =>
          context.pageNumber == 1 ? pw.SizedBox() : tableHeader,
      footer: (context) => pw.Column(
        children: [
          pw.Divider(),
          pw.Text(
            'Page ${context.pageNumber} of ${context.pagesCount}',
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey),
          ),
        ],
      ),
      build: (context) {
        return [
          titleBlock,
          if (balances.isNotEmpty) balanceTable,
          entriesTitle,
          tableHeader,
          if (entries.isEmpty)
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(vertical: 24),
              child: pw.Center(
                child: pw.Text(
                  'No leave applications found for the selected period',
                  style: const pw.TextStyle(
                    fontSize: 10,
                    color: PdfColors.grey,
                  ),
                ),
              ),
            ),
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
                    DateFormat('dd/MM/yyyy').format(e.from),
                    2,
                    align: pw.TextAlign.left,
                  ),
                  bodyCell(DateFormat('dd/MM/yyyy').format(e.upto), 2),
                  bodyCell(e.leaveType, 3),
                  bodyCell(_fmtDays(e.days), 1),
                  bodyCell(
                    e.status,
                    2,
                    color: statusColor(e.status),
                    bold: true,
                  ),
                  bodyCell(e.remark, 5),
                ],
              ),
            ),
          ),
        ];
      },
    ),
  );

  return pdf.save();
}

Future<void> openLeaveReportPdf({
  required BuildContext context,
  required String employeeName,
  String? designationName,
  String? employeeCode,
  required String financialYear,
  required String monthLabel,
  required LeaveReportSummary summary,
  required List<LeaveReportBalance> balances,
  required List<LeaveReportEntry> entries,
  Firm? firmDetails,
}) async {
  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (context) => const Center(child: CircularProgressIndicator()),
  );

  try {
    final bytes = await generateLeaveReportPdf(
      employeeName: employeeName,
      designationName: designationName,
      employeeCode: employeeCode,
      financialYear: financialYear,
      monthLabel: monthLabel,
      summary: summary,
      balances: balances,
      entries: entries,
      firmDetails: firmDetails,
    );

    if (context.mounted) {
      Navigator.of(context).pop();

      final fileName = 'Leave Report - $employeeName (FY $financialYear).pdf'
          .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');

      showDialog(
        context: context,
        builder: (context) => PdfViewerWidget(
          pdfBytes: bytes,
          title: 'Leave Report - $employeeName',
          downloadFileName: fileName,
        ),
      );
    }
  } catch (e) {
    debugPrint('Error generating leave report PDF: $e');
    if (context.mounted) {
      Navigator.of(context).pop();
    }
  }
}
