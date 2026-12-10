import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../../../Global/widgets/pdf_viewer.dart';
import '../../../../database/database.dart';
import '../../../../services/globals.dart';

/// One row in the attendance report (a single calendar day).
class AttendanceReportEntry {
  final DateTime date;
  final String status; // Present | Absent | Leave | Holiday | Weekly Off | Scheduled
  final String? checkIn; // "HH:mm"
  final String? checkOut; // "HH:mm"
  final String? remark; // holiday name / leave type name

  const AttendanceReportEntry({
    required this.date,
    required this.status,
    this.checkIn,
    this.checkOut,
    this.remark,
  });
}

/// Month summary shown at the top of the report.
class AttendanceReportSummary {
  final int present;
  final int absent;
  final int leave;
  final int holiday;
  final int weeklyOff;
  final int workingDays;

  const AttendanceReportSummary({
    required this.present,
    required this.absent,
    required this.leave,
    required this.holiday,
    required this.weeklyOff,
    required this.workingDays,
  });
}

/// Colors for the stat cards (match the on-screen report).
class AttendanceReportColors {
  final Color present;
  final Color absent;
  final Color leave;
  final Color holiday;
  final Color weeklyOff;
  final Color workingDays;

  const AttendanceReportColors({
    this.present = const Color(0xFF10B981),
    this.absent = const Color(0xFFEF4444),
    this.leave = const Color(0xFF3B82F6),
    this.holiday = const Color(0xFF8B5CF6),
    this.weeklyOff = const Color(0xFF6B7280),
    this.workingDays = const Color(0xFF6366F1),
  });
}

Future<Uint8List> generateAttendanceReportPdf({
  required String employeeName,
  String? designationName,
  String? employeeCode,
  required String periodLabel,
  required AttendanceReportSummary summary,
  required List<AttendanceReportEntry> entries,
  AttendanceReportColors colors = const AttendanceReportColors(),
  Firm? firmDetails,
}) async {
  final firmDb = firmDetails;
  final firmGlobal = Globals.firmDetails;
  final fontNormal = await PdfGoogleFonts.notoSansRegular();
  final fontBold = await PdfGoogleFonts.notoSansBold();

  final pdf = pw.Document();
  final primaryOrange = PdfColor.fromHex('#FF852F');

  // Build firm header - prefer database firm over global firm.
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
        'ATTENDANCE REPORT',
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
                  style: pw.TextStyle(fontSize: 9),
                ),
              if (employeeCode != null && employeeCode.isNotEmpty)
                pw.Text(
                  'Employee Code: $employeeCode',
                  style: pw.TextStyle(fontSize: 9),
                ),
            ],
          ),
          pw.Text(
            'Period: $periodLabel',
            style: pw.TextStyle(font: fontBold, fontSize: 11),
          ),
        ],
      ),
      pw.SizedBox(height: 12),
      // Summary stat boxes (styled like the table header).
      pw.Row(
        children: [
          pw.Expanded(
            child: _summaryBox(
              fontBold: fontBold,
              label: 'Present',
              value: '${summary.present}',
            ),
          ),
          pw.SizedBox(width: 6),
          pw.Expanded(
            child: _summaryBox(
              fontBold: fontBold,
              label: 'Absent',
              value: '${summary.absent}',
            ),
          ),
          pw.SizedBox(width: 6),
          pw.Expanded(
            child: _summaryBox(
              fontBold: fontBold,
              label: 'Leave',
              value: '${summary.leave}',
            ),
          ),
          pw.SizedBox(width: 6),
          pw.Expanded(
            child: _summaryBox(
              fontBold: fontBold,
              label: 'Holiday',
              value: '${summary.holiday}',
            ),
          ),
          pw.SizedBox(width: 6),
          pw.Expanded(
            child: _summaryBox(
              fontBold: fontBold,
              label: 'Weekly Off',
              value: '${summary.weeklyOff}',
            ),
          ),
          pw.SizedBox(width: 6),
          pw.Expanded(
            child: _summaryBox(
              fontBold: fontBold,
              label: 'Working Days',
              value: '${summary.workingDays}',
            ),
          ),
        ],
      ),
      pw.SizedBox(height: 12),
    ],
  );

  final tableHeader = pw.Container(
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
            'Day',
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
          flex: 2,
          child: pw.Text(
            'Check-in',
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(font: fontBold, fontSize: 9, color: PdfColors.white),
          ),
        ),
        pw.Expanded(
          flex: 2,
          child: pw.Text(
            'Check-out',
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(font: fontBold, fontSize: 9, color: PdfColors.white),
          ),
        ),
        pw.Expanded(
          flex: 3,
          child: pw.Text(
            'Remarks',
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(font: fontBold, fontSize: 9, color: PdfColors.white),
          ),
        ),
      ],
    ),
  );

  pdf.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.all(32),
      theme: pw.ThemeData.withFont(base: fontNormal, bold: fontBold),
      // The table column header repeats at the top of EVERY page
      // (including continuation pages). On page 1 it is suppressed here
      // because the build content below already places it right after
      // the title/employee/stats block.
      header: (context) => context.pageNumber == 1 ? pw.SizedBox() : tableHeader,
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
      // Title/employee/stats live at the TOP of the build content, so
      // they only appear on the first page. Continuation pages simply
      // continue the rows under the repeated table header.
      build: (context) {
        return [
          titleBlock,
          tableHeader,
          ...entries.map((entry) {
            final statusColor = _statusColor(entry.status, colors);
            return pw.Container(
              padding: const pw.EdgeInsets.symmetric(vertical: 6, horizontal: 4),
              decoration: pw.BoxDecoration(
                border: pw.Border(
                  bottom: pw.BorderSide(color: PdfColors.grey300, width: 0.5),
                ),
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
                      DateFormat('EEEE').format(entry.date),
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(fontSize: 8),
                    ),
                  ),
                  pw.Expanded(
                    flex: 2,
                    child: pw.Text(
                      entry.status,
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(
                        font: fontBold,
                        fontSize: 8,
                        color: statusColor,
                      ),
                    ),
                  ),
                  pw.Expanded(
                    flex: 2,
                    child: pw.Text(
                      entry.checkIn ?? '-',
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(fontSize: 8),
                    ),
                  ),
                  pw.Expanded(
                    flex: 2,
                    child: pw.Text(
                      entry.checkOut ?? '-',
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(fontSize: 8),
                    ),
                  ),
                  pw.Expanded(
                    flex: 3,
                    child: pw.Text(
                      entry.remark ?? '',
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(fontSize: 8),
                    ),
                  ),
                ],
              ),
            );
          }),
        ];
      },
    ),
  );

  return pdf.save();
}

pw.Widget _summaryBox({
  required pw.Font fontBold,
  required String label,
  required String value,
}) {
  return pw.Container(
    padding: const pw.EdgeInsets.symmetric(vertical: 8, horizontal: 6),
    decoration: pw.BoxDecoration(
      color: PdfColor.fromHex('#FFF4EC'),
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

PdfColor _statusColor(String status, AttendanceReportColors colors) {
  switch (status) {
    case 'Present':
      return PdfColor.fromInt(colors.present.toARGB32());
    case 'Absent':
      return PdfColor.fromInt(colors.absent.toARGB32());
    case 'Leave':
      return PdfColor.fromInt(colors.leave.toARGB32());
    case 'Holiday':
      return PdfColor.fromInt(colors.holiday.toARGB32());
    case 'Weekly Off':
      return PdfColor.fromInt(colors.weeklyOff.toARGB32());
    default:
      return PdfColors.grey400;
  }
}

Future<void> printAttendanceReportPdf({
  required String employeeName,
  String? designationName,
  String? employeeCode,
  required String periodLabel,
  required AttendanceReportSummary summary,
  required List<AttendanceReportEntry> entries,
  AttendanceReportColors colors = const AttendanceReportColors(),
  Firm? firmDetails,
}) async {
  final bytes = await generateAttendanceReportPdf(
    employeeName: employeeName,
    designationName: designationName,
    employeeCode: employeeCode,
    periodLabel: periodLabel,
    summary: summary,
    entries: entries,
    colors: colors,
    firmDetails: firmDetails,
  );
  await Printing.layoutPdf(
    onLayout: (format) async => bytes,
    name: 'attendance_report_$employeeName.pdf',
  );
}

Future<void> shareAttendanceReportPdf({
  required String employeeName,
  String? designationName,
  String? employeeCode,
  required String periodLabel,
  required AttendanceReportSummary summary,
  required List<AttendanceReportEntry> entries,
  AttendanceReportColors colors = const AttendanceReportColors(),
  Firm? firmDetails,
}) async {
  final bytes = await generateAttendanceReportPdf(
    employeeName: employeeName,
    designationName: designationName,
    employeeCode: employeeCode,
    periodLabel: periodLabel,
    summary: summary,
    entries: entries,
    colors: colors,
    firmDetails: firmDetails,
  );
  await Printing.sharePdf(
    bytes: bytes,
    filename: 'attendance_report_$employeeName.pdf',
  );
}

Future<void> openAttendanceReportPdf({
  required BuildContext context,
  required String employeeName,
  String? designationName,
  String? employeeCode,
  required String periodLabel,
  required AttendanceReportSummary summary,
  required List<AttendanceReportEntry> entries,
  AttendanceReportColors colors = const AttendanceReportColors(),
  Firm? firmDetails,
}) async {
  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (context) => const Center(child: CircularProgressIndicator()),
  );

  try {
    final bytes = await generateAttendanceReportPdf(
      employeeName: employeeName,
      designationName: designationName,
      employeeCode: employeeCode,
      periodLabel: periodLabel,
      summary: summary,
      entries: entries,
      colors: colors,
      firmDetails: firmDetails,
    );

    if (context.mounted) {
      Navigator.of(context).pop();

      final fileName = 'Attendance Report - $employeeName.pdf'
          .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');

      showDialog(
        context: context,
        builder: (context) => PdfViewerWidget(
          pdfBytes: bytes,
          title: 'Attendance Report - $employeeName',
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
