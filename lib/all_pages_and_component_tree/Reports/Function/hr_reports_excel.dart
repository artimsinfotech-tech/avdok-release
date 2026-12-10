import 'dart:typed_data';

import 'package:intl/intl.dart';

import 'generate_attendance_report_pdf.dart';
import 'generate_leave_report_pdf.dart';
import 'report_excel.dart';

Uint8List buildAttendanceReportXlsx({
  required String employeeName,
  String? employeeCode,
  String? designationName,
  required String periodLabel,
  required AttendanceReportSummary summary,
  required List<AttendanceReportEntry> entries,
  String firmName = '',
}) {
  final dayFormat = DateFormat('EEEE');
  return buildReportXlsx(
    title: 'Attendance Report',
    firmName: firmName,
    metadata: {
      'Employee': employeeName,
      'Employee Code': employeeCode,
      'Designation': designationName,
      'Month': periodLabel,
    },
    summary: {
      'Present': summary.present,
      'Absent': summary.absent,
      'Leave': summary.leave,
      'Holiday': summary.holiday,
      'Weekly Off': summary.weeklyOff,
      'Working Days': summary.workingDays,
    },
    tables: [
      ReportExcelTable(
        name: 'Daily Attendance',
        headers: const [
          'Date',
          'Day',
          'Status',
          'Check-in',
          'Check-out',
          'Remark',
        ],
        rows: [
          for (final entry in entries)
            [
              entry.date,
              dayFormat.format(entry.date),
              entry.status,
              entry.checkIn,
              entry.checkOut,
              entry.remark,
            ],
        ],
        columnWidths: const [18, 18, 18, 16, 16, 56],
      ),
    ],
  );
}

Uint8List buildLeaveReportXlsx({
  required String employeeName,
  String? employeeCode,
  String? designationName,
  required String financialYear,
  required String monthLabel,
  required LeaveReportSummary summary,
  required List<LeaveReportEntry> entries,
  required List<LeaveReportBalance> balances,
  String firmName = '',
}) => buildReportXlsx(
  title: 'Leave Report',
  firmName: firmName,
  metadata: {
    'Employee': employeeName,
    'Employee Code': employeeCode,
    'Designation': designationName,
    'Financial Year': financialYear,
    'Month': monthLabel,
  },
  summary: {
    'Applications': summary.applications,
    'Approved Days': summary.approvedDays,
    'Pending Days': summary.pendingDays,
    'Denied Days': summary.deniedDays,
  },
  tables: [
    ReportExcelTable(
      name: 'Leave Applications',
      headers: const ['From', 'Upto', 'Leave Type', 'Days', 'Status', 'Remark'],
      rows: [
        for (final entry in entries)
          [
            entry.from,
            entry.upto,
            entry.leaveType,
            entry.days,
            entry.status,
            entry.remark,
          ],
      ],
      columnWidths: const [18, 18, 28, 16, 18, 56],
    ),
    ReportExcelTable(
      name: 'FY Leave Balances',
      headers: const [
        'Leave Type',
        'Entitlement',
        'Carry Forward',
        'Used',
        'Pending',
        'Left',
      ],
      rows: [
        for (final balance in balances)
          [
            balance.leaveType,
            balance.total,
            balance.carryForward,
            balance.used,
            balance.pending,
            balance.left,
          ],
      ],
      columnWidths: const [28, 18, 18, 18, 18, 18],
      notes: const [
        'Balances cover the full financial year, not only the selected month.',
      ],
    ),
  ],
);
