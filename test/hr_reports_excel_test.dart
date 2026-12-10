import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Function/generate_attendance_report_pdf.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Function/generate_leave_report_pdf.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Function/hr_reports_excel.dart';
import 'package:avdok/services/xlsx_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

XlsxRow _row(XlsxTable table, String label) =>
    table.rows.singleWhere((row) => row.cell(0) == label);

List<XlsxRow> _dataRows(XlsxTable table, String firstHeader, int count) {
  final header = table.rows.indexOf(_row(table, firstHeader));
  return table.rows.skip(header + 1).take(count).toList();
}

XmlDocument _worksheet(Uint8List bytes, int number) {
  final archive = ZipDecoder().decodeBytes(bytes);
  final file = archive.findFile('xl/worksheets/sheet$number.xml')!;
  return XmlDocument.parse(utf8.decode(file.content));
}

XmlElement _cell(XmlDocument sheet, String ref) => sheet
    .findAllElements('c', namespace: '*')
    .singleWhere((cell) => cell.getAttribute('r') == ref);

void _expectNumber(XmlDocument sheet, String ref, num expected) {
  final cell = _cell(sheet, ref);
  expect(cell.getAttribute('t'), isNull, reason: '$ref must not be text');
  expect(
    num.parse(cell.findElements('v', namespace: '*').single.innerText),
    expected,
  );
}

const _emptyAttendance = AttendanceReportSummary(
  present: 0,
  absent: 0,
  leave: 0,
  holiday: 0,
  weeklyOff: 0,
  workingDays: 0,
);

const _emptyLeave = LeaveReportSummary(
  applications: 0,
  approvedDays: 0,
  pendingDays: 0,
  deniedDays: 0,
);

void main() {
  group('Attendance Excel', () {
    test('exports metadata, every daily status, numeric summary and dates', () {
      final dates = List.generate(6, (index) => DateTime(2026, 11, index + 2));
      final entries = [
        AttendanceReportEntry(
          date: dates[0],
          status: 'Present',
          checkIn: '09:15 AM',
          checkOut: '06:30 PM',
        ),
        AttendanceReportEntry(date: dates[1], status: 'Absent'),
        AttendanceReportEntry(
          date: dates[2],
          status: 'Leave',
          remark: 'অসুস্থতা',
        ),
        AttendanceReportEntry(
          date: dates[3],
          status: 'Holiday',
          remark: 'Festival & Rest <দিন>',
        ),
        AttendanceReportEntry(date: dates[4], status: 'Weekly Off'),
        AttendanceReportEntry(date: dates[5], status: 'Scheduled'),
      ];
      final bytes = buildAttendanceReportXlsx(
        firmName: 'বিচার & Co <আইন>',
        employeeName: 'অরুণ ঘোষ',
        employeeCode: '0007',
        designationName: '律師',
        periodLabel: 'November 2026',
        summary: const AttendanceReportSummary(
          present: 1,
          absent: 1,
          leave: 1,
          holiday: 1,
          weeklyOff: 1,
          workingDays: 4,
        ),
        entries: entries,
      );
      final table = decodeXlsx(bytes);
      final sheet = _worksheet(bytes, 1);

      expect(table.sheetName, 'Daily Attendance');
      expect(table.rows.first.cell(0), 'Attendance Report');
      expect(_row(table, 'বিচার & Co <আইন>').cell(0), 'বিচার & Co <আইন>');
      expect(_row(table, 'Employee').cell(1), 'অরুণ ঘোষ');
      expect(_row(table, 'Employee Code').cell(1), '0007');
      expect(_row(table, 'Designation').cell(1), '律師');
      expect(_row(table, 'Month').cell(1), 'November 2026');
      expect(_row(table, 'Summary').cell(1), 'Value');
      expect(_row(table, 'Date').cells, [
        'Date',
        'Day',
        'Status',
        'Check-in',
        'Check-out',
        'Remark',
      ]);
      for (final label in [
        'Present',
        'Absent',
        'Leave',
        'Holiday',
        'Weekly Off',
      ]) {
        final row = _row(table, label);
        expect(row.cell(1), '1');
        _expectNumber(sheet, 'B${row.number}', 1);
      }
      _expectNumber(sheet, 'B${_row(table, 'Working Days').number}', 4);
      expect(
        _cell(
          sheet,
          'B${_row(table, 'Employee Code').number}',
        ).getAttribute('t'),
        'inlineStr',
      );

      final rows = _dataRows(table, 'Date', entries.length);
      expect(
        rows.map((row) => row.cell(2)),
        entries.map((entry) => entry.status),
      );
      expect(rows.first.cell(1), 'Monday');
      expect(rows.first.cell(3), '09:15 AM');
      expect(rows.first.cell(4), '06:30 PM');
      expect(rows[1].cell(3), isEmpty);
      expect(rows[1].cell(4), isEmpty);
      expect(rows[2].cell(5), 'অসুস্থতা');
      expect(rows[3].cell(5), 'Festival & Rest <দিন>');
      for (var index = 0; index < rows.length; index++) {
        final row = rows[index];
        final serial = num.parse(row.cell(0));
        expect(
          xlsxSerialToDate(serial, date1904: table.date1904),
          dates[index],
        );
        _expectNumber(sheet, 'A${row.number}', serial);
        expect(
          _cell(sheet, 'A${row.number}').getAttribute('s'),
          XlsxStyle.date.xfId.toString(),
        );
      }
      expect(rows, hasLength(6));
      expect(table.rows.last.number, rows.last.number);
    });

    test('exports headers and zero summary for no attendance entries', () {
      final bytes = buildAttendanceReportXlsx(
        employeeName: '',
        periodLabel: 'February 2024',
        summary: _emptyAttendance,
        entries: const [],
      );
      final table = decodeXlsx(bytes);
      final sheet = _worksheet(bytes, 1);

      expect(table.sheetName, 'Daily Attendance');
      expect(_row(table, 'Month').cell(1), 'February 2024');
      expect(_row(table, 'Employee Code').cell(1), isEmpty);
      expect(_row(table, 'Designation').cell(1), isEmpty);
      expect(_row(table, 'Date').cell(5), 'Remark');
      expect(_row(table, 'No entries for this period.').cell(0), isNotEmpty);
      for (final label in [
        'Present',
        'Absent',
        'Leave',
        'Holiday',
        'Weekly Off',
        'Working Days',
      ]) {
        _expectNumber(sheet, 'B${_row(table, label).number}', 0);
      }
      expect(table.rows.expand((row) => row.cells), isNot(contains('null')));
    });
  });

  group('Leave Excel', () {
    test('exports period applications and separate numeric FY balances', () {
      final entries = [
        LeaveReportEntry(
          from: DateTime(2026, 11, 2),
          upto: DateTime(2026, 11, 3),
          leaveType: 'Casual',
          days: 1.5,
          status: 'Approved',
          remark: 'Personal & family',
        ),
        LeaveReportEntry(
          from: DateTime(2026, 11, 7),
          upto: DateTime(2026, 11, 7),
          leaveType: 'অসুস্থতা',
          days: 0.5,
          status: 'Pending',
          remark: '',
        ),
        LeaveReportEntry(
          from: DateTime(2026, 11, 30),
          upto: DateTime(2026, 12, 1),
          leaveType: 'Casual',
          days: 0.25,
          status: 'Denied',
          remark: 'Travel (Denied: <Not available>)',
        ),
      ];
      const balances = [
        LeaveReportBalance(
          leaveType: 'Casual',
          total: 12.5,
          carryForward: 1.25,
          used: 3.75,
          pending: 0.5,
          left: 10,
        ),
        LeaveReportBalance(
          leaveType: 'অসুস্থতা',
          total: 5.5,
          carryForward: 0,
          used: 0,
          pending: 0.5,
          left: 5.5,
        ),
      ];
      final bytes = buildLeaveReportXlsx(
        firmName: 'আইন & Justice',
        employeeName: '李明',
        employeeCode: '0008',
        designationName: 'আইনজীবী',
        financialYear: '2026-27',
        monthLabel: 'November 2026',
        summary: const LeaveReportSummary(
          applications: 3,
          approvedDays: 1.5,
          pendingDays: 0.5,
          deniedDays: 0.25,
        ),
        entries: entries,
        balances: balances,
      );
      final applications = decodeXlsx(bytes, sheetName: 'Leave Applications');
      final fyBalances = decodeXlsx(bytes, sheetName: 'FY Leave Balances');
      final applicationSheet = _worksheet(bytes, 1);
      final balanceSheet = _worksheet(bytes, 2);

      expect(applications.sheetName, 'Leave Applications');
      expect(fyBalances.sheetName, 'FY Leave Balances');
      for (final table in [applications, fyBalances]) {
        expect(table.rows.first.cell(0), 'Leave Report');
        expect(_row(table, 'আইন & Justice').cell(0), 'আইন & Justice');
        expect(_row(table, 'Employee').cell(1), '李明');
        expect(_row(table, 'Employee Code').cell(1), '0008');
        expect(_row(table, 'Designation').cell(1), 'আইনজীবী');
        expect(_row(table, 'Financial Year').cell(1), '2026-27');
        expect(_row(table, 'Month').cell(1), 'November 2026');
        expect(_row(table, 'Applications').cell(1), '3');
        expect(_row(table, 'Approved Days').cell(1), '1.5');
        expect(_row(table, 'Pending Days').cell(1), '0.5');
        expect(_row(table, 'Denied Days').cell(1), '0.25');
      }
      for (final (label, value) in [
        ('Applications', 3),
        ('Approved Days', 1.5),
        ('Pending Days', 0.5),
        ('Denied Days', 0.25),
      ]) {
        _expectNumber(
          applicationSheet,
          'B${_row(applications, label).number}',
          value,
        );
        _expectNumber(
          balanceSheet,
          'B${_row(fyBalances, label).number}',
          value,
        );
      }
      expect(_row(applications, 'From').cells, [
        'From',
        'Upto',
        'Leave Type',
        'Days',
        'Status',
        'Remark',
      ]);
      final rows = _dataRows(applications, 'From', entries.length);
      for (var index = 0; index < rows.length; index++) {
        final row = rows[index];
        final entry = entries[index];
        for (final (column, date) in [('A', entry.from), ('B', entry.upto)]) {
          final cell = _cell(applicationSheet, '$column${row.number}');
          expect(cell.getAttribute('s'), XlsxStyle.date.xfId.toString());
          final serial = num.parse(
            cell.findElements('v', namespace: '*').single.innerText,
          );
          expect(xlsxSerialToDate(serial), date);
          _expectNumber(applicationSheet, '$column${row.number}', serial);
        }
        expect(row.cell(2), entry.leaveType);
        expect(row.cell(4), entry.status);
        expect(row.cell(5), entry.remark);
        _expectNumber(applicationSheet, 'D${row.number}', entry.days);
      }
      expect(_row(fyBalances, 'Leave Type').cells, [
        'Leave Type',
        'Entitlement',
        'Carry Forward',
        'Used',
        'Pending',
        'Left',
      ]);
      final balanceRows = _dataRows(fyBalances, 'Leave Type', balances.length);
      for (var index = 0; index < balanceRows.length; index++) {
        final row = balanceRows[index];
        final balance = balances[index];
        expect(row.cell(0), balance.leaveType);
        for (final (column, value) in [
          ('B', balance.total),
          ('C', balance.carryForward),
          ('D', balance.used),
          ('E', balance.pending),
          ('F', balance.left),
        ]) {
          _expectNumber(balanceSheet, '$column${row.number}', value);
        }
      }
      expect(balanceRows.first.cell(3), '3.75');
    });

    test('exports empty applications and balances without null text', () {
      final bytes = buildLeaveReportXlsx(
        employeeName: 'Employee',
        financialYear: '2025-26',
        monthLabel: 'All Months',
        summary: _emptyLeave,
        entries: const [],
        balances: const [],
      );
      for (final (number, name, header) in [
        (1, 'Leave Applications', 'From'),
        (2, 'FY Leave Balances', 'Leave Type'),
      ]) {
        final table = decodeXlsx(bytes, sheetName: name);
        final sheet = _worksheet(bytes, number);
        expect(table.sheetName, name);
        expect(_row(table, 'Month').cell(1), 'All Months');
        expect(_row(table, 'Employee Code').cell(1), isEmpty);
        expect(_row(table, 'Designation').cell(1), isEmpty);
        expect(_row(table, header).cells, hasLength(6));
        expect(_row(table, 'No entries for this period.').cell(0), isNotEmpty);
        for (final label in [
          'Applications',
          'Approved Days',
          'Pending Days',
          'Denied Days',
        ]) {
          _expectNumber(sheet, 'B${_row(table, label).number}', 0);
        }
        expect(table.rows.expand((row) => row.cells), isNot(contains('null')));
      }
    });

    test(
      'keeps full FY balances when the selected month has no applications',
      () {
        final bytes = buildLeaveReportXlsx(
          employeeName: 'José',
          financialYear: '2026-27',
          monthLabel: 'April 2026',
          summary: _emptyLeave,
          entries: const [],
          balances: const [
            LeaveReportBalance(
              leaveType: '休暇',
              total: 9.5,
              carryForward: 2.25,
              used: 4.5,
              pending: 0.75,
              left: 7.25,
            ),
          ],
        );
        final applications = decodeXlsx(bytes, sheetName: 'Leave Applications');
        final balances = decodeXlsx(bytes, sheetName: 'FY Leave Balances');
        final row = _dataRows(balances, 'Leave Type', 1).single;

        expect(
          _row(applications, 'No entries for this period.').cell(0),
          isNotEmpty,
        );
        expect(row.cells, ['休暇', '9.5', '2.25', '4.5', '0.75', '7.25']);
        expect(_row(balances, 'Approved Days').cell(1), '0');
        expect(_row(balances, 'Month').cell(1), 'April 2026');
      },
    );
  });
}
