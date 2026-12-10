import 'dart:typed_data';

import '../../../../services/xlsx_service.dart';

class ReportExcelTable {
  final String name;
  final List<String> headers;
  final List<List<Object?>> rows;
  final List<Object?>? totals;
  final List<double> columnWidths;
  final Set<int> emphasizedRows;
  final List<String> notes;

  const ReportExcelTable({
    required this.name,
    required this.headers,
    required this.rows,
    this.totals,
    this.columnWidths = const [],
    this.emphasizedRows = const {},
    this.notes = const [],
  });
}

/// Keeps amounts and dates typed, rather than exporting their on-screen text.
Uint8List buildReportXlsx({
  required String title,
  required List<ReportExcelTable> tables,
  String firmName = '',
  Map<String, Object?> metadata = const {},
  Map<String, num?> summary = const {},
  List<String> notes = const [],
}) {
  final usedNames = <String>{};
  return encodeXlsx([
    for (final table in tables)
      XlsxSheet(
        name: _sheetName(table.name, usedNames),
        columnWidths: table.columnWidths.isNotEmpty
            ? table.columnWidths
            : [
                for (final header in table.headers)
                  (header.length + 8).clamp(18, 44).toDouble(),
              ],
        rows: [
          [XlsxCell(title, XlsxStyle.title)],
          if (firmName.isNotEmpty) [XlsxCell(firmName, XlsxStyle.title)],
          for (final entry in metadata.entries)
            [XlsxCell(entry.key), _cell(entry.value)],
          if (summary.isNotEmpty) ...[
            const [XlsxCell('')],
            const [
              XlsxCell('Summary', XlsxStyle.headerAccent),
              XlsxCell('Value', XlsxStyle.headerAccent),
            ],
            for (final entry in summary.entries)
              [
                XlsxCell(entry.key, XlsxStyle.labelAccent),
                _cell(entry.value, emphasized: true),
              ],
          ],
          const [XlsxCell('')],
          [for (final h in table.headers) XlsxCell(h, XlsxStyle.headerAccent)],
          for (var i = 0; i < table.rows.length; i++)
            [
              for (final value in table.rows[i])
                _cell(value, emphasized: table.emphasizedRows.contains(i)),
            ],
          if (table.totals != null)
            [for (final v in table.totals!) _cell(v, emphasized: true)],
          if (table.rows.isEmpty)
            const [XlsxCell('No entries for this period.')],
          if (notes.isNotEmpty || table.notes.isNotEmpty) ...[
            const [XlsxCell('')],
            for (final note in [...notes, ...table.notes])
              [XlsxCell(note, XlsxStyle.wrapped)],
          ],
        ],
      ),
  ]);
}

XlsxCell _cell(Object? value, {bool emphasized = false}) {
  if (value is DateTime) return XlsxCell.date(value);
  if (value is int) {
    return XlsxCell.number(
      value.toDouble(),
      emphasized ? XlsxStyle.integerBold : XlsxStyle.integer,
    );
  }
  if (value is num) {
    return XlsxCell.number(
      value.toDouble(),
      emphasized ? XlsxStyle.numberBold : XlsxStyle.number,
    );
  }
  return XlsxCell(
    value?.toString() ?? '',
    emphasized ? XlsxStyle.labelAccent : XlsxStyle.wrapped,
  );
}

String _sheetName(String raw, Set<String> used) {
  var base = raw.replaceAll(RegExp(r"[\[\]:*?/\\']"), ' ').trim();
  if (base.isEmpty) base = 'Report';
  if (base.length > 27) base = base.substring(0, 27).trim();
  var name = base;
  var number = 2;
  while (!used.add(name.toLowerCase())) {
    name = '$base ${number++}';
  }
  return name;
}

String reportExcelFileName(String title, {String? subject, String? period}) {
  final base = [
    title,
    if (subject?.trim().isNotEmpty == true) subject!.trim(),
    if (period?.trim().isNotEmpty == true) period!.trim(),
  ].join(' - ').replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_').trim();
  return '${base.length > 180 ? base.substring(0, 180) : base}.xlsx';
}
