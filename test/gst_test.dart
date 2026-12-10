import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Function/generate_gst_pdf.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Function/gst_core.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Function/gst_export.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Function/gst_other_reports.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Function/gst_returns.dart';
import 'package:avdok/database/database.dart';
import 'package:avdok/services/xlsx_service.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;

const _firmGstin = '19AAUCA4952G1Z6'; // West Bengal
const _fy = 2026; // FY 2026-27 → October 2026 is month index 6

Client _client(
  String id,
  String name,
  String state, {
  String? gstin,
  String? source,
  String? refFirm,
}) => Client(
  id: id,
  createdAt: DateTime(2026, 1, 1),
  name: name,
  state: state,
  org: gstin != null,
  gstNumber: gstin,
  clientSource: source,
  refFirmName: refFirm,
  rowDeleted: false,
);

String _items(List<Map<String, Object?>> items) => jsonEncode(items);

Map<String, Object?> _item(
  double total, {
  int gst = 0,
  String hsn = '998212',
  double qty = 1,
  String name = 'Legal service',
  double? gstAmount,
}) => {
  'name': name,
  'rate': total / qty,
  'qty': qty,
  'total': total,
  'gst': gst,
  'gst_amount': gstAmount ?? total * gst / 100,
  'total_with_gst': total + (gstAmount ?? total * gst / 100),
  'hsn': hsn,
};

Invoice _inv(
  String number,
  DateTime date,
  String? clientId,
  List<Map<String, Object?>> items, {
  bool deleted = false,
}) => Invoice(
  id: 'id-$number',
  createdAt: date,
  rowDeleted: deleted,
  invoiceNumber: number,
  invoiceDate: date,
  clientId: clientId,
  items: _items(items),
  grandTotal: 0,
  saleType: 'Credit',
  firmId: 'f',
);

final _clients = [
  _client('c1', 'Alpha Pvt Ltd', 'West Bengal', gstin: '19ABCDE1234F1Z5'),
  _client('c2', 'Beta Ltd', 'Karnataka', gstin: '29ABCDE1234F1Z5'),
  _client('c3', 'Ravi Individual', 'West Bengal'),
  _client('c4', 'Meena Individual', 'Maharashtra'),
];

GstDataset _dataset(List<Invoice> invoices) => buildGstDataset(
  firmGstin: _firmGstin,
  firmStateName: 'West Bengal',
  invoices: invoices,
  clients: _clients,
);

final _oct = GstPeriod.month(_fy, 6);

/// October 2026, one of everything an advocate firm meets.
List<Invoice> _october() => [
  // Legal service to a registered business → reverse charge, intra-State.
  _inv('INV-26-27-001', DateTime(2026, 10, 3), 'c1', [_item(50000)]),
  // GST charged to a registered client in another state → B2B, IGST.
  _inv('INV-26-27-002', DateTime(2026, 10, 5), 'c2', [_item(10000, gst: 18)]),
  // Legal service to an individual → exempt.
  _inv('INV-26-27-003', DateTime(2026, 10, 8), 'c3', [_item(20000)]),
  // Taxable sale to an unregistered client in the same state → B2CS.
  _inv('INV-26-27-004', DateTime(2026, 10, 10), 'c3', [
    _item(8775.45, gst: 5, hsn: '999799'),
  ]),
  // Large inter-State sale to an unregistered client → B2CL.
  _inv('INV-26-27-005', DateTime(2026, 10, 12), 'c4', [_item(150000, gst: 18)]),
  // 006 is missing; 007 exempt; 008 deleted.
  _inv('INV-26-27-007', DateTime(2026, 10, 20), 'c3', [_item(3000)]),
  _inv('INV-26-27-008', DateTime(2026, 10, 25), 'c3', [
    _item(999),
  ], deleted: true),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('helpers', () {
    test('GSTIN shape and state code', () {
      expect(isValidGstin('19AAUCA4952G1Z6'), isTrue);
      expect(isValidGstin('19aaUCA4952G1Z6'), isTrue); // case-insensitive
      expect(isValidGstin('19AAUCA4952G1X6'), isFalse); // no Z
      expect(isValidGstin('99AAUCA4952G1Z6'), isFalse); // no such state
      expect(isValidGstin(null), isFalse);
      expect(stateCodeFromGstin('29ABCDE1234F1Z5'), '29');
    });

    test('state names map to GST codes, including app spellings', () {
      expect(stateCodeForName('West Bengal'), '19');
      expect(stateCodeForName('Jammu and Kashmir'), '01');
      expect(stateCodeForName('Lakshadweep'), '31');
      expect(stateCodeForName('Andaman and Nicobar Islands'), '35');
      expect(
        stateCodeForName('Dadra and Nagar Haveli and Daman and Diu'),
        '26',
      );
      expect(stateCodeForName('  odisha '), '21');
      expect(stateCodeForName('Atlantis'), isNull);
      expect(stateLabel('19'), '19-West Bengal');
    });

    test('periods: month, quarter and FY', () {
      final m = GstPeriod.month(2026, 6);
      expect(m.fp, '102026');
      expect(m.rangeLabel, '01-10-2026 to 31-10-2026');
      expect(m.contains(DateTime(2026, 10, 31)), isTrue);
      expect(m.contains(DateTime(2026, 11, 1)), isFalse);

      final q = GstPeriod.quarter(2026, 3); // Jan–Mar 2027
      expect(q.fp, '032027');
      expect(q.rangeLabel, '01-01-2027 to 31-03-2027');

      final y = GstPeriod.year(2026);
      expect(y.rangeLabel, '01-04-2026 to 31-03-2027');
      expect(y.fp, '032027');
    });

    test('invoice number splitting keeps zero padding', () {
      final s = splitInvoiceNumber('INV-26-27-008')!;
      expect(s.prefix, 'INV-26-27-');
      expect(s.seq, 8);
      expect(s.digits, '008');
      expect(splitInvoiceNumber('ABC'), isNull);
    });

    test('tax split: CGST+SGST within the state, IGST across states', () {
      final intra = taxSplit(8775.45, 5, inter: false);
      expect(intra.cgst, 219.39);
      expect(intra.sgst, 219.39);
      expect(intra.igst, 0);
      final inter = taxSplit(10000, 18, inter: true);
      expect(inter.igst, 1800);
      expect(inter.cgst, 0);
      expect(taxSplit(1000, 18, inter: true, charged: false).igst, 0);
    });
  });

  group('classification', () {
    test('GST % > 0 is taxable; legal 0 % to a GSTIN client is reverse charge; '
        'otherwise exempt', () {
      final ds = _dataset(_october());
      final byNo = {for (final i in ds.invoices) i.number: i};

      expect(
        byNo['INV-26-27-001']!.lines.single.treatment,
        GstTreatment.reverseCharge,
      );
      expect(byNo['INV-26-27-001']!.lines.single.rate, 18);
      expect(
        byNo['INV-26-27-002']!.lines.single.treatment,
        GstTreatment.taxable,
      );
      expect(
        byNo['INV-26-27-003']!.lines.single.treatment,
        GstTreatment.exempt,
      );
      expect(byNo['INV-26-27-003']!.registered, isFalse);
      expect(byNo['INV-26-27-002']!.inter, isTrue); // Karnataka
      expect(byNo['INV-26-27-001']!.inter, isFalse);
    });

    test('deleted invoices and drafts never become sales', () {
      final ds = _dataset([
        ..._october(),
        Invoice(
          id: 'draft',
          createdAt: DateTime(2026, 10, 1),
          rowDeleted: false,
          invoiceNumber: null,
          invoiceDate: DateTime(2026, 10, 1),
          items: _items([_item(1)]),
        ),
      ]);
      expect(ds.invoices.any((i) => i.number == 'INV-26-27-008'), isFalse);
      expect(ds.docs.where((d) => d.cancelled), hasLength(1));
    });

    test('items stored as a JSON string inside a JSON string still parse', () {
      final inner = _items([_item(500)]);
      final inv = Invoice(
        id: 'x',
        createdAt: DateTime(2026, 10, 1),
        rowDeleted: false,
        invoiceNumber: 'INV-26-27-050',
        invoiceDate: DateTime(2026, 10, 1),
        clientId: 'c3',
        items: jsonEncode(inner),
      );
      final ds = _dataset([inv]);
      expect(ds.invoices.single.lines.single.taxable, 500);
    });

    test('referred clients are billed under the referring firm name', () {
      final ds = buildGstDataset(
        firmGstin: _firmGstin,
        invoices: [
          _inv('INV-26-27-060', DateTime(2026, 10, 2), 'r', [_item(100)]),
        ],
        clients: [
          _client(
            'r',
            'End Client',
            'West Bengal',
            source: 'Referred',
            refFirm: 'Referrer LLP',
          ),
        ],
      );
      expect(ds.invoices.single.partyName, 'Referrer LLP');
    });
  });

  group('GSTR-1', () {
    final ds = _dataset(_october());
    final g = buildGstr1(ds, _oct, firmName: 'Test Firm');

    test('B2B: reverse-charge and normal-charge invoices are separate', () {
      expect(g.b2bRcm, hasLength(1));
      final rcm = g.b2bRcm.single;
      expect(rcm.reverseCharge, isTrue);
      expect(rcm.taxable, 50000);
      expect(rcm.tax, 0); // the client pays
      expect(rcm.value, 50000);
      expect(rcm.ctin, '19ABCDE1234F1Z5');

      expect(g.b2b, hasLength(1));
      final b = g.b2b.single;
      expect(b.reverseCharge, isFalse);
      expect(b.groups.single.igst, 1800);
      expect(b.value, 11800);
      expect(b.pos, '29');
    });

    test('B2CL: unregistered inter-State above ₹1 lakh', () {
      expect(g.b2cl, hasLength(1));
      expect(g.b2cl.single.value, 177000);
      expect(g.b2cl.single.groups.single.igst, 27000);
    });

    test('B2CS: grouped by place of supply and rate (sample maths)', () {
      expect(g.b2cs, hasLength(1));
      final r = g.b2cs.single;
      expect(r.inter, isFalse);
      expect(r.pos, '19');
      expect(r.rate, 5);
      expect(r.group.taxable, 8775.45);
      expect(r.group.cgst, 219.39);
      expect(r.group.sgst, 219.39);
      expect(g.b2csInvoices, 1);
    });

    test('exempt supplies fall into the four categories', () {
      expect(g.exempt.intraB2c, 23000); // 20,000 + 3,000
      expect(g.exempt.interB2c, 0);
      expect(g.exempt.intraB2b, 0);
      expect(g.exempt.interB2b, 0);
      expect(g.exemptInvoices, 2);
    });

    test('HSN summary is split B2B / B2C and carries RCM without tax', () {
      final b2b = g.hsnB2b.single;
      expect(b2b.hsn, '998212');
      expect(b2b.rate, 18);
      expect(b2b.taxable, 60000); // 50,000 RCM + 10,000 taxable
      expect(b2b.igst, 1800); // tax only on the charged part

      final c = {for (final h in g.hsnB2c) '${h.hsn}@${h.rate}': h};
      expect(c['998212@0.0']!.taxable, 23000);
      expect(c['998212@18.0']!.taxable, 150000);
      expect(c['998212@18.0']!.igst, 27000);
      expect(c['999799@5.0']!.cgst, 219.39);
    });

    test('document series counts gaps and deletions as cancelled', () {
      expect(g.docs, hasLength(1));
      final d = g.docs.single;
      expect(d.from, 'INV-26-27-001');
      expect(d.to, 'INV-26-27-008');
      expect(d.total, 8);
      expect(d.cancelled, 2); // 006 missing + 008 deleted
      expect(d.netIssued, 6);
    });

    test('summary table reconciles with the sections', () {
      final t = gstr1SummaryTable(g);
      final byLabel = {for (final r in t.rows) (r[0] as String).trim(): r};
      expect(byLabel['Taxable Sales']![1], 1);
      expect(byLabel['Taxable Sales']![2], 10000.0);
      expect(byLabel['Reverse charge supplies']![2], 50000.0);
      expect(byLabel['Reverse charge supplies']![7], 0.0);
      expect(byLabel['B2C(Large) Invoices - 5A, 5B']![3], 27000.0);
      expect(byLabel['B2C(Small) Invoices - 7']![4], 219.39);
      expect(byLabel['Document Summary']![1], 8);
      // total tax = 1,800 + 27,000 + 438.78
      expect(t.total![7], closeTo(29238.78, 0.001));
    });

    test('forward-charge totals feed GSTR-3B', () {
      final f = g.forwardTotals;
      expect(f.taxable, 168775.45);
      expect(f.igst, 28800);
      expect(f.cgst, 219.39);
      expect(f.sgst, 219.39);
    });

    test('other periods stay empty', () {
      final other = buildGstr1(ds, GstPeriod.month(_fy, 7)); // November
      expect(other.isEmpty, isTrue);
    });
  });

  group('mixed invoice', () {
    test('only the normal-charge lines are filed, and it is flagged', () {
      final ds = _dataset([
        _inv('INV-26-27-020', DateTime(2026, 10, 4), 'c1', [
          _item(1000), // RCM
          _item(2000, gst: 18, hsn: '999799'), // forward
        ]),
      ]);
      expect(ds.invoices.single.isMixed, isTrue);
      final g = buildGstr1(ds, _oct);
      expect(g.b2bRcm, isEmpty);
      expect(g.b2b.single.taxable, 2000);
      expect(g.b2b.single.reverseCharge, isFalse);
      expect(ds.issues.any((i) => i.code == 'MIXED_RCM'), isTrue);
    });
  });

  group('JSON export', () {
    final g = buildGstr1(_dataset(_october()), _oct);
    final text = buildGstr1Json(g);
    final json = jsonDecode(text) as Map<String, dynamic>;

    test('has the keys and order of the offline-tool file', () {
      expect(json.keys.toList(), [
        'gstin',
        'fp',
        'version',
        'b2b',
        'b2cl',
        'cdnr',
        'b2cs',
        'exp',
        'hsn',
        'nil',
        'doc_issue',
      ]);
      expect(json['gstin'], _firmGstin);
      expect(json['fp'], '102026');
      expect(json['version'], 'GST3.2.4');
    });

    test('b2cs matches the sample shape and numbers', () {
      final row = (json['b2cs'] as List).single as Map<String, dynamic>;
      expect(row['sply_ty'], 'INTRA');
      expect(row['rt'], 5);
      expect(row['typ'], 'OE');
      expect(row['pos'], '19');
      expect(row['txval'], 8775.45);
      expect(row['camt'], 219.39);
      expect(row['samt'], 219.39);
      expect(row['csamt'], 0);
      expect(row.containsKey('iamt'), isFalse);
      // two-decimal formatting like the sample ("rt": 5.00)
      expect(text, contains('"rt": 5.00'));
      expect(text, contains('"txval": 8775.45'));
    });

    test('b2b carries ctin, reverse-charge flag and item details', () {
      final b2b = json['b2b'] as List;
      expect(b2b, hasLength(2));
      final byCtin = {for (final c in b2b) c['ctin'] as String: c};
      final rcm = (byCtin['19ABCDE1234F1Z5']['inv'] as List).single;
      expect(rcm['inum'], 'INV-26-27-001');
      expect(rcm['idt'], '03-10-2026');
      expect(rcm['rchrg'], 'Y');
      expect(rcm['inv_typ'], 'R');
      final det = ((rcm['itms'] as List).single as Map)['itm_det'] as Map;
      expect(det['rt'], 18);
      expect(det['txval'], 50000);
      expect(det.containsKey('camt'), isTrue); // intra-State shape

      final inter = (byCtin['29ABCDE1234F1Z5']['inv'] as List).single;
      expect(inter['rchrg'], 'N');
      final idet = ((inter['itms'] as List).single as Map)['itm_det'] as Map;
      expect(idet['iamt'], 1800);
      expect(idet.containsKey('camt'), isFalse);
    });

    test('b2cl, hsn, nil and doc_issue follow the sample shapes', () {
      final cl = ((json['b2cl'] as List).single as Map);
      expect(cl['pos'], '27');
      expect(((cl['inv'] as List).single as Map)['val'], 177000);

      final hsn = json['hsn'] as Map<String, dynamic>;
      expect(hsn.keys, containsAll(['hsn_b2b', 'hsn_b2c']));
      final first = (hsn['hsn_b2b'] as List).first as Map;
      expect(first.keys.toList(), [
        'num',
        'hsn_sc',
        'desc',
        'uqc',
        'qty',
        'rt',
        'txval',
        'iamt',
        'camt',
        'samt',
        'csamt',
      ]);
      expect(first['uqc'], 'OTH');

      final nil = (json['nil'] as Map)['inv'] as List;
      expect(nil.map((e) => e['sply_ty']), [
        'INTRB2B',
        'INTRAB2B',
        'INTRB2C',
        'INTRAB2C',
      ]);
      expect(nil[3]['expt_amt'], 23000);
      expect(nil[3]['nil_amt'], 0);

      final doc = ((json['doc_issue'] as Map)['doc_det'] as List).single as Map;
      expect(doc['doc_typ'], 'Invoices for outward supply');
      final d = (doc['docs'] as List).single as Map;
      expect(d['totnum'], 8);
      expect(d['cancel'], 2);
      expect(d['net_issue'], 6);
      expect(d['from'], 'INV-26-27-001');
    });

    test('an empty month is still a valid file', () {
      final empty = buildGstr1(_dataset([]), _oct);
      final j = jsonDecode(buildGstr1Json(empty)) as Map<String, dynamic>;
      expect(j['b2b'], isEmpty);
      expect(j['b2cs'], isEmpty);
      expect(j.containsKey('hsn'), isFalse);
      expect(j.containsKey('doc_issue'), isFalse);
      expect((j['nil'] as Map)['inv'], hasLength(4));
    });
  });

  group('Excel export', () {
    final g = buildGstr1(_dataset(_october()), _oct, firmName: 'Test Firm');
    final bytes = buildGstr1Xlsx(g, overview: gstr1Tables(g));

    test('has the offline-tool sheets, in order', () {
      final archive = ZipDecoder().decodeBytes(bytes);
      final wb = utf8.decode(
        archive.findFile('xl/workbook.xml')!.content as List<int>,
      );
      final names = RegExp(
        r'<sheet name="([^"]+)"',
      ).allMatches(wb).map((m) => m.group(1)!).toList();
      expect(names, [
        'Help Instruction',
        'b2b,sez,de',
        'b2ba',
        'b2cl',
        'b2cla',
        'b2cs',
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
        'exemp',
        'hsn(b2b)',
        'hsn(b2c)',
        'docs',
      ]);
    });

    test('b2b sheet: summary, headers and one row per invoice rate', () {
      final t = decodeXlsx(bytes, sheetName: 'b2b,sez,de');
      String c(int row, int col) =>
          t.rows.firstWhere((r) => r.number == row).cell(col);

      expect(c(1, 0), 'Summary For B2B, SEZ, DE (4A, 4B, 6B, 6C)');
      expect(c(1, 12), 'HELP');
      expect(c(2, 0), 'No. of Recipients');
      expect(c(3, 0), '2'); // two recipients
      expect(c(3, 2), '2'); // two invoices
      expect(c(3, 11), '60000'); // taxable
      expect(c(4, 0), 'GSTIN/UIN of Recipient');
      expect(c(4, 6), 'Reverse Charge');
      expect(c(4, 12), 'Cess Amount');

      // data rows (sorted by date): the RCM invoice first
      expect(c(5, 0), '19ABCDE1234F1Z5');
      expect(c(5, 2), 'INV-26-27-001');
      expect(c(5, 5), '19-West Bengal');
      expect(c(5, 6), 'Y');
      expect(c(5, 8), 'Regular B2B');
      expect(c(5, 11), '50000');
      expect(c(6, 5), '29-Karnataka');
      expect(c(6, 6), 'N');
      expect(c(6, 10), '18');
    });

    test('b2cs, exemp, hsn and docs sheets are filled in', () {
      String c(String sheet, int row, int col) => decodeXlsx(
        bytes,
        sheetName: sheet,
      ).rows.firstWhere((r) => r.number == row).cell(col);

      expect(c('b2cs', 5, 0), 'OE');
      expect(c('b2cs', 5, 1), '19-West Bengal');
      expect(c('b2cs', 5, 3), '5');
      expect(c('b2cs', 5, 4), '8775.45');
      expect(c('b2cs', 3, 4), '8775.45');

      expect(c('exemp', 8, 0), 'Intra-State supplies to unregistered persons');
      expect(c('exemp', 8, 2), '23000');
      expect(c('exemp', 3, 2), '23000');

      expect(c('hsn(b2b)', 5, 0), '998212');
      expect(c('hsn(b2b)', 5, 2), 'OTH-OTHERS');
      expect(c('hsn(b2b)', 3, 0), '1');
      expect(c('hsn(b2c)', 3, 0), '3');

      expect(c('docs', 5, 0), 'Invoices for outward supply');
      expect(c('docs', 5, 1), 'INV-26-27-001');
      expect(c('docs', 5, 3), '8');
      expect(c('docs', 5, 4), '2');
    });

    test('dates are stored as Excel dates, numbers as numbers', () {
      final archive = ZipDecoder().decodeBytes(bytes);
      final sheet2 = utf8.decode(
        archive.findFile('xl/worksheets/sheet2.xml')!.content as List<int>,
      );
      // D5 = invoice date 03-Oct-2026 → serial 46298, date style
      expect(sheet2, contains('<c r="D5" s="8"><v>46298</v></c>'));
      // K5 = rate, numeric (not an inline string)
      expect(sheet2, contains('<c r="K5" s="6"><v>18</v></c>'));
    });
  });

  group('GSTR-3B, GSTR-9, register and audit', () {
    final ds = _dataset(_october());

    test('3B: output GST covers charged services; RCM is not exempt', () {
      final r = buildGstr3b(ds, _oct);
      expect(r.outward.taxable, 168775.45);
      expect(r.exempt, 23000);
      expect(r.rcmValue, 50000);
      expect(r.outputTax, closeTo(29238.78, 0.001));

      final inter = r.interUnregistered;
      expect(inter.map((x) => x.pos), ['27']);
      expect(inter.single.taxable, 150000);

      final tables = gstr3bTables(r);
      expect(tables.first.rows.first[1], 168775.45);
      // (c) exempt row carries only the exempt amount
      expect(tables.first.rows[2][1], 23000.0);
      expect(tables.first.notes.any((note) => note.contains(kRcmNote)), isTrue);
      expect(tables.first.notes, contains(kGstServiceScopeNote));
    });

    test('9: RCM in 5C, exempt in 5D, month-wise turnover adds up', () {
      final r = buildGstr9(ds, _fy);
      final tables = gstr9Tables(r);
      final t5 = tables[1];
      expect(t5.rows[2][1], 50000.0); // 5C
      expect(t5.rows[3][1], 23000.0); // 5D
      final months = tables.firstWhere((t) => t.title.startsWith('Month-wise'));
      expect(months.rows, hasLength(12));
      expect(months.rows[6][0], 'October 2026');
      expect(months.rows[6][3], 50000.0);
      expect(months.total![2], 168775.45);
    });

    test(
      'working papers omit untracked inward GST, ITC and payment amounts',
      () {
        final papers = [
          gstr3bTables(buildGstr3b(ds, _oct)),
          gstr9Tables(buildGstr9(ds, _fy)),
        ];
        expect(papers.first, hasLength(2));
        expect(papers.last, hasLength(5));
        for (final tables in papers) {
          for (final table in tables) {
            expect(table.notes, contains(kGstServiceScopeNote));
            final content = [
              table.title,
              ...table.columns.map((c) => c.label),
              ...table.rows.expand((row) => row).map((cell) => '$cell'),
              ...?table.total?.map((cell) => '$cell'),
            ].join('\n').toLowerCase();
            expect(content, isNot(contains('inward')));
            expect(content, isNot(contains('itc')));
            expect(content, isNot(contains('paid in cash')));
            expect(content, isNot(contains('paid through cash')));
            expect(
              table.title.toLowerCase(),
              isNot(contains('payment of tax')),
            );
          }
        }
        final annualTax = papers.last.firstWhere(
          (table) => table.title == 'GST charged on service invoices',
        );
        expect(annualTax.columns, hasLength(2));
        expect(annualTax.total![1], closeTo(29238.78, 0.001));
        expect(papers.last.first.total!.first, 'Outward sub-total (4A to 4F)');
      },
    );

    test(
      'service-only scope is retained in Excel and PDF working papers',
      () async {
        final font = pw.Font.ttf(
          await rootBundle.load('assets/google_fonts/Poppins-Regular.ttf'),
        );
        final bold = pw.Font.ttf(
          await rootBundle.load('assets/google_fonts/Poppins-Bold.ttf'),
        );
        final papers = {
          'GSTR-3B': gstr3bTables(buildGstr3b(ds, _oct)),
          'GSTR-9': gstr9Tables(buildGstr9(ds, _fy)),
        };
        for (final entry in papers.entries) {
          final excel = decodeXlsx(buildTablesXlsx(entry.value));
          expect(excel.rows.first.cell(0), contains('CA working paper'));
          expect(
            excel.rows.any(
              (row) => row.cell(0) == 'Note: $kGstServiceScopeNote',
            ),
            isTrue,
          );
          final pdf = await generateGstPdf(
            reportTitle: '${entry.key} - Outward Services - CA Working Paper',
            periodLabel: entry.key == 'GSTR-9'
                ? GstPeriod.year(_fy).label
                : _oct.rangeLabel,
            tables: entry.value,
            baseFont: font,
            boldFont: bold,
            italicFont: font,
          );
          expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
        }
      },
    );

    test('register has one row per line and totals', () {
      final t = gstTaxRegisterTable(ds, _oct);
      expect(t.rows, hasLength(6));
      final sections = t.rows.map((r) => r[5]).toSet();
      expect(sections, {'B2B (RCM)', 'B2B', 'Exempt', 'B2CS', 'B2CL'});
      expect(t.total![9], 241775.45); // taxable
    });

    test('audit flags legal-with-GST, series gap and RCM info', () {
      final issues = auditIssues(ds, _oct);
      final codes = issues.map((i) => i.code).toSet();
      expect(
        codes,
        containsAll(['LEGAL_WITH_GST', 'SERIES_GAP', 'RCM_APPLIED']),
      );
      // errors sort first
      expect(issues.first.severity.index <= issues.last.severity.index, isTrue);
      expect(ds.errorCount, 0);
    });

    test('audit catches bad data', () {
      final bad = buildGstDataset(
        firmGstin: 'BAD',
        firmStateName: 'West Bengal',
        invoices: [
          _inv('INVOICE/2026/VERY-LONG-001', DateTime(2026, 10, 1), 'c1', [
            _item(1000, hsn: ''),
          ]),
          _inv('INV 2', DateTime(2026, 10, 2), 'c1', [
            _item(1000, gst: 18, hsn: '999799', gstAmount: 500),
          ]),
          _inv('INV-26-27-090', DateTime(2026, 10, 3), null, [_item(10)]),
          _inv('INV-26-27-090', DateTime(2026, 10, 4), 'c3', [_item(10)]),
        ],
        clients: [..._clients],
      );
      final codes = bad.issues.map((i) => i.code).toSet();
      expect(
        codes,
        containsAll([
          'FIRM_GSTIN',
          'NUMBER_LENGTH',
          'NUMBER_CHARS',
          'HSN_MISSING',
          'TAX_MISMATCH',
          'CLIENT_MISSING',
          'DUPLICATE_NUMBER',
        ]),
      );
    });

    test('an invoice with no item detail keeps its money but is flagged', () {
      final inv = Invoice(
        id: 'n',
        createdAt: DateTime(2026, 10, 1),
        rowDeleted: false,
        invoiceNumber: 'INV-26-27-070',
        invoiceDate: DateTime(2026, 10, 1),
        clientId: 'c3',
        items: null,
        grandTotal: 4000,
      );
      final d = _dataset([inv]);
      expect(d.invoices.single.lines.single.taxable, 4000);
      expect(d.issues.any((i) => i.code == 'NO_ITEMS'), isTrue);
    });
  });

  group('generic table workbook', () {
    test('writes numbers, bold totals and unique safe sheet names', () {
      final ds = _dataset(_october());
      final bytes = buildTablesXlsx([
        gstTaxRegisterTable(ds, _oct),
        gstAuditTable(ds, _oct),
      ]);
      final archive = ZipDecoder().decodeBytes(bytes);
      final wb = utf8.decode(
        archive.findFile('xl/workbook.xml')!.content as List<int>,
      );
      expect(wb, contains('GST Tax Register'));
      expect(wb, contains('Internal Audit'));
      final t = decodeXlsx(bytes, sheetName: 'GST Tax Register');
      expect(t.rows.any((r) => r.cells.contains('INV-26-27-004')), isTrue);
    });
  });
}
