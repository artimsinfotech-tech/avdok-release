import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

/// Minimal .xlsx support for the bulk import templates, built on `archive`
/// and `xml`. [encodeXlsx] writes exactly what a template needs — text cells
/// in a few fixed styles, column widths, a frozen header row, dropdowns and
/// hidden helper sheets. [decodeXlsx] reads any workbook back as text rows,
/// whichever app (Excel, Google Sheets, LibreOffice, Numbers) saved it last.

/// Cell styles available to [encodeXlsx]; [xfId] is the style's position in
/// the `cellXfs` list of [_stylesXml].
enum XlsxStyle {
  /// Text number format, so Excel keeps phone numbers and IDs as typed.
  text(1),

  /// Bold on grey with a border: a regular column header.
  header(2),

  /// Bold on amber with a border: a column that must be filled in.
  requiredHeader(3),

  /// Text that wraps within its column.
  wrapped(4),

  /// Large bold text for a sheet title.
  title(5),

  /// Numbers with two decimals (0.00).
  number(6),

  /// Whole numbers (0).
  integer(7),

  /// A date shown as dd-mmm-yyyy.
  date(8),

  /// White bold text on the app's orange accent with a border.
  headerAccent(9),

  /// Bold on pale orange with a border: a summary label.
  labelAccent(10),

  /// Bold two-decimal number on pale orange: a summary value.
  numberBold(11),

  /// Bold whole number on pale orange: a summary count.
  integerBold(12);

  const XlsxStyle(this.xfId);

  final int xfId;
}

class XlsxCell {
  final String value;
  final XlsxStyle style;

  /// True for numeric cells (numbers and dates): written as a real number
  /// instead of text, so Excel and the GST offline tool can calculate on it.
  final bool isNumber;

  const XlsxCell(this.value, [this.style = XlsxStyle.text]) : isNumber = false;

  /// A numeric cell. Defaults to the two-decimal [XlsxStyle.number].
  XlsxCell.number(double n, [this.style = XlsxStyle.number])
    : value = _formatNumber(n),
      isNumber = true;

  /// A date cell (stored as an Excel date serial, shown as dd-mmm-yyyy).
  XlsxCell.date(DateTime d, [this.style = XlsxStyle.date])
    : value = _dateSerial(d).toString(),
      isNumber = true;
}

/// 8775.45 → "8775.45", 5.0 → "5" — no floating-point noise in the file.
String _formatNumber(double n) {
  if (n.isNaN || n.isInfinite) return '0';
  var s = n.toStringAsFixed(4);
  if (s.contains('.')) {
    s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  }
  return s == '-0' ? '0' : s;
}

/// Days since 1899-12-30 (Excel's day 0), ignoring the time of day.
int _dateSerial(DateTime d) => DateTime.utc(
  d.year,
  d.month,
  d.day,
).difference(DateTime.utc(1899, 12, 30)).inDays;

/// Validation for [column] (zero-based) on rows [firstRow]..[lastRow]
/// (one-based, inclusive). With [options] or [source] the cells get a
/// dropdown: [options] are stored inline, so together they must stay under
/// Excel's 255-character limit; [source] is a cell range such as
/// `Lists!$A$2:$A$37`. [prompt] is shown when one of the cells is selected.
class XlsxValidation {
  final int column;
  final int firstRow;
  final int lastRow;
  final List<String>? options;
  final String? source;
  final String? prompt;

  const XlsxValidation({
    required this.column,
    required this.firstRow,
    required this.lastRow,
    this.options,
    this.source,
    this.prompt,
  }) : assert(options == null || source == null);
}

class XlsxSheet {
  final String name;
  final List<List<XlsxCell>> rows;

  /// Width of each column, in characters. These columns also default to
  /// [XlsxStyle.text], so whatever is typed into their empty cells stays text.
  final List<double> columnWidths;
  final List<XlsxValidation> validations;
  final bool freezeTopRow;
  final bool hidden;

  const XlsxSheet({
    required this.name,
    required this.rows,
    this.columnWidths = const [],
    this.validations = const [],
    this.freezeTopRow = false,
    this.hidden = false,
  });
}

/// Builds an .xlsx file from [sheets]. The first sheet is the one shown when
/// the file opens, so it can't be hidden.
Uint8List encodeXlsx(List<XlsxSheet> sheets) {
  assert(sheets.isNotEmpty && !sheets.first.hidden);
  final archive = Archive();
  void add(String path, String xml) =>
      archive.addFile(ArchiveFile.string(path, xml));

  add('[Content_Types].xml', _contentTypesXml(sheets.length));
  add('_rels/.rels', _rootRelsXml);
  add('xl/workbook.xml', _workbookXml(sheets));
  add('xl/_rels/workbook.xml.rels', _workbookRelsXml(sheets.length));
  add('xl/styles.xml', _stylesXml);
  for (var i = 0; i < sheets.length; i++) {
    add(
      'xl/worksheets/sheet${i + 1}.xml',
      _worksheetXml(sheets[i], selected: i == 0),
    );
  }
  return ZipEncoder().encodeBytes(archive, modified: DateTime.now());
}

/// A worksheet row that has at least one value: its one-based row [number]
/// and the cell texts by column ('' for blank cells).
class XlsxRow {
  final int number;
  final List<String> cells;

  const XlsxRow(this.number, this.cells);

  String cell(int column) => column < cells.length ? cells[column] : '';
}

class XlsxTable {
  final String sheetName;
  final List<XlsxRow> rows;

  /// Whether date serials count from 1904 (old Mac Excel files) — pass it on
  /// to [xlsxSerialToDate].
  final bool date1904;

  const XlsxTable(this.sheetName, this.rows, {this.date1904 = false});
}

/// Reads the sheet named [sheetName] (ignoring case) — or the first visible
/// sheet if no sheet has that name — as text rows. Whole numbers come back
/// without Excel's ".0" or exponent ("9.876543210E9" → "9876543210"); dates
/// come back as their serial number (see [xlsxSerialToDate]). Only the first
/// [_maxColumns] columns are read.
///
/// Throws a [FormatException] when [bytes] isn't an .xlsx workbook, which
/// includes legacy .xls files and renamed CSVs.
XlsxTable decodeXlsx(Uint8List bytes, {String? sheetName}) {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw const FormatException('Not an .xlsx file');
  }

  XmlDocument? part(String path) {
    final file = archive.findFile(path);
    if (file == null || !file.isFile) return null;
    try {
      return XmlDocument.parse(utf8.decode(file.content, allowMalformed: true));
    } on XmlException {
      throw FormatException('Damaged workbook part: $path');
    }
  }

  final workbookPath =
      _relationships(part('_rels/.rels'), '')
          .where((r) => r.type.endsWith('/officeDocument'))
          .map((r) => r.target)
          .firstOrNull ??
      'xl/workbook.xml';
  final workbook = part(workbookPath);
  if (workbook == null) throw const FormatException('Not an .xlsx file');

  final slash = workbookPath.lastIndexOf('/');
  final workbookDir = slash < 0 ? '' : workbookPath.substring(0, slash);
  final relsPath =
      '${workbookDir.isEmpty ? '' : '$workbookDir/'}_rels/'
      '${workbookPath.substring(slash + 1)}.rels';
  final rels = _relationships(part(relsPath), workbookDir);

  final sharedStringsPath = rels
      .where((r) => r.type.endsWith('/sharedStrings'))
      .map((r) => r.target)
      .firstOrNull;
  final sharedStringsDoc = sharedStringsPath == null
      ? null
      : part(sharedStringsPath);
  final sharedStrings = <String>[
    if (sharedStringsDoc != null)
      for (final si in sharedStringsDoc.findAllElements('si', namespace: '*'))
        _richText(si),
  ];

  final sheets = [
    for (final sheet in workbook.findAllElements('sheet', namespace: '*'))
      (
        name: sheet.getAttribute('name') ?? '',
        relId: sheet.getAttribute('id', namespace: '*'),
        hidden: (sheet.getAttribute('state') ?? 'visible') != 'visible',
      ),
  ];
  if (sheets.isEmpty) throw const FormatException('The workbook has no sheets');
  final wanted = sheetName?.toLowerCase();
  final sheet =
      sheets.where((s) => s.name.toLowerCase() == wanted).firstOrNull ??
      sheets.where((s) => !s.hidden).firstOrNull ??
      sheets.first;
  final sheetPath = rels
      .where((r) => r.id == sheet.relId)
      .map((r) => r.target)
      .firstOrNull;
  final sheetDoc = sheetPath == null ? null : part(sheetPath);
  if (sheetDoc == null) {
    throw FormatException('Sheet "${sheet.name}" is missing');
  }

  final rows = <XlsxRow>[];
  var lastRowNumber = 0;
  for (final row in sheetDoc.findAllElements('row', namespace: '*')) {
    final number =
        int.tryParse(row.getAttribute('r') ?? '') ?? lastRowNumber + 1;
    lastRowNumber = number;

    final cells = <String>[];
    var lastColumn = -1;
    for (final cell in row.findElements('c', namespace: '*')) {
      final ref = cell.getAttribute('r');
      final parsed = ref == null ? -1 : _columnIndex(ref);
      final column = parsed >= 0 ? parsed : lastColumn + 1;
      lastColumn = column;
      if (column >= _maxColumns) continue;

      final value = _cellText(cell, sharedStrings);
      if (value.trim().isEmpty) continue;
      if (column < cells.length) {
        cells[column] = value;
      } else {
        cells
          ..addAll(List.filled(column - cells.length, ''))
          ..add(value);
      }
    }
    if (cells.isNotEmpty) rows.add(XlsxRow(number, cells));
  }

  final workbookPr = workbook
      .findAllElements('workbookPr', namespace: '*')
      .firstOrNull;
  final date1904 = const {
    '1',
    'true',
  }.contains(workbookPr?.getAttribute('date1904')?.toLowerCase());

  return XlsxTable(sheet.name, rows, date1904: date1904);
}

/// The calendar date (local midnight) of an Excel date serial number.
DateTime xlsxSerialToDate(num serial, {bool date1904 = false}) {
  // Counting the 1900 system from 30 Dec 1899 absorbs Excel's phantom
  // 29 Feb 1900, so every date from March 1900 on comes out right.
  final epoch = date1904 ? DateTime.utc(1904) : DateTime.utc(1899, 12, 30);
  final day = epoch.add(Duration(days: serial.floor()));
  return DateTime(day.year, day.month, day.day);
}

// ─── Writing ──────────────────────────────────────────────────────────────

const _xmlDeclaration =
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n';
const _mainNs = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
const _docRelNs =
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
const _pkgRelNs =
    'http://schemas.openxmlformats.org/package/2006/relationships';

const _rootRelsXml =
    '$_xmlDeclaration'
    '<Relationships xmlns="$_pkgRelNs">'
    '<Relationship Id="rId1" Type="$_docRelNs/officeDocument" '
    'Target="xl/workbook.xml"/>'
    '</Relationships>';

// cellXfs: 0 is the workbook default, then one entry per XlsxStyle (in
// xfId order). numFmtId 49 is Excel's built-in "@" (Text) format.
const _stylesXml =
    '$_xmlDeclaration'
    '<styleSheet xmlns="$_mainNs">'
    '<numFmts count="1">'
    '<numFmt numFmtId="164" formatCode="dd-mmm-yyyy"/>'
    '</numFmts>'
    '<fonts count="4">'
    '<font><sz val="11"/><name val="Calibri"/><family val="2"/></font>'
    '<font><b/><sz val="11"/><name val="Calibri"/><family val="2"/></font>'
    '<font><b/><sz val="14"/><name val="Calibri"/><family val="2"/></font>'
    '<font><b/><color rgb="FFFFFFFF"/><sz val="11"/><name val="Calibri"/>'
    '<family val="2"/></font>'
    '</fonts>'
    '<fills count="6">'
    '<fill><patternFill patternType="none"/></fill>'
    '<fill><patternFill patternType="gray125"/></fill>'
    '<fill><patternFill patternType="solid"><fgColor rgb="FFE7E6E6"/>'
    '<bgColor indexed="64"/></patternFill></fill>'
    '<fill><patternFill patternType="solid"><fgColor rgb="FFFFE699"/>'
    '<bgColor indexed="64"/></patternFill></fill>'
    '<fill><patternFill patternType="solid"><fgColor rgb="FFFF852F"/>'
    '<bgColor indexed="64"/></patternFill></fill>'
    '<fill><patternFill patternType="solid"><fgColor rgb="FFFFEAD9"/>'
    '<bgColor indexed="64"/></patternFill></fill>'
    '</fills>'
    '<borders count="2">'
    '<border><left/><right/><top/><bottom/><diagonal/></border>'
    '<border>'
    '<left style="thin"><color rgb="FFBFBFBF"/></left>'
    '<right style="thin"><color rgb="FFBFBFBF"/></right>'
    '<top style="thin"><color rgb="FFBFBFBF"/></top>'
    '<bottom style="thin"><color rgb="FFBFBFBF"/></bottom>'
    '<diagonal/>'
    '</border>'
    '</borders>'
    '<cellStyleXfs count="1">'
    '<xf numFmtId="0" fontId="0" fillId="0" borderId="0"/>'
    '</cellStyleXfs>'
    '<cellXfs count="13">'
    '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
    '<xf numFmtId="49" fontId="0" fillId="0" borderId="0" xfId="0" '
    'applyNumberFormat="1"/>'
    '<xf numFmtId="49" fontId="1" fillId="2" borderId="1" xfId="0" '
    'applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1" '
    'applyAlignment="1"><alignment vertical="center" wrapText="1"/></xf>'
    '<xf numFmtId="49" fontId="1" fillId="3" borderId="1" xfId="0" '
    'applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1" '
    'applyAlignment="1"><alignment vertical="center" wrapText="1"/></xf>'
    '<xf numFmtId="49" fontId="0" fillId="0" borderId="0" xfId="0" '
    'applyNumberFormat="1" applyAlignment="1">'
    '<alignment vertical="top" wrapText="1"/></xf>'
    '<xf numFmtId="49" fontId="2" fillId="0" borderId="0" xfId="0" '
    'applyNumberFormat="1" applyFont="1"/>'
    '<xf numFmtId="2" fontId="0" fillId="0" borderId="0" xfId="0" '
    'applyNumberFormat="1"/>'
    '<xf numFmtId="1" fontId="0" fillId="0" borderId="0" xfId="0" '
    'applyNumberFormat="1"/>'
    '<xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" '
    'applyNumberFormat="1"/>'
    '<xf numFmtId="49" fontId="3" fillId="4" borderId="1" xfId="0" '
    'applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1" '
    'applyAlignment="1"><alignment horizontal="center" vertical="center" '
    'wrapText="1"/></xf>'
    '<xf numFmtId="49" fontId="1" fillId="5" borderId="1" xfId="0" '
    'applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1" '
    'applyAlignment="1"><alignment vertical="center" wrapText="1"/></xf>'
    '<xf numFmtId="2" fontId="1" fillId="5" borderId="1" xfId="0" '
    'applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1"/>'
    '<xf numFmtId="1" fontId="1" fillId="5" borderId="1" xfId="0" '
    'applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1"/>'
    '</cellXfs>'
    '<cellStyles count="1">'
    '<cellStyle name="Normal" xfId="0" builtinId="0"/>'
    '</cellStyles>'
    '</styleSheet>';

String _contentTypesXml(int sheetCount) {
  final xml = StringBuffer(_xmlDeclaration)
    ..write(
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" '
      'ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/xl/workbook.xml" ContentType="application/'
      'vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
      '<Override PartName="/xl/styles.xml" ContentType="application/'
      'vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>',
    );
  for (var i = 1; i <= sheetCount; i++) {
    xml.write(
      '<Override PartName="/xl/worksheets/sheet$i.xml" ContentType="application/'
      'vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>',
    );
  }
  xml.write('</Types>');
  return xml.toString();
}

String _workbookXml(List<XlsxSheet> sheets) {
  final xml = StringBuffer(_xmlDeclaration)
    ..write('<workbook xmlns="$_mainNs" xmlns:r="$_docRelNs">')
    ..write('<bookViews><workbookView activeTab="0"/></bookViews><sheets>');
  for (var i = 0; i < sheets.length; i++) {
    final state = sheets[i].hidden ? ' state="hidden"' : '';
    xml.write(
      '<sheet name="${_escape(sheets[i].name)}" sheetId="${i + 1}"$state '
      'r:id="rId${i + 1}"/>',
    );
  }
  xml.write('</sheets></workbook>');
  return xml.toString();
}

String _workbookRelsXml(int sheetCount) {
  final xml = StringBuffer(_xmlDeclaration)
    ..write('<Relationships xmlns="$_pkgRelNs">');
  for (var i = 1; i <= sheetCount; i++) {
    xml.write(
      '<Relationship Id="rId$i" Type="$_docRelNs/worksheet" '
      'Target="worksheets/sheet$i.xml"/>',
    );
  }
  xml
    ..write(
      '<Relationship Id="rId${sheetCount + 1}" Type="$_docRelNs/styles" '
      'Target="styles.xml"/>',
    )
    ..write('</Relationships>');
  return xml.toString();
}

String _worksheetXml(XlsxSheet sheet, {required bool selected}) {
  final xml = StringBuffer(_xmlDeclaration)
    ..write('<worksheet xmlns="$_mainNs" xmlns:r="$_docRelNs">')
    ..write('<sheetViews><sheetView workbookViewId="0"')
    ..write(selected ? ' tabSelected="1">' : '>');
  if (sheet.freezeTopRow) {
    xml.write(
      '<pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" '
      'state="frozen"/><selection pane="bottomLeft" activeCell="A2" '
      'sqref="A2"/>',
    );
  }
  xml.write('</sheetView></sheetViews>');

  if (sheet.columnWidths.isNotEmpty) {
    xml.write('<cols>');
    for (var i = 0; i < sheet.columnWidths.length; i++) {
      xml.write(
        '<col min="${i + 1}" max="${i + 1}" width="${sheet.columnWidths[i]}" '
        'style="${XlsxStyle.text.xfId}" customWidth="1"/>',
      );
    }
    xml.write('</cols>');
  }

  xml.write('<sheetData>');
  for (var r = 0; r < sheet.rows.length; r++) {
    xml.write('<row r="${r + 1}">');
    final cells = sheet.rows[r];
    for (var c = 0; c < cells.length; c++) {
      final cell = cells[c];
      final ref = '${_columnLetters(c)}${r + 1}';
      if (cell.value.isEmpty) {
        xml.write('<c r="$ref" s="${cell.style.xfId}"/>');
      } else if (cell.isNumber) {
        xml.write(
          '<c r="$ref" s="${cell.style.xfId}"><v>${cell.value}</v></c>',
        );
      } else {
        xml.write(
          '<c r="$ref" s="${cell.style.xfId}" t="inlineStr"><is>'
          '<t xml:space="preserve">${_escape(cell.value)}</t></is></c>',
        );
      }
    }
    xml.write('</row>');
  }
  xml.write('</sheetData>');

  if (sheet.validations.isNotEmpty) {
    xml.write('<dataValidations count="${sheet.validations.length}">');
    for (final v in sheet.validations) {
      final column = _columnLetters(v.column);
      final range = '$column${v.firstRow}:$column${v.lastRow}';
      final list =
          v.source ?? (v.options == null ? null : '"${v.options!.join(',')}"');
      xml.write(
        list == null
            ? '<dataValidation allowBlank="1"'
            : '<dataValidation type="list" allowBlank="1" '
                  'showErrorMessage="1" errorTitle="Invalid value" '
                  'error="Pick a value from the list."',
      );
      if (v.prompt case final prompt?) {
        // Excel rejects input messages longer than 255 characters.
        final text = prompt.length > 255 ? prompt.substring(0, 255) : prompt;
        xml.write(' showInputMessage="1" prompt="${_escape(text)}"');
      }
      xml.write(' sqref="$range">');
      if (list != null) xml.write('<formula1>${_escape(list)}</formula1>');
      xml.write('</dataValidation>');
    }
    xml.write('</dataValidations>');
  }

  xml.write(
    '<pageMargins left="0.7" right="0.7" top="0.75" bottom="0.75" '
    'header="0.3" footer="0.3"/></worksheet>',
  );
  return xml.toString();
}

/// Escapes text for XML content and attributes, dropping control characters
/// that XML 1.0 can't represent at all.
String _escape(String value) => value
    .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

/// 0 → A, 25 → Z, 26 → AA.
String _columnLetters(int index) {
  var n = index + 1;
  var letters = '';
  while (n > 0) {
    final remainder = (n - 1) % 26;
    letters = String.fromCharCode(65 + remainder) + letters;
    n = (n - 1) ~/ 26;
  }
  return letters;
}

// ─── Reading ──────────────────────────────────────────────────────────────

/// Columns past this are ignored, so a stray value far to the right can't
/// blow up every row it's in.
const _maxColumns = 256;

/// Zero-based column of a cell reference ("C7" → 2), or -1 without letters.
int _columnIndex(String ref) {
  var index = 0;
  for (final unit in ref.toUpperCase().codeUnits) {
    if (unit < 65 || unit > 90) break;
    index = index * 26 + (unit - 64);
  }
  return index - 1;
}

/// Relationships of a `.rels` part, with targets resolved against [baseDir]
/// into archive paths.
List<({String id, String type, String target})> _relationships(
  XmlDocument? rels,
  String baseDir,
) {
  if (rels == null) return const [];
  return [
    for (final rel in rels.findAllElements('Relationship', namespace: '*'))
      (
        id: rel.getAttribute('Id') ?? '',
        type: rel.getAttribute('Type') ?? '',
        target: _resolvePath(baseDir, rel.getAttribute('Target') ?? ''),
      ),
  ];
}

String _resolvePath(String baseDir, String target) {
  if (target.startsWith('/')) return target.substring(1);
  final parts = <String>[];
  for (final part in [...baseDir.split('/'), ...target.split('/')]) {
    if (part == '..') {
      if (parts.isNotEmpty) parts.removeLast();
    } else if (part.isNotEmpty && part != '.') {
      parts.add(part);
    }
  }
  return parts.join('/');
}

String _cellText(XmlElement cell, List<String> sharedStrings) {
  String value() =>
      cell.findElements('v', namespace: '*').firstOrNull?.innerText ?? '';

  switch (cell.getAttribute('t')) {
    case 's':
      final index = int.tryParse(value().trim());
      return index != null && index >= 0 && index < sharedStrings.length
          ? sharedStrings[index]
          : '';
    case 'inlineStr':
      final inline = cell.findElements('is', namespace: '*').firstOrNull;
      return inline == null ? '' : _richText(inline);
    case 'b':
      return value().trim() == '1' ? 'TRUE' : 'FALSE';
    case 'e':
      // Error values (#N/A, #REF!…) carry nothing usable.
      return '';
    case 'str':
    case 'd':
      return value();
    default:
      return _numberText(value().trim());
  }
}

/// Text of a shared/inline string, skipping phonetic (`rPh`) runs.
String _richText(XmlElement element) => element
    .findAllElements('t', namespace: '*')
    .where((t) => t.parentElement?.name.local != 'rPh')
    .map((t) => t.innerText)
    .join();

String _numberText(String raw) {
  final number = num.tryParse(raw);
  if (number == null || (number is double && !number.isFinite)) return raw;
  if (number == number.truncate() && number.abs() < 1e15) {
    return number.truncate().toString();
  }
  return raw;
}
