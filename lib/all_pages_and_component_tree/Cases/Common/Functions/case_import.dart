import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:uuid/uuid.dart';

import '../../../../Global/Constants/states.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../database/sync_to_drift_and_subscribe.dart'
    show SyncOnDemand;
import '../../../../services/globals.dart';
import '../../../../services/xlsx_service.dart';
import 'package:avdok/services/subscription_guard.dart';

/// Bulk case import, from the Excel format users fill in or from an eCourts
/// "My Cases" export. Both are read into [CaseImportRow]s, then turned into
/// `cases` rows linked to the firm's clients and advocates by name —
/// creating the ones that don't exist yet — plus their hearings.

/// Most cases one file may hold; the format's dropdowns cover as many rows.
const caseImportMaxRows = 1000;

const _casesSheet = 'Cases';

/// A problem with the uploaded file as a whole (not an .xlsx, not the case
/// format, too many rows…). [message] is written for the user.
class CaseImportException implements Exception {
  final String message;

  const CaseImportException(this.message);

  @override
  String toString() => message;
}

/// Why one row of the file isn't imported. [rowNumber] is the Excel row, or
/// the case's position in an eCourts export.
class CaseImportIssue {
  final int rowNumber;
  final List<String> messages;

  const CaseImportIssue(this.rowNumber, this.messages);
}

/// A hearing added to `hearing_date` with its case. [date] is a local
/// calendar day; [upcoming] ones are scheduled like the Calendar's. The
/// [summary] says what happened, or what an upcoming hearing is listed for.
class CaseImportHearing {
  final DateTime date;
  final String? mode;
  final String summary;
  final bool upcoming;

  const CaseImportHearing(
    this.date, {
    this.mode,
    this.summary = '',
    this.upcoming = false,
  });
}

/// One valid case: every value trimmed and normalized to what the Add Case
/// form would have saved, keyed by `cases` column (plus `client_type`).
class CaseImportRow {
  final int rowNumber;
  final Map<String, String> values;
  final DateTime? filingDate;
  final DateTime? decisionDate;
  final List<CaseImportHearing> hearings;

  const CaseImportRow(
    this.rowNumber,
    this.values, {
    this.filingDate,
    this.decisionDate,
    this.hearings = const [],
  });

  String? operator [](String key) => values[key];

  /// The firm represents this side: its party is the firm's client and its
  /// advocate one of the firm's advocates.
  bool get representsApplicant => values['court_proceeding'] == 'Applicant';

  String get _side => representsApplicant ? 'applicant' : 'respondent';

  String? get clientName => values['${_side}_name'];
  String? get clientAddress => values['${_side}_address'];
  String? get clientContact => values['${_side}_contact_number'];
  String? get advocateName => values['${_side}_advocate_name'];

  /// Short name for the case in logs: its number, CNR, diary no or parties.
  String get label =>
      values['case_number'] ??
      values['cnr_number'] ??
      (values['diary_no'] != null ? 'Diary ${values['diary_no']}' : null) ??
      [
        values['applicant_name'],
        values['respondent_name'],
      ].nonNulls.join(' vs ');
}

class ParsedCaseImport {
  final List<CaseImportRow> rows;

  /// Rows that failed validation.
  final List<CaseImportIssue> errors;

  const ParsedCaseImport(this.rows, this.errors);
}

/// A client or advocate the import adds because none of the firm's existing
/// ones has the same name. Rows naming the same new party share one record.
class CaseImportNewRecord {
  final String id = const Uuid().v4();
  final String name;
  String? contact;
  String? address;
  bool organization = false;

  /// Excel rows that refer to it.
  final List<int> rowNumbers = [];

  CaseImportNewRecord(this.name);
}

class _PlannedCase {
  final String id = const Uuid().v4();
  final CaseImportRow row;
  final String? clientId;
  final String? advocateId;

  _PlannedCase(this.row, {this.clientId, this.advocateId});
}

/// What importing a parsed file will do, worked out by [planCaseImport].
class CaseImportPlan {
  final String firmId;
  final List<_PlannedCase> _cases;

  /// Rows that won't be imported because something in them is wrong.
  final List<CaseImportIssue> errors;

  /// Rows left out because the case is already in Avdok.
  final List<CaseImportIssue> skipped;

  final List<CaseImportNewRecord> newClients;
  final List<CaseImportNewRecord> newAdvocates;

  /// How many existing clients / advocates the rows were linked to.
  final int matchedClients;
  final int matchedAdvocates;

  /// Reasons the import can't run at all (permissions, plan limits).
  final List<String> blockers;

  const CaseImportPlan._({
    required this.firmId,
    required List<_PlannedCase> cases,
    required this.errors,
    required this.skipped,
    required this.newClients,
    required this.newAdvocates,
    required this.matchedClients,
    required this.matchedAdvocates,
    required this.blockers,
  }) : _cases = cases;

  int get caseCount => _cases.length;

  /// How many past / upcoming hearings come with the cases.
  int get pastHearingCount => _hearings.where((h) => !h.upcoming).length;
  int get upcomingHearingCount => _hearings.where((h) => h.upcoming).length;

  Iterable<CaseImportHearing> get _hearings =>
      _cases.expand((c) => c.row.hearings);

  bool get canImport => _cases.isNotEmpty && blockers.isEmpty;

  /// "12 cases imported, 9 hearings added, 3 new clients added".
  String get summary => [
    '${_count(caseCount, 'case')} imported',
    if (_hearings.isNotEmpty) '${_count(_hearings.length, 'hearing')} added',
    if (newClients.isNotEmpty)
      '${_count(newClients.length, 'new client')} added',
    if (newAdvocates.isNotEmpty)
      '${_count(newAdvocates.length, 'new advocate')} added as employees',
  ].join(', ');
}

// ─── Columns ──────────────────────────────────────────────────────────────

class _Column {
  final String key;
  final String header;
  final String help;
  final String example;
  final double width;
  final bool required;
  final List<String>? options;

  /// Other header spellings accepted on upload.
  final List<String> aliases;

  const _Column(
    this.key,
    this.header, {
    this.help = '',
    this.example = '',
    this.width = 20,
    this.required = false,
    this.options,
    this.aliases = const [],
  });
}

const _courts = [
  'Supreme Court',
  'High Court',
  'Tribunal Court',
  'District Court',
];
const _proceedings = ['Applicant', 'Respondent'];
const _clientTypes = ['Individual', 'Organization'];
const _statuses = ['Ongoing', 'Closed'];
const _verdicts = ['Won', 'Lost', 'Withdrawn'];
const _hearingModes = ['Virtual', 'Onsite'];

/// The format's columns, in the order of the Add Case form.
const _columns = <_Column>[
  _Column(
    'court',
    'Court',
    required: true,
    options: _courts,
    width: 18,
    example: 'District Court',
    help: 'Supreme Court, High Court, Tribunal Court or District Court.',
  ),
  _Column(
    'high_court',
    'High Court',
    width: 26,
    example: 'Calcutta High Court',
    help: 'Required when Court is High Court.',
  ),
  _Column(
    'bench',
    'Bench',
    width: 24,
    example: 'Jalpaiguri Circuit Bench',
    help: 'High Court or tribunal bench, if any.',
  ),
  _Column(
    'tribunal',
    'Tribunal',
    width: 26,
    example: 'Debts Recovery Tribunal',
    help: 'Required when Court is Tribunal Court.',
  ),
  _Column(
    'tribunal_location',
    'Tribunal Location',
    width: 34,
    example: 'Mumbai (DRT 1)',
    aliases: ['DRT Location', 'DRAT Location', 'Location'],
    help: 'DRT / DRAT location, e.g. Mumbai (DRT 1). Tribunal Court only.',
  ),
  _Column(
    'sub_bench',
    'Sub Bench',
    width: 16,
    help: 'Tribunal sub bench, if any.',
  ),
  _Column(
    'state',
    'State',
    width: 22,
    example: 'West Bengal',
    help: 'Required when Court is District Court. Pick it from the list.',
  ),
  _Column(
    'district',
    'District',
    width: 18,
    example: 'Darjeeling',
    help: 'Required when Court is District Court.',
  ),
  _Column(
    'court_complex',
    'Court Complex',
    width: 26,
    example: 'Siliguri Court Complex',
    help: 'District Court only.',
  ),
  _Column(
    'court_number',
    'Court Number',
    width: 15,
    example: '4',
    help: 'District Court only.',
  ),
  _Column(
    'case_type',
    'Case Type',
    width: 24,
    example: 'Title Suit',
    help: 'As written on the case record.',
  ),
  _Column(
    'case_number',
    'Case Number',
    width: 16,
    example: '123/2024',
    aliases: ['case no'],
  ),
  _Column(
    'diary_no',
    'Diary No',
    width: 12,
    example: '45678',
    aliases: ['diary number'],
  ),
  _Column(
    'case_filling_date',
    'Case Filing Date (DD/MM/YYYY)',
    width: 31,
    example: '15/01/2024',
    help: 'Date as DD/MM/YYYY.',
    aliases: ['filing date', 'case filling date', 'date of filing'],
  ),
  _Column(
    'cnr_number',
    'CNR Number',
    width: 20,
    example: 'WBDJ010012342024',
    help: '16 letters and digits.',
    aliases: ['cnr', 'cnr no'],
  ),
  _Column('judge', 'Judge', width: 22, example: 'A. K. Sen'),
  _Column(
    'police_station',
    'Police Station',
    width: 18,
    example: 'Siliguri PS',
  ),
  _Column(
    'fir_number',
    'FIR Number',
    width: 14,
    example: '210/2024',
    aliases: ['fir no'],
  ),
  _Column('under_section', 'Under Section', width: 16, example: 'IPC 420'),
  _Column(
    'investigation_officer',
    'Investigation Officer',
    width: 23,
    example: 'SI R. Das',
  ),
  _Column(
    'investigation_officer_contact_number',
    'Officer Contact Number',
    width: 24,
    example: '9876543210',
    help: '10-digit mobile number.',
    aliases: ['investigation officer contact number'],
  ),
  _Column(
    'court_proceeding',
    'Court Proceeding',
    required: true,
    options: _proceedings,
    width: 20,
    example: 'Applicant',
    help:
        "The side your firm represents. That side's name is your client and "
        "its advocate is your firm's advocate; the other side is saved as "
        'written.',
  ),
  _Column(
    'client_type',
    'Client Type',
    options: _clientTypes,
    width: 15,
    example: 'Individual',
    help:
        'Whether your client is a person or an organization. Only used when '
        'a new client is added. Blank means Individual.',
  ),
  _Column(
    'applicant_name',
    'Applicant Name',
    width: 26,
    example: 'Rahul Sharma',
    help:
        'When Court Proceeding is Applicant this is your client: matched with '
        'your clients, or added as a new client. Otherwise saved on the case.',
  ),
  _Column(
    'applicant_address',
    'Applicant Address',
    width: 30,
    example: 'Hill Cart Road, Siliguri',
    help: 'Saved on a new client, or on the case for the other side.',
  ),
  _Column(
    'applicant_contact_number',
    'Applicant Contact Number',
    width: 26,
    example: '9876543210',
    help:
        '10-digit mobile number. Saved on a new client, or on the case for '
        'the other side.',
  ),
  _Column(
    'applicant_advocate_name',
    'Applicant Advocate Name',
    width: 26,
    example: 'Priya Das',
    help:
        "When Court Proceeding is Applicant this is your firm's advocate: "
        'matched with your advocates, or added as a new employee. Otherwise '
        'saved on the case.',
  ),
  _Column(
    'respondent_name',
    'Respondent Name',
    width: 26,
    example: 'State of West Bengal',
    help:
        'When Court Proceeding is Respondent this is your client: matched '
        'with your clients, or added as a new client. Otherwise saved on the '
        'case.',
  ),
  _Column(
    'respondent_address',
    'Respondent Address',
    width: 30,
    help: 'Saved on a new client, or on the case for the other side.',
  ),
  _Column(
    'respondent_contact_number',
    'Respondent Contact Number',
    width: 27,
    help:
        '10-digit mobile number. Saved on a new client, or on the case for '
        'the other side.',
  ),
  _Column(
    'respondent_advocate_name',
    'Respondent Advocate Name',
    width: 27,
    example: 'Amit Roy',
    help:
        "When Court Proceeding is Respondent this is your firm's advocate: "
        'matched with your advocates, or added as a new employee. Otherwise '
        'saved on the case.',
  ),
  _Column(
    'case_status',
    'Case Status',
    options: _statuses,
    width: 14,
    example: 'Ongoing',
    help: 'Ongoing or Closed. Blank means Ongoing.',
  ),
  _Column(
    'decision_date',
    'Decision Date (DD/MM/YYYY)',
    width: 28,
    help: 'Required when Case Status is Closed. Date as DD/MM/YYYY.',
    aliases: ['date of decision'],
  ),
  _Column(
    'verdict',
    'Verdict',
    options: _verdicts,
    width: 13,
    help: 'Won, Lost or Withdrawn. Required when Case Status is Closed.',
  ),
  _Column(
    'last_hearing_date',
    'Last Hearing Date (DD/MM/YYYY)',
    width: 32,
    example: '10/09/2024',
    help:
        'Date of the latest hearing, as DD/MM/YYYY. Not after today, not '
        'before the filing date, and not after the decision date.',
    aliases: ['hearing date', 'last hearing', 'last date of hearing'],
  ),
  _Column(
    'last_hearing_mode',
    'Last Hearing Mode',
    options: _hearingModes,
    width: 19,
    example: 'Onsite',
    help:
        'Virtual or Onsite (optional). Saved only when Last Hearing Date is '
        'filled.',
    aliases: ['hearing mode', 'mode of hearing'],
  ),
  _Column(
    'last_hearing_summary',
    'Last Hearing Summary',
    width: 40,
    example: 'Arguments heard, next date for evidence.',
    help:
        'What happened at the last hearing (optional). Saved only when '
        'Last Hearing Date is filled.',
    aliases: ['hearing summary', 'summary'],
  ),
  _Column(
    'next_hearing_date',
    'Next Hearing Date (DD/MM/YYYY)',
    width: 32,
    example: '15/11/2024',
    help:
        'Date of the upcoming hearing, as DD/MM/YYYY. Today or later and '
        'after the last hearing. Not for closed cases.',
    aliases: ['next date', 'next hearing', 'next date of hearing'],
  ),
  _Column(
    'next_hearing_mode',
    'Next Hearing Mode',
    options: _hearingModes,
    width: 19,
    example: 'Virtual',
    help:
        'Virtual or Onsite (optional). Saved only when Next Hearing Date is '
        'filled.',
  ),
];

const _instructionNotes = [
  'Fill in one case per row on the Cases sheet, starting from row 2. Keep '
      'the header row as it is.',
  'Highlighted columns marked * are required. Some others are required '
      'only for a particular court or status, as listed below.',
  'Type dates as DD/MM/YYYY, for example 25/01/2024.',
  "Court Proceeding is the side your firm represents. That side's name is "
      "your client and its advocate is your firm's advocate.",
  'Clients and advocates are matched with your existing ones by name, '
      'ignoring capitals, spacing, titles (Adv., Mr., Dr., Shri...) and word '
      'order.',
  'A client with no match is added as a new client. An advocate with no '
      'match is added as a new employee; you choose their designation before '
      'importing.',
  "The other side's name, address, contact number and advocate are saved "
      'on the case as written.',
  'Last Hearing Date adds the latest hearing, with its mode and summary. '
      'Next Hearing Date schedules the upcoming one. Both show in the '
      'Calendar.',
  'Up to $caseImportMaxRows cases per file. Cases already in Avdok (same '
      'CNR number, or same court and case number) are skipped.',
];

/// The blank Excel format: a Cases sheet with a column per case detail
/// (required ones highlighted, fixed values as dropdowns, a hint on every
/// cell), an Instructions sheet, and a hidden Lists sheet behind the State
/// dropdown.
Uint8List buildCaseImportTemplate() => _buildWorkbook();

/// The same workbook as the format, holding only the rows of [source] that
/// failed ([errors]), with a last "Why it wasn't imported" column, so they
/// can be corrected and uploaded again. The extra column is ignored on
/// upload.
Uint8List buildCaseImportErrorFile(
  Uint8List source,
  List<CaseImportIssue> errors,
) {
  final table = decodeXlsx(source, sheetName: _casesSheet);
  final header = _findHeader(table);
  if (header == null) throw const CaseImportException('Header row not found');

  final byNumber = {for (final row in table.rows) row.number: row};
  final dataRows = <List<XlsxCell>>[];
  for (final issue in errors) {
    final row = byNumber[issue.rowNumber];
    if (row == null) continue;
    final keyColumn = {
      for (final entry in header.keys.entries) entry.value: entry.key,
    };
    dataRows.add([
      for (final column in _columns)
        _errorFileCell(
          column,
          row.cell(keyColumn[column.key] ?? -1).trim(),
          table,
        ),
      XlsxCell(
        'Row ${issue.rowNumber}: ${issue.messages.join('; ')}',
        XlsxStyle.wrapped,
      ),
    ]);
  }
  return _buildWorkbook(errorRows: dataRows);
}

/// A value copied from the uploaded file. Dates go back as DD/MM/YYYY text so
/// they read the same whatever date system the original workbook used.
XlsxCell _errorFileCell(_Column column, String value, XlsxTable table) {
  if (value.isNotEmpty && column.header.contains('(DD/MM/YYYY)')) {
    final date = _parseDate(value, date1904: table.date1904);
    if (date != null) {
      String two(int n) => n.toString().padLeft(2, '0');
      return XlsxCell('${two(date.day)}/${two(date.month)}/${date.year}');
    }
  }
  return XlsxCell(value);
}

Uint8List _buildWorkbook({List<List<XlsxCell>>? errorRows}) {
  const lastRow = caseImportMaxRows + 1;
  final withErrors = errorRows != null;
  return encodeXlsx([
    XlsxSheet(
      name: _casesSheet,
      columnWidths: [
        for (final column in _columns) column.width,
        if (withErrors) 60,
      ],
      freezeTopRow: true,
      rows: [
        [
          for (final column in _columns)
            column.required
                ? XlsxCell('${column.header} *', XlsxStyle.requiredHeader)
                : XlsxCell(column.header, XlsxStyle.header),
          if (withErrors)
            const XlsxCell(
              "Why it wasn't imported (fix, then ignore this column)",
              XlsxStyle.headerAccent,
            ),
        ],
        ...?errorRows,
      ],
      validations: [
        for (var i = 0; i < _columns.length; i++)
          if (_columns[i].options != null ||
              _columns[i].key == 'state' ||
              _columns[i].help.isNotEmpty)
            XlsxValidation(
              column: i,
              firstRow: 2,
              lastRow: lastRow,
              options: _columns[i].options,
              source: _columns[i].key == 'state'
                  ? 'Lists!\$A\$2:\$A\$${indianStates.length + 1}'
                  : null,
              prompt: _columns[i].help.isEmpty ? null : _columns[i].help,
            ),
      ],
    ),
    XlsxSheet(
      name: 'Instructions',
      columnWidths: const [30, 10, 70, 26],
      rows: [
        [const XlsxCell('How to fill in the Cases sheet', XlsxStyle.title)],
        for (final note in _instructionNotes) [XlsxCell('•  $note')],
        const [],
        [
          for (final title in const [
            'Column',
            'Required',
            'What to enter',
            'Example',
          ])
            XlsxCell(title, XlsxStyle.header),
        ],
        for (final column in _columns)
          [
            XlsxCell(column.header, XlsxStyle.wrapped),
            XlsxCell(column.required ? 'Yes' : '', XlsxStyle.wrapped),
            XlsxCell(column.help, XlsxStyle.wrapped),
            XlsxCell(column.example, XlsxStyle.wrapped),
          ],
      ],
    ),
    XlsxSheet(
      name: 'Lists',
      hidden: true,
      rows: [
        [const XlsxCell('State', XlsxStyle.header)],
        for (final state in indianStates) [XlsxCell(state)],
      ],
    ),
  ]);
}

// ─── Reading the file ─────────────────────────────────────────────────────

/// The header row of [table] and which column holds what, or null when the
/// required columns aren't all there.
({XlsxRow row, Map<int, String> keys})? _findHeader(XlsxTable table) {
  final requiredKeys = {
    for (final column in _columns)
      if (column.required) column.key,
  };
  for (final row in table.rows.take(10)) {
    final keys = <int, String>{};
    for (var i = 0; i < row.cells.length; i++) {
      final key = _columnByHeader[_headerKey(row.cells[i])];
      if (key != null && !keys.containsValue(key)) keys[i] = key;
    }
    if (requiredKeys.every(keys.containsValue)) return (row: row, keys: keys);
  }
  return null;
}

/// Reads a filled-in format and validates every row. Throws a
/// [CaseImportException] when the file as a whole can't be used.
ParsedCaseImport parseCaseImportFile(Uint8List bytes) {
  final XlsxTable table;
  try {
    table = decodeXlsx(bytes, sheetName: _casesSheet);
  } on FormatException {
    throw const CaseImportException(
      "This file can't be opened as an Excel workbook. Upload the .xlsx "
      "file made from the downloaded format (older .xls files aren't "
      'supported).',
    );
  }

  // The header is the first row naming the required columns: row 1 in the
  // format, but tolerate a title or blank rows above it.
  final header = _findHeader(table);
  final headerRow = header?.row;
  final columnKeys = header?.keys ?? <int, String>{};
  if (headerRow == null) {
    final names = [
      for (final column in _columns)
        if (column.required) column.header,
    ].join(' and ');
    throw CaseImportException(
      "This file isn't in the case import format: the $names columns are "
      'missing. Download the Excel format and fill in your cases there.',
    );
  }

  final headerNumber = headerRow.number;
  final dataRows = table.rows
      .where(
        (row) =>
            row.number > headerNumber &&
            columnKeys.keys.any((i) => row.cell(i).trim().isNotEmpty),
      )
      .toList();
  if (dataRows.isEmpty) {
    throw const CaseImportException(
      'No cases found. Add one case per row below the header row.',
    );
  }
  if (dataRows.length > caseImportMaxRows) {
    throw CaseImportException(
      'This file has ${dataRows.length} cases. Import up to '
      '$caseImportMaxRows at a time by splitting it into smaller files.',
    );
  }

  final rows = <CaseImportRow>[];
  final errors = <CaseImportIssue>[];
  for (final source in dataRows) {
    final result = _readRow(source, columnKeys, date1904: table.date1904);
    if (result.row != null) {
      rows.add(result.row!);
    } else {
      errors.add(CaseImportIssue(source.number, result.errors));
    }
  }
  return ParsedCaseImport(rows, errors);
}

({CaseImportRow? row, List<String> errors}) _readRow(
  XlsxRow source,
  Map<int, String> columnKeys, {
  required bool date1904,
}) {
  final raw = {
    for (final entry in columnKeys.entries)
      entry.value: source.cell(entry.key).trim(),
  };
  final values = <String, String>{};
  final errors = <String>[];

  String text(String key) => raw[key] ?? '';
  String label(String key) => _labels[key]!;
  void put(String key, String value) {
    if (value.isNotEmpty) values[key] = value;
  }

  void putLine(String key, {bool upperCase = false}) {
    final value = _singleLine(text(key));
    put(key, upperCase ? value.toUpperCase() : value);
  }

  String? choose(
    String key,
    Map<String, String> aliases,
    List<String> allowed,
  ) {
    final value = text(key);
    if (value.isEmpty) return null;
    final match = aliases[_key(value)];
    if (match == null) {
      errors.add('${label(key)} "$value" should be ${_orList(allowed)}');
    }
    return match;
  }

  DateTime? date(String key) {
    final value = text(key);
    if (value.isEmpty) return null;
    final parsed = _parseDate(value, date1904: date1904);
    if (parsed == null) {
      errors.add('${label(key)} "$value" isn\'t a date — use DD/MM/YYYY');
    }
    return parsed;
  }

  void phone(String key) {
    final value = text(key);
    if (value.isEmpty) return;
    final number = _phone(value);
    if (number == null) {
      errors.add('${label(key)} "$value" should be a 10-digit number');
    } else {
      values[key] = number;
    }
  }

  // Where the case is filed. Fields that don't apply to the chosen court are
  // dropped, as the Add Case form does.
  final court = choose('court', _courtAliases, _courts);
  if (text('court').isEmpty) errors.add('Court is required');
  if (court != null) values['court'] = court;
  switch (court) {
    case 'High Court':
      putLine('high_court');
      putLine('bench');
      if (!values.containsKey('high_court')) {
        errors.add('High Court is required for a High Court case');
      }
    case 'Tribunal Court':
      putLine('tribunal');
      putLine('tribunal_location');
      putLine('bench');
      putLine('sub_bench');
      if (!values.containsKey('tribunal')) {
        errors.add('Tribunal is required for a Tribunal Court case');
      }
    case 'District Court':
      final state = _stateAliases[_key(text('state'))];
      if (text('state').isEmpty) {
        errors.add('State is required for a District Court case');
      } else if (state == null) {
        errors.add('State "${text('state')}" isn\'t an Indian state or UT');
      } else {
        values['state'] = state;
      }
      putLine('district');
      if (!values.containsKey('district')) {
        errors.add('District is required for a District Court case');
      }
      putLine('court_complex');
      putLine('court_number', upperCase: true);
  }

  putLine('case_type');
  putLine('case_number', upperCase: true);
  putLine('diary_no');
  putLine('judge');
  final filingDate = date('case_filling_date');
  final cnr = text('cnr_number').replaceAll(RegExp(r'[\s-]'), '').toUpperCase();
  if (cnr.isNotEmpty && !RegExp(r'^[A-Z0-9]{16}$').hasMatch(cnr)) {
    errors.add(
      'CNR Number "${text('cnr_number')}" should be 16 letters and digits',
    );
  } else {
    put('cnr_number', cnr);
  }

  putLine('police_station');
  putLine('fir_number');
  putLine('under_section', upperCase: true);
  putLine('investigation_officer');
  phone('investigation_officer_contact_number');

  final proceeding = choose(
    'court_proceeding',
    _proceedingAliases,
    _proceedings,
  );
  if (text('court_proceeding').isEmpty) {
    errors.add('Court Proceeding is required: Applicant or Respondent');
  }
  if (proceeding != null) values['court_proceeding'] = proceeding;
  final clientType = choose('client_type', _clientTypeAliases, _clientTypes);
  if (clientType != null) values['client_type'] = clientType;
  for (final side in const ['applicant', 'respondent']) {
    putLine('${side}_name');
    put('${side}_address', text('${side}_address'));
    phone('${side}_contact_number');
    putLine('${side}_advocate_name');
  }
  if (proceeding != null) {
    // The represented side's names are matched, so they need a real name.
    final side = proceeding == 'Applicant' ? 'applicant' : 'respondent';
    for (final (key, advocate) in [
      ('${side}_name', false),
      ('${side}_advocate_name', true),
    ]) {
      final name = values[key];
      if (name != null && _nameKey(name, advocate: advocate).isEmpty) {
        errors.add('${label(key)} "$name" has no name in it');
      }
    }
  }

  final status =
      choose('case_status', _statusAliases, _statuses) ??
      (text('case_status').isEmpty ? 'Ongoing' : null);
  if (status != null) values['case_status'] = status;
  DateTime? decisionDate;
  if (status == 'Closed') {
    // Decision date and verdict only apply to closed cases, as in the form.
    decisionDate = date('decision_date');
    if (text('decision_date').isEmpty) {
      errors.add('Decision Date is required for a closed case');
    }
    final verdict = choose('verdict', _verdictAliases, _verdicts);
    if (text('verdict').isEmpty) {
      errors.add('Verdict is required for a closed case');
    }
    if (verdict != null) values['verdict'] = verdict;
  }

  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);

  // The last hearing, held to the same dates the Add Case form allows: from
  // the filing date up to today (or the decision date for a closed case).
  final lastHearingDate = date('last_hearing_date');
  // A hearing needs its date: with no Last Hearing Date, the mode and summary
  // are left out and the case is still imported.
  final lastHearingMode = choose(
    'last_hearing_mode',
    _hearingModeAliases,
    _hearingModes,
  );
  if (lastHearingDate != null) {
    if (lastHearingDate.isAfter(today)) {
      errors.add("Last Hearing Date can't be in the future");
    } else if (filingDate != null && lastHearingDate.isBefore(filingDate)) {
      errors.add("Last Hearing Date can't be before the Case Filing Date");
    } else if (decisionDate != null && lastHearingDate.isAfter(decisionDate)) {
      errors.add("Last Hearing Date can't be after the Decision Date");
    }
  }

  // The upcoming hearing, as the Calendar would schedule it: a mode but no
  // summary yet, and only for a case that's still going on.
  final nextHearingDate = date('next_hearing_date');
  final nextHearingMode = choose(
    'next_hearing_mode',
    _hearingModeAliases,
    _hearingModes,
  );
  if (nextHearingDate != null) {
    if (status == 'Closed') {
      errors.add("A closed case can't have a Next Hearing Date");
    } else if (nextHearingDate.isBefore(today)) {
      errors.add(
        'Next Hearing Date is in the past — put it in Last Hearing Date',
      );
    } else if (lastHearingDate != null &&
        !nextHearingDate.isAfter(lastHearingDate)) {
      errors.add('Next Hearing Date must be after the Last Hearing Date');
    } else if (filingDate != null && nextHearingDate.isBefore(filingDate)) {
      errors.add("Next Hearing Date can't be before the Case Filing Date");
    }
  }

  const identifiers = [
    'case_number',
    'cnr_number',
    'diary_no',
    'applicant_name',
    'respondent_name',
  ];
  if (!identifiers.any((key) => text(key).isNotEmpty)) {
    errors.add('Add a case number, CNR number, diary number or party name');
  }

  if (errors.isNotEmpty) return (row: null, errors: errors);
  return (
    row: CaseImportRow(
      source.number,
      values,
      filingDate: filingDate,
      decisionDate: decisionDate,
      hearings: [
        if (lastHearingDate != null)
          CaseImportHearing(
            lastHearingDate,
            mode: lastHearingMode,
            summary: text('last_hearing_summary'),
          ),
        if (nextHearingDate != null)
          CaseImportHearing(
            nextHearingDate,
            mode: nextHearingMode,
            upcoming: true,
          ),
      ],
    ),
    errors: const <String>[],
  );
}

// ─── eCourts export ───────────────────────────────────────────────────────

/// The cases in an eCourts Services "My Cases" export (myCases.txt, or
/// hcMyCases.txt for High Courts): a JSON array of case objects, or of JSON
/// strings holding one each. An entry that can't be read comes back empty.
/// Throws a [CaseImportException] when [content] isn't such an export.
List<Map<String, dynamic>> decodeECourtsExport(String content) {
  Object? decoded;
  try {
    decoded = jsonDecode(content.replaceAll('﻿', '').trim());
  } on FormatException {
    decoded = null;
  }
  if (decoded is! List) {
    throw const CaseImportException(
      "This isn't an eCourts export. In the eCourts Services app, export My "
      'Cases and choose the myCases.txt file it saves.',
    );
  }

  final records = <Map<String, dynamic>>[];
  for (final item in decoded) {
    final value = item is String ? _tryJsonDecode(item) : item;
    records.add(value is Map ? Map<String, dynamic>.from(value) : const {});
  }
  if (records.every((record) => record.isEmpty)) {
    throw const CaseImportException('No cases found in the file.');
  }
  if (records.length > caseImportMaxRows) {
    throw CaseImportException(
      'This file has ${records.length} cases. Import up to '
      '$caseImportMaxRows at a time.',
    );
  }
  return records;
}

Object? _tryJsonDecode(String text) {
  try {
    return jsonDecode(text);
  } on FormatException {
    return null;
  }
}

/// [eCourtsCasesToRows] for an export's [content], checked against the
/// firm's clients in the local database.
Future<ParsedCaseImport> readECourtsExport(
  String content, {
  required String defaultSide,
}) async {
  final records = decodeECourtsExport(content);
  final firmId = Globals.firmDetails?.id ?? '';
  final db = AppDatabase.instance;
  final clients = await (db.select(
    db.clients,
  )..where((t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false))).get();
  return eCourtsCasesToRows(
    records,
    defaultSide: defaultSide,
    clientNameKeys: {for (final client in clients) _nameKey(client.name ?? '')}
      ..remove(''),
  );
}

/// Turns eCourts [records] into import rows.
///
/// eCourts doesn't say which side the firm is on, so it's the party that's
/// already one of the firm's clients ([clientNameKeys], as from
/// [caseImportNameKey]) — or [defaultSide] ('Applicant' or 'Respondent')
/// when neither or both are. The last and next listing dates become the
/// case's hearings, those after [today] scheduled ones.
ParsedCaseImport eCourtsCasesToRows(
  List<Map<String, dynamic>> records, {
  required String defaultSide,
  Set<String> clientNameKeys = const {},
  DateTime? today,
}) {
  final now = DateTime.now();
  final day = today ?? DateTime(now.year, now.month, now.day);
  final rows = <CaseImportRow>[];
  final errors = <CaseImportIssue>[];
  for (var i = 0; i < records.length; i++) {
    final row = _eCourtsRow(
      i + 1,
      records[i],
      defaultSide: defaultSide,
      clientNameKeys: clientNameKeys,
      today: day,
    );
    if (row != null) {
      rows.add(row);
    } else {
      errors.add(
        CaseImportIssue(i + 1, const [
          "Couldn't read this case: it has no CNR, case number or parties",
        ]),
      );
    }
  }
  return ParsedCaseImport(rows, errors);
}

CaseImportRow? _eCourtsRow(
  int number,
  Map<String, dynamic> record, {
  required String defaultSide,
  required Set<String> clientNameKeys,
  required DateTime today,
}) {
  String text(String key) => _singleLine('${record[key] ?? ''}');
  final values = <String, String>{};
  void put(String key, String value) {
    if (value.isNotEmpty) values[key] = value;
  }

  // hcMyCases.txt marks High Court cases; the rest are District Court ones.
  if (text('ltype_name').toUpperCase() == 'HC') {
    values['court'] = 'High Court';
    put('high_court', text('establishment_name'));
  } else {
    values['court'] = 'District Court';
    final state = _stateAliases[_key(text('state_name'))];
    if (state != null) values['state'] = state;
    put('district', text('district_name'));
    put('court_complex', text('establishment_name'));
    put('court_number', text('court_no_desg_name').toUpperCase());
  }

  put('case_type', text('type_name'));
  // case_no is eCourts' internal code; the number people use is reg_no/year.
  final regNo = int.tryParse(text('reg_no')) ?? 0;
  final regYear = text('reg_year');
  if (regNo > 0) {
    put('case_number', regYear.isEmpty ? '$regNo' : '$regNo/$regYear');
  }
  final cnr = text('cino').replaceAll(RegExp(r'[\s-]'), '').toUpperCase();
  if (RegExp(r'^[A-Z0-9]{16}$').hasMatch(cnr)) values['cnr_number'] = cnr;

  final petitioner = text('petparty_name');
  final respondent = text('resparty_name');
  put('applicant_name', petitioner);
  put('respondent_name', respondent);
  if (!values.containsKey('cnr_number') &&
      !values.containsKey('case_number') &&
      petitioner.isEmpty &&
      respondent.isEmpty) {
    return null;
  }

  final petitionerIsClient = clientNameKeys.contains(_nameKey(petitioner));
  final respondentIsClient = clientNameKeys.contains(_nameKey(respondent));
  final side = petitionerIsClient == respondentIsClient
      ? defaultSide
      : (petitionerIsClient ? 'Applicant' : 'Respondent');
  values['court_proceeding'] = side;
  final client = side == 'Applicant' ? petitioner : respondent;
  if (_looksLikeOrganization(client)) values['client_type'] = 'Organization';

  final decisionDate = _eCourtsDate(record['date_of_decision']);
  final disposal = text('disp_name');
  final closed = decisionDate != null || disposal.isNotEmpty;
  values['case_status'] = closed ? 'Closed' : 'Ongoing';
  final verdict = closed
      ? _eCourtsVerdict(disposal, representsApplicant: side == 'Applicant')
      : null;
  if (verdict != null) values['verdict'] = verdict;

  // The dates the case was last and is next listed on; the purpose of the
  // next listing goes in its summary. A closed case keeps only dates up to
  // its decision.
  final nextDate = _eCourtsDate(record['date_next_list']);
  final purpose = text('purpose_name');
  final dates = {
    _eCourtsDate(record['date_last_list']),
    nextDate,
  }.nonNulls.toList()..sort();
  final hearings = [
    for (final date in dates)
      if (!closed || !date.isAfter(decisionDate ?? today))
        CaseImportHearing(
          date,
          summary: date == nextDate && purpose.isNotEmpty
              ? 'Purpose: $purpose'
              : '',
          upcoming: date.isAfter(today),
        ),
  ];

  return CaseImportRow(
    number,
    values,
    decisionDate: closed ? decisionDate : null,
    hearings: hearings,
  );
}

/// eCourts dates are "yyyy-MM-dd"; empty or zero dates mean none.
DateTime? _eCourtsDate(Object? value) {
  final match = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})',
  ).firstMatch('${value ?? ''}'.trim());
  if (match == null) return null;
  return _date(
    int.parse(match[1]!),
    int.parse(match[2]!),
    int.parse(match[3]!),
  );
}

/// Won, Lost or Withdrawn for an eCourts disposal ("ALLOWED", "DISMISSED"…)
/// from the firm's side; null when the disposal doesn't say who won.
String? _eCourtsVerdict(String disposal, {required bool representsApplicant}) {
  final text = disposal.toUpperCase();
  if (text.contains('WITHDRAW')) return 'Withdrawn';
  final bool petitionerWon;
  if (RegExp('ALLOW|CONVICT|DECREE').hasMatch(text)) {
    petitionerWon = true;
  } else if (RegExp('DISMISS|ACQUIT|REJECT').hasMatch(text)) {
    petitionerWon = false;
  } else {
    return null;
  }
  return petitionerWon == representsApplicant ? 'Won' : 'Lost';
}

const _organizationWords = {
  'limited',
  'private',
  'llp',
  'bank',
  'company',
  'corporation',
  'inc',
  'society',
  'trust',
  'authority',
  'board',
  'government',
  'municipal',
  'municipality',
  'cooperative',
  'finance',
  'financial',
  'insurance',
  'industries',
  'enterprises',
  'traders',
};

/// Whether [name] reads like a company, bank or other body, not a person.
bool _looksLikeOrganization(String name) =>
    _nameKey(name).split(' ').any(_organizationWords.contains);

// ─── Planning ─────────────────────────────────────────────────────────────

/// The identity fields of every live case of the firm. Only part of the
/// cases may be on this device (partial sync), so unless all of them are,
/// they are read from the server - an old case must still count as a
/// duplicate and towards the plan limit.
Future<List<Map<String, String?>>> _existingCaseIdentityRows(
  AppDatabase db,
  String firmId,
) async {
  const columns =
      'cnr_number,case_number,court,high_court,bench,tribunal,sub_bench,'
      'state,district,court_complex,case_type';
  if (!await SyncOnDemand.isComplete('cases')) {
    final rows = await SyncOnDemand.serverColumns('cases', columns);
    if (rows == null) {
      throw const CaseImportException(
        "Couldn't check your existing cases. Check your internet connection "
        'and retry.',
      );
    }
    return [
      for (final r in rows)
        {for (final c in columns.split(',')) c: r[c]?.toString()},
    ];
  }
  final local = await (db.select(
    db.cases,
  )..where((t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false))).get();
  return [
    for (final c in local)
      {
        'cnr_number': c.cnrNumber,
        'case_number': c.caseNumber,
        'court': c.court,
        'high_court': c.highCourt,
        'bench': c.bench,
        'tribunal': c.tribunal,
        'sub_bench': c.subBench,
        'state': c.state,
        'district': c.district,
        'court_complex': c.courtComplex,
        'case_type': c.caseType,
      },
  ];
}

/// Links each row to the firm's records — the represented side's client by
/// name (a matching contact number breaks ties) and its advocate by name
/// among the firm's employees, or [advocateId] for every case when given —
/// and works out which clients and advocates must be added, which cases are
/// already in Avdok, and whether the current user may import it all.
Future<CaseImportPlan> planCaseImport(
  ParsedCaseImport parsed, {
  String? advocateId,
}) async {
  final firmId = Globals.firmDetails?.id;
  final user = Globals.userDetails;
  if (firmId == null || user == null) {
    throw const CaseImportException(
      'Firm details not found. Sign in again and retry.',
    );
  }

  final db = AppDatabase.instance;
  final clients =
      await (db.select(db.clients)
            ..where((t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false))
            ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
          .get();
  final employees =
      await (db.select(db.appUsers)
            ..where((t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false))
            ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
          .get();
  final existingCases = await _existingCaseIdentityRows(db, firmId);
  final casePermission = await userPermission('cases');
  final chosenAdvocate = advocateId == null
      ? null
      : employees.where((e) => e.id == advocateId).firstOrNull;
  if (advocateId != null && chosenAdvocate == null) {
    throw const CaseImportException(
      'The chosen advocate is no longer in your firm. Pick another one.',
    );
  }

  final clientsByName = <String, List<Client>>{};
  for (final client in clients) {
    final key = _nameKey(client.name ?? '');
    if (key.isNotEmpty) clientsByName.putIfAbsent(key, () => []).add(client);
  }
  // Any employee with the name counts, so nobody is added twice. On a clash
  // active advocates win, then other active staff, then former employees;
  // ties go to the earliest added.
  int rank(AppUser employee) =>
      (employee.terminated ? 2 : 0) + (employee.hasEnrolementNo ? 0 : 1);
  final advocatesByName = <String, AppUser>{};
  for (final employee in employees) {
    final key = _nameKey(employee.name ?? '', advocate: true);
    final current = advocatesByName[key];
    if (key.isNotEmpty && (current == null || rank(employee) < rank(current))) {
      advocatesByName[key] = employee;
    }
  }
  final existingIdentities = {
    for (final c in existingCases)
      ..._caseIdentities(
        cnr: c['cnr_number'],
        caseNumber: c['case_number'],
        place: [
          c['court'],
          c['high_court'],
          c['bench'],
          c['tribunal'],
          c['sub_bench'],
          c['state'],
          c['district'],
          c['court_complex'],
          c['case_type'],
        ],
      ),
  };

  final cases = <_PlannedCase>[];
  final errors = [...parsed.errors];
  final skipped = <CaseImportIssue>[];
  final newClients = <String, CaseImportNewRecord>{};
  final newAdvocates = <String, CaseImportNewRecord>{};
  final matchedClientIds = <String>{};
  final matchedAdvocateIds = <String>{};
  final firstRowByIdentity = <String, int>{};

  for (final row in parsed.rows) {
    final identities = _caseIdentities(
      cnr: row['cnr_number'],
      caseNumber: row['case_number'],
      place: [
        for (final key in const [
          'court',
          'high_court',
          'bench',
          'tribunal',
          'sub_bench',
          'state',
          'district',
          'court_complex',
          'case_type',
        ])
          row[key],
      ],
    );
    if (identities.any(existingIdentities.contains)) {
      skipped.add(CaseImportIssue(row.rowNumber, const ['Already in Avdok']));
      continue;
    }
    final earlierRow = identities.map((id) => firstRowByIdentity[id]).nonNulls;
    if (earlierRow.isNotEmpty) {
      errors.add(
        CaseImportIssue(row.rowNumber, [
          'Same case as row ${earlierRow.first}',
        ]),
      );
      continue;
    }

    final advocateName = chosenAdvocate?.name ?? row.advocateName;
    final advocateKey = chosenAdvocate != null || advocateName == null
        ? null
        : _nameKey(advocateName, advocate: true);
    final advocate = chosenAdvocate ?? advocatesByName[advocateKey];
    // Like the Add Case form: without "view all" on cases you can only
    // assign yourself.
    if (advocateName != null && !casePermission.hasCanViewAll) {
      final isSelf =
          advocate?.userId != null && advocate?.userId == user.userId;
      if (!isSelf) {
        errors.add(
          CaseImportIssue(row.rowNumber, [
            'You can only assign cases to yourself, not "$advocateName"',
          ]),
        );
        continue;
      }
    }

    String? caseAdvocateId;
    if (advocate != null) {
      caseAdvocateId = advocate.id;
      matchedAdvocateIds.add(advocate.id);
    } else if (advocateKey != null) {
      final record = newAdvocates.putIfAbsent(
        advocateKey,
        () => CaseImportNewRecord(_withoutLeadingTitles(advocateName!)),
      )..rowNumbers.add(row.rowNumber);
      caseAdvocateId = record.id;
    }

    String? clientId;
    final clientName = row.clientName;
    if (clientName != null) {
      final key = _nameKey(clientName);
      final client = _pickClient(clientsByName[key], row.clientContact);
      if (client != null) {
        clientId = client.id;
        matchedClientIds.add(client.id);
      } else {
        final record = newClients.putIfAbsent(
          key,
          () => CaseImportNewRecord(clientName),
        );
        record
          ..contact ??= row.clientContact
          ..address ??= row.clientAddress
          ..organization =
              record.organization || row['client_type'] == 'Organization'
          ..rowNumbers.add(row.rowNumber);
        clientId = record.id;
      }
    }

    for (final id in identities) {
      firstRowByIdentity[id] = row.rowNumber;
    }
    cases.add(
      _PlannedCase(row, clientId: clientId, advocateId: caseAdvocateId),
    );
  }

  final blockers = <String>[];
  if (cases.isNotEmpty) {
    if (!casePermission.hasCanCreate) {
      blockers.add("You don't have permission to add cases.");
    } else if (casePermission.hasCreateNeedsApproval) {
      blockers.add(
        "Cases you add need approval, so they can't be imported in bulk. "
        'Ask an admin to import this file.',
      );
    }
    if (newClients.isNotEmpty) {
      final permission = await userPermission('clients');
      if (!permission.hasCanCreate || permission.hasCreateNeedsApproval) {
        blockers.add(
          '${_count(newClients.length, 'new client')} would be added, but '
          "you can't add clients without approval. Ask an admin to import "
          'this file.',
        );
      }
    }
    if (newAdvocates.isNotEmpty) {
      final permission = await userPermission('users_employees');
      if (!permission.hasCanCreate) {
        blockers.add(
          'Only an admin can add the '
          '${_count(newAdvocates.length, 'new advocate')} as employees. Ask '
          'an admin to import this file, or use existing advocate names.',
        );
      }
    }
    // Upcoming hearings are scheduled in the Calendar, under its permission.
    final upcoming = cases
        .expand((c) => c.row.hearings)
        .where((h) => h.upcoming)
        .length;
    if (upcoming > 0) {
      final permission = await userPermission('calender_hearing_date');
      if (!permission.hasCanCreate || permission.hasCreateNeedsApproval) {
        blockers.add(
          "You can't add hearing dates without approval, so the "
          '${_count(upcoming, 'upcoming hearing')} can\'t be imported. Ask '
          'an admin to import this file, or leave out the next hearing '
          'dates.',
        );
      }
    }

    final subscription = Globals.subscriptionDetails;
    if (SubscriptionGuard.isPlanExpired) {
      blockers.add(SubscriptionGuard.blockedReason);
    } else if (subscription == null) {
      blockers.add(
        "We couldn't verify your subscription plan, so cases can't be "
        'imported right now. Check your connection and try again.',
      );
    }
    final maxCases = subscription?.maxCases ?? 0;
    if (maxCases > 0 && existingCases.length + cases.length > maxCases) {
      final room = max(0, maxCases - existingCases.length);
      blockers.add(
        'Your plan allows $maxCases cases and you have '
        '${existingCases.length}, so only $room more can be added. Remove '
        'some rows or upgrade your subscription.',
      );
    }
    final maxEmployees = subscription?.maxActiveEmployeeUser ?? 0;
    final activeEmployees = employees.where((e) => !e.terminated).length;
    if (newAdvocates.isNotEmpty &&
        maxEmployees > 0 &&
        activeEmployees + newAdvocates.length > maxEmployees) {
      blockers.add(
        'Your plan allows $maxEmployees active employees and you have '
        "$activeEmployees, so the ${_count(newAdvocates.length, 'new advocate')} "
        "can't be added. Upgrade your subscription or use existing advocate "
        'names.',
      );
    }
  }

  errors.sort((a, b) => a.rowNumber.compareTo(b.rowNumber));
  return CaseImportPlan._(
    firmId: firmId,
    cases: cases,
    errors: errors,
    skipped: skipped,
    newClients: newClients.values.toList(),
    newAdvocates: newAdvocates.values.toList(),
    matchedClients: matchedClientIds.length,
    matchedAdvocates: matchedAdvocateIds.length,
    blockers: blockers,
  );
}

/// The inserts for [plan], in dependency order: new advocates (as basic
/// employees with [advocateDesignationId]), new clients, the cases, then
/// their last and next hearings.
List<SyncOp> buildCaseImportOps(
  CaseImportPlan plan, {
  String? advocateDesignationId,
}) {
  final now = DateTime.now().toUtc().toIso8601String();
  return [
    for (final advocate in plan.newAdvocates)
      SyncOp(
        tableName: 'users',
        type: SyncType.insert,
        description: 'Added employee from case import: ${advocate.name}',
        data: {
          'id': advocate.id,
          'name': advocate.name,
          'email': null,
          'user': false,
          'admin': false,
          'designation_id': advocateDesignationId,
          'has_enrolement_no': true,
          'employee_id': _employeeId(),
          'firm_id': plan.firmId,
          'joining_date': now,
          'firm_created': true,
          'user_details_created': true,
        },
      ),
    for (final client in plan.newClients)
      SyncOp(
        tableName: 'clients',
        type: SyncType.insert,
        description: 'Added client from case import: ${client.name}',
        data: {
          'id': client.id,
          'name': client.name,
          'contact_number_1': client.contact,
          'address': client.address,
          'org': client.organization,
          'firm_id': plan.firmId,
        },
      ),
    for (final planned in plan._cases)
      SyncOp(
        tableName: 'cases',
        type: SyncType.insert,
        description: 'Imported case: ${planned.row.label}',
        data: _caseData(planned, plan.firmId, now),
      ),
    for (final planned in plan._cases)
      for (final hearing in planned.row.hearings)
        _hearingOp(planned, plan.firmId, hearing),
  ];
}

/// A `hearing_date` row like the ones the Add Case form and the Calendar
/// save.
SyncOp _hearingOp(
  _PlannedCase planned,
  String firmId,
  CaseImportHearing hearing,
) {
  final action = hearing.upcoming ? 'Scheduled hearing' : 'Added hearing';
  return SyncOp(
    tableName: 'hearing_date',
    type: SyncType.insert,
    description: '$action for case: ${planned.row.label}',
    data: {
      'id': const Uuid().v4(),
      'case_id': planned.id,
      'firm_id': firmId,
      'date': hearing.date.toUtc().toIso8601String(),
      'summary': hearing.summary,
      'hearing_mode': hearing.mode,
    },
  );
}

/// A `cases` row shaped like the one the Add Case form saves: the represented
/// side is stored as client/advocate IDs, the other side as text.
Map<String, dynamic> _caseData(
  _PlannedCase planned,
  String firmId,
  String now,
) {
  final row = planned.row;
  final applicant = row.representsApplicant;
  // Party text is kept only for the side the firm doesn't represent.
  String? applicantText(String key) => applicant ? null : row['applicant_$key'];
  String? respondentText(String key) =>
      applicant ? row['respondent_$key'] : null;

  return {
    'id': planned.id,
    'court': row['court'],
    'high_court': row['high_court'],
    'bench': row['bench'],
    'tribunal': row['tribunal'],
    'tribunal_location': row['tribunal_location'],
    'sub_bench': row['sub_bench'],
    'state': row['state'],
    'district': row['district'],
    'court_complex': row['court_complex'],
    'case_filling_date': row.filingDate?.toUtc().toIso8601String(),
    'case_number': row['case_number'],
    'case_type': row['case_type'],
    'cnr_number': row['cnr_number'],
    'court_proceeding': row['court_proceeding'],
    'case_status': row['case_status'],
    'decision_date': row.decisionDate?.toUtc().toIso8601String(),
    'verdict': row['verdict'],
    'firm_id': firmId,
    'applicant_advocate_id': applicant ? planned.advocateId : null,
    'applicant_advocate_name': applicantText('advocate_name'),
    'respondent_advocate_id': applicant ? null : planned.advocateId,
    'respondent_advocate_name': respondentText('advocate_name'),
    'applicant_advocate_logs': _advocateLog(
      applicant ? planned.advocateId : row['applicant_advocate_name'],
      now,
    ),
    'respondent_advocate_logs': _advocateLog(
      applicant ? row['respondent_advocate_name'] : planned.advocateId,
      now,
    ),
    'court_number': row['court_number'],
    'judge': row['judge'],
    'case_filling_type': null,
    'diary_no': row['diary_no'],
    'applicant_client_id': applicant ? planned.clientId : null,
    'respondent_client_id': applicant ? null : planned.clientId,
    'applicant_name': applicantText('name'),
    'respondent_name': respondentText('name'),
    'applicant_address': applicantText('address'),
    'respondent_address': respondentText('address'),
    'applicant_contact_number': applicantText('contact_number'),
    'respondent_contact_number': respondentText('contact_number'),
    'police_station': row['police_station'],
    'investigation_officer': row['investigation_officer'],
    'under_section': row['under_section'],
    'fir_number': row['fir_number'],
    'investigation_officer_contact_number':
        row['investigation_officer_contact_number'],
    'final_order_judgement_file': null,
  };
}

/// The advocate history the case screens read; empty without an advocate.
String _advocateLog(String? advocate, String date) => jsonEncode([
  if (advocate != null) {'date': date, 'advocate': advocate},
]);

/// Same format as the IDs the Add Employee form generates (ABCDE123).
String _employeeId() {
  final random = Random();
  final letters = String.fromCharCodes(
    List.generate(5, (_) => 65 + random.nextInt(26)),
  );
  return '$letters${100 + random.nextInt(900)}';
}

Client? _pickClient(List<Client>? candidates, String? contact) {
  if (candidates == null || candidates.isEmpty) return null;
  if (contact != null) {
    for (final client in candidates) {
      if (_phone(client.contactNumber1 ?? '') == contact ||
          _phone(client.contactNumber2 ?? '') == contact) {
        return client;
      }
    }
  }
  return candidates.first;
}

/// Keys a case is recognised by: its CNR number, and its case number together
/// with where it's filed ([place]: court, bench, district, case type…).
List<String> _caseIdentities({
  required String? cnr,
  required String? caseNumber,
  required List<String?> place,
}) {
  final cnrKey = cnr?.trim().toUpperCase() ?? '';
  final numberKey = _key(caseNumber ?? '');
  return [
    if (cnrKey.isNotEmpty) 'cnr:$cnrKey',
    if (numberKey.isNotEmpty)
      'case:${[for (final part in place) _key(part ?? ''), numberKey].join('|')}',
  ];
}

// ─── Normalizing values ───────────────────────────────────────────────────

final _labels = {
  for (final column in _columns) column.key: column.header.split(' (').first,
};

/// Header text and aliases → column key.
final _columnByHeader = {
  for (final column in _columns) ...{
    _headerKey(column.header): column.key,
    for (final alias in column.aliases) _key(alias): column.key,
  },
};

/// "Case Filing Date (DD/MM/YYYY) *" → "case filing date".
String _headerKey(String header) =>
    _key(header.split('(').first.replaceAll('*', ''));

/// Lower-case words only: "Jammu & Kashmir" → "jammu and kashmir".
String _key(String text) => text
    .toLowerCase()
    .replaceAll('&', ' and ')
    .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
    .trim();

/// Lookup from the [_key] of each value and of its aliases to the value.
Map<String, String> _aliases(Map<String, List<String>> aliasesByValue) => {
  for (final entry in aliasesByValue.entries) ...{
    _key(entry.key): entry.key,
    for (final alias in entry.value) _key(alias): entry.key,
  },
};

final _courtAliases = _aliases({
  'Supreme Court': ['supreme', 'sc'],
  'High Court': ['high', 'hc'],
  'Tribunal Court': ['tribunal'],
  'District Court': ['district', 'dc'],
});

final _proceedingAliases = _aliases({
  'Applicant': ['petitioner', 'appellant', 'plaintiff', 'complainant'],
  'Respondent': ['defendant', 'opposite party', 'accused'],
});

final _clientTypeAliases = _aliases({
  'Individual': ['person', 'personal'],
  'Organization': ['organisation', 'org', 'company', 'business'],
});

final _statusAliases = _aliases({
  'Ongoing': ['pending', 'open', 'active', 'running'],
  'Closed': ['disposed', 'decided', 'completed'],
});

final _verdictAliases = _aliases({
  'Won': ['win'],
  'Lost': ['lose', 'loss'],
  'Withdrawn': ['withdraw'],
});

final _hearingModeAliases = _aliases({
  'Virtual': ['online', 'video', 'vc', 'video conference'],
  'Onsite': ['on site', 'physical', 'offline', 'in person', 'in court'],
});

final _stateAliases = {
  for (final state in indianStates) _key(state): state,
  'orissa': 'Odisha',
  'pondicherry': 'Puducherry',
  'uttaranchal': 'Uttarakhand',
  'new delhi': 'Delhi',
  'nct of delhi': 'Delhi',
  'j and k': 'Jammu and Kashmir',
};

const _personTitles = {
  'mr',
  'mrs',
  'ms',
  'miss',
  'dr',
  'shri',
  'sri',
  'smt',
  'kumari',
  'km',
  'sh',
  'prof',
};
const _advocateTitles = {
  'adv',
  'advocate',
  'advo',
  'ld',
  'learned',
  'sr',
  'senior',
  'counsel',
};
const _wordForms = {
  'ltd': 'limited',
  'pvt': 'private',
  'co': 'company',
  'corp': 'corporation',
  'govt': 'government',
};

/// What two names must share to be the same client or advocate: capitals,
/// punctuation, spacing, word order, titles (Mr., Dr., Shri…, plus Adv. and
/// the like for advocates), a leading "M/s" and Ltd/Pvt-style shorthand
/// don't matter. Works for names in any script.
String _nameKey(String name, {bool advocate = false}) {
  final words =
      name
          .toLowerCase()
          .replaceFirst(RegExp(r'^\s*m\s*/\s*s\b\.?'), ' ')
          .replaceAll('&', ' and ')
          .split(RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true))
          .where(
            (word) =>
                word.isNotEmpty &&
                !_personTitles.contains(word) &&
                !(advocate && _advocateTitles.contains(word)),
          )
          .map((word) => _wordForms[word] ?? word)
          .toList()
        ..sort();
  return words.join(' ');
}

@visibleForTesting
String caseImportNameKey(String name, {bool advocate = false}) =>
    _nameKey(name, advocate: advocate);

/// [name] without the titles in front: "Adv. Priya Das" → "Priya Das".
String _withoutLeadingTitles(String name) {
  final words = name.split(' ');
  var start = 0;
  while (start < words.length - 1) {
    final word = words[start].toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    if (!_personTitles.contains(word) && !_advocateTitles.contains(word)) {
      break;
    }
    start++;
  }
  return words.sublist(start).join(' ');
}

String _singleLine(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();

/// A 10-digit phone number from [raw], allowing spaces, dashes, brackets and
/// a +91 or 0 prefix; null if it isn't one.
String? _phone(String raw) {
  var digits = raw.replaceAll(RegExp(r'[\s().-]'), '');
  if (digits.startsWith('+')) digits = digits.substring(1);
  if (!RegExp(r'^\d+$').hasMatch(digits)) return null;
  if (digits.length == 12 && digits.startsWith('91')) {
    digits = digits.substring(2);
  }
  if (digits.length == 11 && digits.startsWith('0')) {
    digits = digits.substring(1);
  }
  return digits.length == 10 ? digits : null;
}

const _months = {
  'jan': 1,
  'feb': 2,
  'mar': 3,
  'apr': 4,
  'may': 5,
  'jun': 6,
  'jul': 7,
  'aug': 8,
  'sep': 9,
  'oct': 10,
  'nov': 11,
  'dec': 12,
};

/// A date typed as DD/MM/YYYY (or with - and ., or a 2-digit year), as
/// YYYY-MM-DD, as "25 Jan 2024", or stored by Excel as a date serial.
DateTime? _parseDate(String text, {required bool date1904}) {
  final serial = num.tryParse(text);
  if (serial != null) {
    // A plain number is only taken as an Excel date serial when it falls in
    // a plausible range, so a stray "2024" doesn't become a date in 1905.
    final date = xlsxSerialToDate(serial, date1904: date1904);
    return date.year >= 1950 && date.year <= 2100 ? date : null;
  }

  var match = RegExp(
    r'^(\d{1,2})[/.-](\d{1,2})[/.-](\d{4}|\d{2})$',
  ).firstMatch(text);
  if (match != null) {
    return _date(_year(match[3]!), int.parse(match[2]!), int.parse(match[1]!));
  }
  match = RegExp(
    r'^(\d{4})[/.-](\d{1,2})[/.-](\d{1,2})(?:[ T].*)?$',
  ).firstMatch(text);
  if (match != null) {
    return _date(
      int.parse(match[1]!),
      int.parse(match[2]!),
      int.parse(match[3]!),
    );
  }
  match = RegExp(
    r'^(\d{1,2})(?:st|nd|rd|th)?[\s/.-]+([a-z]{3,9})[\s/.,-]+(\d{4}|\d{2})$',
    caseSensitive: false,
  ).firstMatch(text);
  if (match != null) {
    final month = _months[match[2]!.substring(0, 3).toLowerCase()];
    if (month == null) return null;
    return _date(_year(match[3]!), month, int.parse(match[1]!));
  }
  return null;
}

/// Two-digit years up to next year are 20xx, the rest 19xx.
int _year(String digits) {
  final year = int.parse(digits);
  if (digits.length == 4) return year;
  final pivot = (DateTime.now().year + 1) % 100;
  return year <= pivot ? 2000 + year : 1900 + year;
}

/// Null for impossible dates like 31/02, which DateTime would otherwise roll
/// over into March.
DateTime? _date(int year, int month, int day) {
  if (month < 1 || month > 12 || day < 1) return null;
  final date = DateTime(year, month, day);
  return date.month == month && date.day == day ? date : null;
}

/// "A", "A or B", "A, B or C".
String _orList(List<String> values) => values.length == 1
    ? values.first
    : '${values.sublist(0, values.length - 1).join(', ')} or ${values.last}';

String _count(int count, String noun) => '$count $noun${count == 1 ? '' : 's'}';
