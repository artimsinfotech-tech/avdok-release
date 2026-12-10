import 'dart:convert';
import 'dart:typed_data';

import '../../../../services/xlsx_service.dart';
import 'gst_core.dart';
import 'gst_returns.dart';

// ─────────────────────────────────────────────────────────────────────────────
// GSTR-1 exports.
//
//  • JSON  — the structure of the GST offline-tool file (GST3.2.4): gstin, fp,
//            version, b2b, cdnr, b2cs, exp, hsn, nil, doc_issue.
//  • Excel — the GSTR-1 offline-tool workbook: the same sheet names, column
//            headers and summary rows, so the CA can import it as it is.
// ─────────────────────────────────────────────────────────────────────────────

// ── JSON ────────────────────────────────────────────────────────────────────

/// Pretty-prints [v] like the offline tool does: two-space indent, money and
/// rates with two decimals, whole numbers (serials, counts) as integers.
String _encode(Object? v, [int depth = 0]) {
  final pad = '  ' * depth;
  final pad1 = '  ' * (depth + 1);
  if (v == null) return 'null';
  if (v is String) return jsonEncode(v);
  if (v is bool) return v.toString();
  if (v is int) return v.toString();
  if (v is double) return v.toStringAsFixed(2);
  if (v is Map) {
    if (v.isEmpty) return '{}';
    final items = [
      for (final e in v.entries)
        '$pad1${jsonEncode(e.key)}: ${_encode(e.value, depth + 1)}',
    ];
    return '{\n${items.join(',\n')}\n$pad}';
  }
  if (v is List) {
    if (v.isEmpty) return '[]';
    final items = [for (final e in v) '$pad1${_encode(e, depth + 1)}'];
    return '[\n${items.join(',\n')}\n$pad]';
  }
  return jsonEncode(v.toString());
}

/// `dd-MM-yyyy`, the date format of the JSON file.
String _jsonDate(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';

/// Tax amounts of a rate group in the shape the offline tool writes:
/// inter-State carries iamt, intra-State carries camt + samt.
Map<String, Object> _itemDetail(RateGroup g, {required bool inter}) => {
  'rt': g.rate,
  'txval': g.taxable,
  if (inter) 'iamt': g.igst else ...{'camt': g.cgst, 'samt': g.sgst},
  'csamt': g.cess,
};

/// The GSTR-1 JSON file for [g].
///
/// The offline tool also writes a `hash` (a checksum it computes itself);
/// it is left out here — the portal / tool recalculates it on import.
String buildGstr1Json(Gstr1 g) {
  // b2b — grouped by recipient GSTIN.
  final byCtin = <String, List<Gstr1Invoice>>{};
  for (final inv in [...g.b2b, ...g.b2bRcm]) {
    byCtin.putIfAbsent(inv.ctin!, () => []).add(inv);
  }
  final ctins = byCtin.keys.toList()..sort();
  final b2b = [
    for (final c in ctins)
      {
        'ctin': c,
        'inv': [
          for (final inv in byCtin[c]!)
            {
              'inum': inv.number,
              'idt': _jsonDate(inv.date),
              'val': inv.value,
              'pos': inv.pos,
              'rchrg': inv.reverseCharge ? 'Y' : 'N',
              'inv_typ': 'R',
              'itms': [
                for (var i = 0; i < inv.groups.length; i++)
                  {
                    'num': i + 1,
                    'itm_det': _itemDetail(
                      inv.groups[i],
                      inter: inv.pos != g.firmState,
                    ),
                  },
              ],
            },
        ],
      },
  ];

  // b2cl — grouped by place of supply.
  final byPos = <String, List<Gstr1Invoice>>{};
  for (final inv in g.b2cl) {
    byPos.putIfAbsent(inv.pos, () => []).add(inv);
  }
  final poses = byPos.keys.toList()..sort();
  final b2cl = [
    for (final p in poses)
      {
        'pos': p,
        'inv': [
          for (final inv in byPos[p]!)
            {
              'inum': inv.number,
              'idt': _jsonDate(inv.date),
              'val': inv.value,
              'itms': [
                for (var i = 0; i < inv.groups.length; i++)
                  {
                    'num': i + 1,
                    'itm_det': {
                      'rt': inv.groups[i].rate,
                      'txval': inv.groups[i].taxable,
                      'iamt': inv.groups[i].igst,
                      'csamt': inv.groups[i].cess,
                    },
                  },
              ],
            },
        ],
      },
  ];

  final b2cs = [
    for (final r in g.b2cs)
      {
        'sply_ty': r.inter ? 'INTER' : 'INTRA',
        'rt': r.rate,
        'typ': 'OE',
        'pos': r.pos,
        'txval': r.group.taxable,
        if (r.inter)
          'iamt': r.group.igst
        else ...{
          'camt': r.group.cgst,
          'samt': r.group.sgst,
        },
        'csamt': r.group.cess,
      },
  ];

  List<Map<String, Object>> hsnJson(List<Gstr1HsnRow> rows) => [
    for (var i = 0; i < rows.length; i++)
      {
        'num': i + 1,
        'hsn_sc': rows[i].hsn,
        'desc': rows[i].description,
        'uqc': rows[i].uqc,
        'qty': rows[i].qty,
        'rt': rows[i].rate,
        'txval': rows[i].taxable,
        'iamt': rows[i].igst,
        'camt': rows[i].cgst,
        'samt': rows[i].sgst,
        'csamt': 0.0,
      },
  ];

  final e = g.exempt;
  Map<String, Object> nil(String ty, double expt) => {
    'sply_ty': ty,
    'expt_amt': expt,
    'nil_amt': 0.0,
    'ngsup_amt': 0.0,
  };

  final doc = <String, Object>{
    'gstin': g.gstin,
    'fp': g.period.fp,
    'version': 'GST3.2.4',
    'b2b': b2b,
    if (b2cl.isNotEmpty) 'b2cl': b2cl,
    'cdnr': const <Object>[],
    'b2cs': b2cs,
    'exp': const <Object>[],
    if (g.hsn.isNotEmpty)
      'hsn': {
        if (g.hsnB2b.isNotEmpty) 'hsn_b2b': hsnJson(g.hsnB2b),
        if (g.hsnB2c.isNotEmpty) 'hsn_b2c': hsnJson(g.hsnB2c),
      },
    'nil': {
      'inv': [
        nil('INTRB2B', e.interB2b),
        nil('INTRAB2B', e.intraB2b),
        nil('INTRB2C', e.interB2c),
        nil('INTRAB2C', e.intraB2c),
      ],
    },
    if (g.docs.isNotEmpty)
      'doc_issue': {
        'doc_det': [
          {
            'doc_num': 1,
            'doc_typ': 'Invoices for outward supply',
            'docs': [
              for (var i = 0; i < g.docs.length; i++)
                {
                  'num': i + 1,
                  'from': g.docs[i].from,
                  'to': g.docs[i].to,
                  'totnum': g.docs[i].total,
                  'cancel': g.docs[i].cancelled,
                  'net_issue': g.docs[i].netIssued,
                },
            ],
          },
        ],
      },
  };
  return '${_encode(doc)}\n';
}

// ── Excel (GSTR-1 offline-tool workbook) ────────────────────────────────────

class _SheetSpec {
  final String name;
  final String title;

  /// Extra captions on row 1: column → text ("Original details", "HELP").
  final Map<int, String> row1;

  /// Summary captions on row 2, column → label; values go to row 3.
  final Map<int, String> summary;
  final List<String> headers;

  const _SheetSpec(
    this.name,
    this.title,
    this.row1,
    this.summary,
    this.headers,
  );
}

// Column indexes are zero-based: A=0 … M=12 … O=14.
const List<_SheetSpec> _specs = [
  _SheetSpec(
    'b2b,sez,de',
    'Summary For B2B, SEZ, DE (4A, 4B, 6B, 6C)',
    {12: 'HELP'},
    {
      0: 'No. of Recipients',
      2: 'No. of Invoices',
      4: 'Total Invoice Value',
      11: 'Total Taxable Value',
      12: 'Total Cess',
    },
    [
      'GSTIN/UIN of Recipient',
      'Receiver Name',
      'Invoice Number',
      'Invoice date',
      'Invoice Value',
      'Place Of Supply',
      'Reverse Charge',
      'Applicable % of Tax Rate',
      'Invoice Type',
      'E-Commerce GSTIN',
      'Rate',
      'Taxable Value',
      'Cess Amount',
    ],
  ),
  _SheetSpec(
    'b2ba',
    'Summary For B2BA',
    {1: 'Original details', 4: 'Revised Details', 14: 'HELP'},
    {
      0: 'No. of Recipients',
      2: 'No. of Invoices',
      6: 'Total Invoice Value',
      13: 'Total Taxable Value',
      14: 'Total Cess',
    },
    [
      'GSTIN/UIN of Recipient',
      'Receiver Name',
      'Original Invoice Number',
      'Original Invoice date',
      'Revised Invoice Number',
      'Revised Invoice date',
      'Invoice Value',
      'Place Of Supply',
      'Reverse Charge',
      'Applicable % of Tax Rate',
      'Invoice Type',
      'E-Commerce GSTIN',
      'Rate',
      'Taxable Value',
      'Cess Amount',
    ],
  ),
  _SheetSpec(
    'b2cl',
    'Summary For B2CL(5)',
    {8: 'HELP'},
    {
      0: 'No. of Invoices',
      // The template has value cells here but no caption text.
      2: '',
      6: '',
      7: '',
    },
    [
      'Invoice Number',
      'Invoice date',
      'Invoice Value',
      'Place Of Supply',
      'Applicable % of Tax Rate',
      'Rate',
      'Taxable Value',
      'Cess Amount',
      'E-Commerce GSTIN',
    ],
  ),
  _SheetSpec(
    'b2cla',
    'Summary For B2CLA',
    {1: 'Original details', 4: 'Revised Details', 10: 'HELP'},
    {
      0: 'No. of Invoices',
      5: 'Total Inv Value',
      8: 'Total Taxable Value',
      9: 'Total Cess',
    },
    [
      'Original Invoice Number',
      'Original Invoice date',
      'Original Place Of Supply',
      'Revised Invoice Number',
      'Revised Invoice date',
      'Invoice Value',
      'Applicable % of Tax Rate',
      'Rate',
      'Taxable Value',
      'Cess Amount',
      'E-Commerce GSTIN',
    ],
  ),
  _SheetSpec(
    'b2cs',
    'Summary For B2CS(7)',
    {6: 'HELP'},
    {4: 'Total Taxable  Value', 5: 'Total Cess'},
    [
      'Type',
      'Place Of Supply',
      'Applicable % of Tax Rate',
      'Rate',
      'Taxable Value',
      'Cess Amount',
      'E-Commerce GSTIN',
    ],
  ),
  _SheetSpec(
    'b2csa',
    'Summary For B2CSA',
    {1: 'Original details', 2: 'Revised details', 8: 'HELP'},
    {6: 'Total Taxable  Value', 7: 'Total Cess'},
    [
      'Financial Year',
      'Original Month',
      'Place Of Supply',
      'Type',
      'Applicable % of Tax Rate',
      'Rate',
      'Taxable Value',
      'Cess Amount',
      'E-Commerce GSTIN',
    ],
  ),
  _SheetSpec(
    'cdnr',
    'Summary For CDNR(9B)',
    {12: 'HELP'},
    {
      0: 'No. of Recipients',
      2: 'No. of Notes',
      8: 'Total Note Value',
      11: 'Total Taxable Value',
      12: 'Total Cess',
    },
    [
      'GSTIN/UIN of Recipient',
      'Receiver Name',
      'Note Number',
      'Note Date',
      'Note Type',
      'Place Of Supply',
      'Reverse Charge',
      'Note Supply Type',
      'Note Value',
      'Applicable % of Tax Rate',
      'Rate',
      'Taxable Value',
      'Cess Amount',
    ],
  ),
  _SheetSpec(
    'cdnra',
    'Summary For CDNRA',
    {1: 'Original details', 4: 'Revised details', 14: 'HELP'},
    {
      0: 'No. of Recipients',
      2: 'No. of Notes/Vouchers',
      10: 'Total Note Value',
      13: 'Total Taxable Value',
      14: 'Total Cess',
    },
    [
      'GSTIN/UIN of Recipient',
      'Receiver Name',
      'Original Note Number',
      'Original Note Date',
      'Revised Note Number',
      'Revised Note Date',
      'Note Type',
      'Place Of Supply',
      'Reverse Charge',
      'Note Supply Type',
      'Note Value',
      'Applicable % of Tax Rate',
      'Rate',
      'Taxable Value',
      'Cess Amount',
    ],
  ),
  _SheetSpec(
    'cdnur',
    'Summary For CDNUR(9B)',
    {9: 'HELP'},
    {
      1: 'No. of Notes/Vouchers',
      5: 'Total Note Value',
      8: 'Total Taxable Value',
      9: 'Total Cess',
    },
    [
      'UR Type',
      'Note Number',
      'Note Date',
      'Note Type',
      'Place Of Supply',
      'Note Value',
      'Applicable % of Tax Rate',
      'Rate',
      'Taxable Value',
      'Cess Amount',
    ],
  ),
  _SheetSpec(
    'cdnura',
    'Summary For CDNURA',
    {1: 'Original details', 3: 'Revised details', 11: 'HELP'},
    {
      1: 'No. of Notes/Vouchers',
      7: 'Total Note Value',
      10: 'Total Taxable Value',
      11: 'Total Cess',
    },
    [
      'UR Type',
      'Original Note Number',
      'Original Note Date',
      'Revised Note Number',
      'Revised Note Date',
      'Note Type',
      'Place Of Supply',
      'Note Value',
      'Applicable % of Tax Rate',
      'Rate',
      'Taxable Value',
      'Cess Amount',
    ],
  ),
  _SheetSpec(
    'exp',
    'Summary For EXP(6)',
    {9: 'HELP'},
    {
      1: 'No. of Invoices',
      3: 'Total Invoice Value',
      5: 'No. of Shipping Bill',
      9: 'Total Taxable Value',
    },
    [
      'Export Type',
      'Invoice Number',
      'Invoice date',
      'Invoice Value',
      'Port Code',
      'Shipping Bill Number',
      'Shipping Bill Date',
      'Rate',
      'Taxable Value',
      'Cess Amount',
    ],
  ),
  _SheetSpec(
    'expa',
    'Summary For EXPA',
    {1: 'Original details', 3: 'Revised details', 11: 'HELP'},
    {
      1: 'No. of Invoices',
      5: 'Total Invoice Value',
      7: 'No. of Shipping Bill',
      10: 'Total Taxable Value',
      11: 'Total Cess',
    },
    [
      'Export Type',
      'Original Invoice Number',
      'Original Invoice date',
      'Revised Invoice Number',
      'Revised Invoice date',
      'Invoice Value',
      'Port Code',
      'Shipping Bill Number',
      'Shipping Bill Date',
      'Rate',
      'Taxable Value',
      'Cess Amount',
    ],
  ),
  _SheetSpec(
    'at',
    'Summary For Advance Received (11B) ',
    {4: 'HELP'},
    {3: 'Total Advance Received', 4: 'Total Cess'},
    [
      'Place Of Supply',
      'Applicable % of Tax Rate',
      'Rate',
      'Gross Advance Received',
      'Cess Amount',
    ],
  ),
  _SheetSpec(
    'ata',
    'Summary For Amended Tax Liability(Advance Received) ',
    {1: 'Original details', 3: 'Revised details', 6: 'HELP'},
    {5: 'Total Advance Received', 6: 'Total Cess'},
    [
      'Financial Year',
      'Original Month',
      'Original Place Of Supply',
      'Applicable % of Tax Rate',
      'Rate',
      'Gross Advance Received',
      'Cess Amount',
    ],
  ),
  _SheetSpec(
    'atadj',
    'Summary For Advance Adjusted (11B) ',
    {4: 'HELP'},
    {3: 'Total Advance Adjusted', 4: 'Total Cess'},
    [
      'Place Of Supply',
      'Applicable % of Tax Rate',
      'Rate',
      'Gross Advance Adjusted',
      'Cess Amount',
    ],
  ),
  _SheetSpec(
    'atadja',
    'Summary For Amendement Of Adjustment Advances',
    {1: 'Original details', 3: 'Revised details', 6: 'HELP'},
    {5: 'Total Advance Adjusted', 6: 'Total Cess'},
    [
      'Financial Year',
      'Original Month',
      'Original Place Of Supply',
      'Applicable % of Tax Rate',
      'Rate',
      'Gross Advance Adjusted',
      'Cess Amount',
    ],
  ),
  _SheetSpec(
    'exemp',
    'Summary For Nil rated, exempted and non GST outward supplies (8)',
    {3: 'HELP'},
    {
      1: 'Total Nil Rated Supplies',
      2: 'Total Exempted Supplies',
      3: 'Total Non-GST Supplies',
    },
    [
      'Description',
      'Nil Rated Supplies',
      'Exempted(other than nil rated/non GST supply)',
      'Non-GST Supplies',
    ],
  ),
  _SheetSpec(
    'hsn(b2b)',
    'Summary For HSN(12)',
    {10: 'HELP'},
    {
      0: 'No. of HSN',
      4: 'Total Value',
      6: 'Total Taxable Value',
      7: 'Total Integrated Tax',
      8: 'Total Central Tax',
      9: 'Total State/UT Tax',
      10: 'Total Cess',
    },
    [
      'HSN',
      'Description',
      'UQC',
      'Total Quantity',
      'Total Value',
      'Rate',
      'Taxable Value',
      'Integrated Tax Amount',
      'Central Tax Amount',
      'State/UT Tax Amount',
      'Cess Amount',
    ],
  ),
  _SheetSpec(
    'hsn(b2c)',
    'Summary For HSN(12)',
    {10: 'HELP'},
    {
      0: 'No. of HSN',
      4: 'Total Value',
      6: 'Total Taxable Value',
      7: 'Total Integrated Tax',
      8: 'Total Central Tax',
      9: 'Total State/UT Tax',
      10: 'Total Cess',
    },
    [
      'HSN',
      'Description',
      'UQC',
      'Total Quantity',
      'Total Value',
      'Rate',
      'Taxable Value',
      'Integrated Tax Amount',
      'Central Tax Amount',
      'State/UT Tax Amount',
      'Cess Amount',
    ],
  ),
  _SheetSpec(
    'docs',
    'Summary of documents issued during the tax period (13)',
    {4: 'HELP'},
    {3: 'Total Number', 4: 'Total Cancelled'},
    [
      'Nature of Document',
      'Sr. No. From',
      'Sr. No. To',
      'Total Number',
      'Cancelled',
    ],
  ),
];

const XlsxCell _blank = XlsxCell('');

XlsxCell _t(String s) => XlsxCell(s);
XlsxCell _n(double v) => XlsxCell.number(v);
XlsxCell _i(int v) => XlsxCell.number(v.toDouble(), XlsxStyle.integer);
XlsxCell _d(DateTime v) => XlsxCell.date(v);

/// One sheet: title / HELP on row 1, summary labels on row 2, summary values
/// on row 3, column headers on row 4, data from row 5.
XlsxSheet _buildSheet(
  _SheetSpec spec,
  List<List<XlsxCell>> data, {
  Map<int, XlsxCell> summaryValues = const {},
}) {
  final width = spec.headers.length;

  List<XlsxCell> row() => List<XlsxCell>.filled(width, _blank, growable: true);

  final r1 = row()..[0] = XlsxCell(spec.title, XlsxStyle.title);
  spec.row1.forEach((c, text) {
    if (c < width) r1[c] = XlsxCell(text, XlsxStyle.labelAccent);
  });

  final r2l = row();
  spec.summary.forEach((c, text) {
    if (text.isNotEmpty) r2l[c] = XlsxCell(text, XlsxStyle.labelAccent);
  });

  final r3 = row();
  for (final c in spec.summary.keys) {
    r3[c] = summaryValues[c] ?? XlsxCell.number(0, XlsxStyle.numberBold);
  }

  final r4 = [
    for (final h in spec.headers) XlsxCell(h, XlsxStyle.headerAccent),
  ];

  return XlsxSheet(
    name: spec.name,
    rows: [r1, r2l, r3, r4, ...data],
    columnWidths: [
      for (final h in spec.headers) (h.length + 6).clamp(14, 34).toDouble(),
    ],
  );
}

XlsxCell _bold(double v) => XlsxCell.number(v, XlsxStyle.numberBold);
XlsxCell _boldInt(int v) =>
    XlsxCell.number(v.toDouble(), XlsxStyle.integerBold);

/// The GSTR-1 workbook for [g] (the offline-tool template layout).
///
/// [overview] is added as the first sheet ("Help Instruction", the name the
/// template uses) so the CA sees the summary and assumptions first; the tool
/// ignores it on import.
Uint8List buildGstr1Xlsx(Gstr1 g, {List<GstTable> overview = const []}) {
  final sheets = <XlsxSheet>[];

  final help = <List<XlsxCell>>[
    [XlsxCell('GSTR-1  ·  ${g.period.label}', XlsxStyle.title)],
    [
      XlsxCell(
        '${g.firmName.isEmpty ? '' : '${g.firmName}  ·  '}GSTIN ${g.gstin}',
      ),
    ],
    [XlsxCell('Prepared from the invoices in Avdok. Review before filing.')],
    [_blank],
  ];
  for (final t in overview) {
    help.add([XlsxCell(t.title, XlsxStyle.title)]);
    help.add([
      for (final c in t.columns) XlsxCell(c.label, XlsxStyle.headerAccent),
    ]);
    for (final r in t.rows) {
      help.add([for (final c in r) _cellFor(c)]);
    }
    if (t.total != null) {
      help.add([for (final c in t.total!) _totalCellFor(c)]);
    }
    for (final n in t.notes) {
      help.add([XlsxCell('Note: $n')]);
    }
    help.add([_blank]);
  }
  sheets.add(
    XlsxSheet(
      name: 'Help Instruction',
      rows: help,
      columnWidths: const [46, 16, 16, 16, 16, 16, 16, 16, 16],
    ),
  );

  _SheetSpec spec(String name) => _specs.firstWhere((s) => s.name == name);

  // b2b,sez,de — one row per invoice × rate; invoice value repeated.
  {
    final invoices = [...g.b2b, ...g.b2bRcm]
      ..sort((a, b) => a.date.compareTo(b.date));
    final data = <List<XlsxCell>>[];
    var taxable = 0.0, value = 0.0, count = 0;
    final recipients = <String>{};
    for (final inv in invoices) {
      count++;
      value += inv.value;
      recipients.add(inv.ctin!);
      for (final grp in inv.groups) {
        taxable += grp.taxable;
        data.add([
          _t(inv.ctin!),
          _t(inv.party),
          _t(inv.number),
          _d(inv.date),
          _n(inv.value),
          _t(stateLabel(inv.pos)),
          _t(inv.reverseCharge ? 'Y' : 'N'),
          _blank,
          _t('Regular B2B'),
          _blank,
          _n(grp.rate),
          _n(grp.taxable),
          _n(grp.cess),
        ]);
      }
    }
    sheets.add(
      _buildSheet(
        spec('b2b,sez,de'),
        data,
        summaryValues: {
          0: _boldInt(recipients.length),
          2: _boldInt(count),
          4: _bold(r2(value)),
          11: _bold(r2(taxable)),
          12: _bold(0),
        },
      ),
    );
  }

  sheets.add(_buildSheet(spec('b2ba'), const []));

  // b2cl
  {
    final data = <List<XlsxCell>>[];
    var taxable = 0.0, value = 0.0;
    for (final inv in g.b2cl) {
      value += inv.value;
      for (final grp in inv.groups) {
        taxable += grp.taxable;
        data.add([
          _t(inv.number),
          _d(inv.date),
          _n(inv.value),
          _t(stateLabel(inv.pos)),
          _blank,
          _n(grp.rate),
          _n(grp.taxable),
          _n(grp.cess),
          _blank,
        ]);
      }
    }
    sheets.add(
      _buildSheet(
        spec('b2cl'),
        data,
        summaryValues: {
          0: _boldInt(g.b2cl.length),
          2: _bold(r2(value)),
          6: _bold(r2(taxable)),
          7: _bold(0),
        },
      ),
    );
  }

  sheets.add(_buildSheet(spec('b2cla'), const []));

  // b2cs
  {
    final data = [
      for (final r in g.b2cs)
        [
          _t('OE'),
          _t(stateLabel(r.pos)),
          _blank,
          _n(r.rate),
          _n(r.group.taxable),
          _n(r.group.cess),
          _blank,
        ],
    ];
    final taxable = g.b2cs.fold(0.0, (s, r) => s + r.group.taxable);
    sheets.add(
      _buildSheet(
        spec('b2cs'),
        data,
        summaryValues: {4: _bold(r2(taxable)), 5: _bold(0)},
      ),
    );
  }

  for (final name in const [
    'b2csa',
    'cdnr',
    'cdnra',
    'cdnur',
    'cdnura',
    'exp',
    'expa',
    'at',
    'ata',
    'atadj',
    'atadja',
  ]) {
    sheets.add(_buildSheet(spec(name), const []));
  }

  // exemp
  {
    final e = g.exempt;
    List<XlsxCell> row(String label, double exempted) => [
      _t(label),
      _n(0),
      _n(exempted),
      _n(0),
    ];
    sheets.add(
      _buildSheet(
        spec('exemp'),
        [
          row('Inter-State supplies to registered persons', e.interB2b),
          row('Intra-State supplies to registered persons', e.intraB2b),
          row('Inter-State supplies to unregistered persons', e.interB2c),
          row('Intra-State supplies to unregistered persons', e.intraB2c),
        ],
        summaryValues: {1: _bold(0), 2: _bold(e.total), 3: _bold(0)},
      ),
    );
  }

  // hsn(b2b) / hsn(b2c)
  XlsxSheet hsnSheet(String name, List<Gstr1HsnRow> rows) {
    final data = [
      for (final h in rows)
        [
          _t(h.hsn),
          _t(h.description),
          _t('OTH-OTHERS'),
          _n(h.qty),
          _n(h.value),
          _n(h.rate),
          _n(h.taxable),
          _n(h.igst),
          _n(h.cgst),
          _n(h.sgst),
          _n(0),
        ],
    ];
    double sum(double Function(Gstr1HsnRow) f) =>
        r2(rows.fold(0.0, (s, h) => s + f(h)));
    return _buildSheet(
      spec(name),
      data,
      summaryValues: {
        0: _boldInt(rows.length),
        4: _bold(sum((h) => h.value)),
        6: _bold(sum((h) => h.taxable)),
        7: _bold(sum((h) => h.igst)),
        8: _bold(sum((h) => h.cgst)),
        9: _bold(sum((h) => h.sgst)),
        10: _bold(0),
      },
    );
  }

  sheets.add(hsnSheet('hsn(b2b)', g.hsnB2b));
  sheets.add(hsnSheet('hsn(b2c)', g.hsnB2c));

  // docs
  {
    final data = [
      for (final d in g.docs)
        [_t(d.nature), _t(d.from), _t(d.to), _i(d.total), _i(d.cancelled)],
    ];
    sheets.add(
      _buildSheet(
        spec('docs'),
        data,
        summaryValues: {
          3: _boldInt(g.docs.fold<int>(0, (s, d) => s + d.total)),
          4: _boldInt(g.docs.fold<int>(0, (s, d) => s + d.cancelled)),
        },
      ),
    );
  }

  return encodeXlsx(sheets);
}

// ── Generic table workbook (Tax Register, 3B, 9, Audit) ─────────────────────

XlsxCell _cellFor(Object? v) {
  if (v == null) return _blank;
  if (v is int) return XlsxCell.number(v.toDouble(), XlsxStyle.integer);
  if (v is double) return XlsxCell.number(v);
  return XlsxCell(v.toString());
}

XlsxCell _totalCellFor(Object? v) {
  if (v == null) return XlsxCell('', XlsxStyle.labelAccent);
  if (v is int) return XlsxCell.number(v.toDouble(), XlsxStyle.integerBold);
  if (v is double) return XlsxCell.number(v, XlsxStyle.numberBold);
  return XlsxCell(v.toString(), XlsxStyle.labelAccent);
}

String _sheetName(String raw, Set<String> used) {
  var s = raw.replaceAll(RegExp(r'[\[\]:*?/\\]'), ' ').trim();
  if (s.length > 28) s = s.substring(0, 28).trim();
  if (s.isEmpty) s = 'Sheet';
  var name = s;
  var n = 2;
  while (!used.add(name.toLowerCase())) {
    name = '$s $n';
    n++;
  }
  return name;
}

/// One worksheet per table — real numbers, orange header row, bold totals.
Uint8List buildTablesXlsx(List<GstTable> tables) {
  final used = <String>{};
  final sheets = <XlsxSheet>[];
  for (final t in tables) {
    final rows = <List<XlsxCell>>[
      [XlsxCell(t.title, XlsxStyle.title)],
      if (t.subtitle != null) [XlsxCell(t.subtitle!)],
      [_blank],
      [for (final c in t.columns) XlsxCell(c.label, XlsxStyle.headerAccent)],
      for (final r in t.rows) [for (final c in r) _cellFor(c)],
      if (t.total != null) [for (final c in t.total!) _totalCellFor(c)],
      if (t.rows.isEmpty) [XlsxCell(t.emptyText)],
      [_blank],
      for (final n in t.notes) [XlsxCell('Note: $n')],
    ];
    sheets.add(
      XlsxSheet(
        name: _sheetName(t.title, used),
        rows: rows,
        columnWidths: [
          for (final c in t.columns)
            (c.width * 11 + 6).clamp(12, 60).toDouble(),
        ],
      ),
    );
  }
  return encodeXlsx(sheets);
}
