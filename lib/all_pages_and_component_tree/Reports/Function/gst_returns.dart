import 'package:intl/intl.dart';

import 'gst_core.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Generic table model shared by the GST screens, PDFs and Excel exports, plus
// the GSTR-1 return built from a [GstDataset].
// ─────────────────────────────────────────────────────────────────────────────

class GstColumn {
  final String label;
  final bool numeric;

  /// Relative width (used by the PDF and by the on-screen table).
  final double width;

  const GstColumn(this.label, {this.numeric = false, this.width = 1});
}

/// A titled table. Cells are `String`, `int`, `double` or null; doubles are
/// shown with two decimals and written to Excel as real numbers.
class GstTable {
  final String title;
  final String? subtitle;
  final List<GstColumn> columns;
  final List<List<Object?>> rows;
  final List<Object?>? total;
  final String emptyText;
  final List<String> notes;

  const GstTable({
    required this.title,
    required this.columns,
    required this.rows,
    this.subtitle,
    this.total,
    this.emptyText = 'No entries for this period.',
    this.notes = const [],
  });

  bool get isEmpty => rows.isEmpty;
}

final NumberFormat _money = NumberFormat('#,##,##0.00');

/// Text of one table cell.
String gstCell(Object? v) {
  if (v == null) return '';
  if (v is double) return _money.format(v);
  if (v is int) return v.toString();
  return v.toString();
}

String fmtDate(DateTime d) => DateFormat('dd-MM-yyyy').format(d);

// ── GSTR-1 model ────────────────────────────────────────────────────────────

/// Taxable value and tax of one rate slab.
class RateGroup {
  final double rate;
  final double taxable;
  final double igst;
  final double cgst;
  final double sgst;
  final double cess;

  const RateGroup(
    this.rate,
    this.taxable,
    this.igst,
    this.cgst,
    this.sgst, [
    this.cess = 0,
  ]);

  double get tax => r2(igst + cgst + sgst + cess);
}

RateGroup _rateGroup(
  double rate,
  double taxable, {
  required bool inter,
  bool charged = true,
}) {
  final s = taxSplit(taxable, rate, inter: inter, charged: charged);
  return RateGroup(rate, r2(taxable), s.igst, s.cgst, s.sgst);
}

/// An invoice as it appears in the B2B or B2CL sections.
class Gstr1Invoice {
  /// Recipient GSTIN (B2B only).
  final String? ctin;
  final String party;
  final String number;
  final DateTime date;
  final double value;
  final String pos;
  final bool reverseCharge;
  final List<RateGroup> groups;

  const Gstr1Invoice({
    required this.ctin,
    required this.party,
    required this.number,
    required this.date,
    required this.value,
    required this.pos,
    required this.reverseCharge,
    required this.groups,
  });

  double get taxable => r2(groups.fold(0.0, (s, g) => s + g.taxable));
  double get tax => r2(groups.fold(0.0, (s, g) => s + g.tax));
}

/// One row of the small-consumer (B2CS) section.
class Gstr1B2csRow {
  final bool inter;
  final String pos;
  final double rate;
  final RateGroup group;

  const Gstr1B2csRow(this.inter, this.pos, this.rate, this.group);
}

class Gstr1HsnRow {
  final bool b2b;
  final String hsn;
  final String description;
  final String uqc;
  final double qty;
  final double rate;
  final double taxable;
  final double igst;
  final double cgst;
  final double sgst;

  const Gstr1HsnRow({
    required this.b2b,
    required this.hsn,
    required this.description,
    required this.uqc,
    required this.qty,
    required this.rate,
    required this.taxable,
    required this.igst,
    required this.cgst,
    required this.sgst,
  });

  double get value => r2(taxable + igst + cgst + sgst);
}

/// Exempt supplies by the four categories of table 8 (all in "Exempted").
class Gstr1Exempt {
  /// Inter-State to registered / Intra-State to registered /
  /// Inter-State to unregistered / Intra-State to unregistered.
  final double interB2b;
  final double intraB2b;
  final double interB2c;
  final double intraB2c;

  const Gstr1Exempt(this.interB2b, this.intraB2b, this.interB2c, this.intraB2c);

  double get total => r2(interB2b + intraB2b + interB2c + intraB2c);
}

class Gstr1DocRow {
  final String nature;
  final String from;
  final String to;
  final int total;
  final int cancelled;

  const Gstr1DocRow(
    this.nature,
    this.from,
    this.to,
    this.total,
    this.cancelled,
  );

  int get netIssued => total - cancelled;
}

class Gstr1 {
  final String gstin;
  final String firmName;
  final GstPeriod period;
  final String firmState;

  /// B2B invoices charged normally (reverse charge = N).
  final List<Gstr1Invoice> b2b;

  /// B2B invoices under reverse charge (reverse charge = Y).
  final List<Gstr1Invoice> b2bRcm;
  final List<Gstr1Invoice> b2cl;
  final List<Gstr1B2csRow> b2cs;

  /// Number of invoices that feed the B2CS rows, and their value.
  final int b2csInvoices;
  final double b2csInvoiceValue;
  final Gstr1Exempt exempt;
  final int exemptInvoices;
  final List<Gstr1HsnRow> hsn;
  final List<Gstr1DocRow> docs;

  const Gstr1({
    required this.gstin,
    required this.firmName,
    required this.period,
    required this.firmState,
    required this.b2b,
    required this.b2bRcm,
    required this.b2cl,
    required this.b2cs,
    required this.b2csInvoices,
    required this.b2csInvoiceValue,
    required this.exempt,
    required this.exemptInvoices,
    required this.hsn,
    required this.docs,
  });

  List<Gstr1HsnRow> get hsnB2b => [
    for (final h in hsn)
      if (h.b2b) h,
  ];
  List<Gstr1HsnRow> get hsnB2c => [
    for (final h in hsn)
      if (!h.b2b) h,
  ];

  bool get isEmpty =>
      b2b.isEmpty &&
      b2bRcm.isEmpty &&
      b2cl.isEmpty &&
      b2cs.isEmpty &&
      exempt.total == 0 &&
      docs.isEmpty;

  /// Taxable value and tax of everything charged normally (B2B N, B2CL, B2CS).
  ({double taxable, double igst, double cgst, double sgst}) get forwardTotals {
    var t = 0.0, i = 0.0, c = 0.0, s = 0.0;
    void add(RateGroup g) {
      t += g.taxable;
      i += g.igst;
      c += g.cgst;
      s += g.sgst;
    }

    for (final inv in [...b2b, ...b2cl]) {
      inv.groups.forEach(add);
    }
    for (final r in b2cs) {
      add(r.group);
    }
    return (taxable: r2(t), igst: r2(i), cgst: r2(c), sgst: r2(s));
  }

  double get rcmTaxable => r2(b2bRcm.fold(0.0, (s, i) => s + i.taxable));
}

// ── Building GSTR-1 ─────────────────────────────────────────────────────────

/// Lines that are actually filed: a mixed invoice (reverse + normal charge)
/// can only carry one reverse-charge flag, so its RCM lines are left out and
/// flagged by the audit.
List<GstLine> _filedLines(GstInvoice i) =>
    i.isMixed ? [...i.forwardLines, ...i.exemptLines] : i.lines;

/// Invoice value of [lines]: taxable value plus the tax actually charged.
double _valueOf(Iterable<GstLine> lines, {required bool inter}) {
  final forward = lines.where((l) => l.treatment == GstTreatment.taxable);
  var tax = 0.0;
  for (final g in groupLinesByRate(forward)) {
    final s = taxSplit(g.taxable, g.rate, inter: inter);
    tax += s.igst + s.cgst + s.sgst;
  }
  return r2(lines.fold(0.0, (s, l) => s + l.taxable) + tax);
}

String _sacDescription(String hsn, String fallback) {
  const known = {
    '998211': 'Legal services - criminal law',
    '998212': 'Legal services - other fields of law',
    '998213': 'Legal documentation - IPR',
    '998214': 'Legal documentation - other',
    '998215': 'Arbitration and conciliation',
    '998216': 'Other legal services',
  };
  final d = known[hsn];
  if (d != null) return d;
  if (hsn.startsWith(kLegalSacPrefix)) return 'Legal services';
  final f = fallback.trim();
  return f.length > 30 ? f.substring(0, 30) : f;
}

class _HsnAcc {
  String description;
  double qty = 0;
  double intraCharged = 0;
  double interCharged = 0;
  double notCharged = 0;

  _HsnAcc(this.description);
}

Gstr1 buildGstr1(GstDataset all, GstPeriod period, {String firmName = ''}) {
  final ds = all.forPeriod(period);

  final b2b = <Gstr1Invoice>[];
  final b2bRcm = <Gstr1Invoice>[];
  final b2cl = <Gstr1Invoice>[];
  final b2csAcc =
      <String, ({bool inter, String pos, double rate, double taxable})>{};
  var b2csInvoices = 0;
  var b2csValue = 0.0;

  var interB2b = 0.0, intraB2b = 0.0, interB2c = 0.0, intraB2c = 0.0;
  var exemptInvoices = 0;
  final hsnAcc = <String, _HsnAcc>{};

  for (final inv in ds.invoices) {
    final lines = _filedLines(inv);
    final forward = lines.where((l) => l.treatment == GstTreatment.taxable);
    final rcm = lines.where((l) => l.treatment == GstTreatment.reverseCharge);
    final exempt = lines.where((l) => l.treatment == GstTreatment.exempt);
    final value = _valueOf(lines, inter: inv.inter);

    // ── Sections ────────────────────────────────────────────────────────
    if (inv.registered) {
      if (forward.isNotEmpty || rcm.isNotEmpty) {
        final isRcm = forward.isEmpty; // RCM lines only
        final chosen = isRcm ? rcm : forward;
        final groups = [
          for (final g in groupLinesByRate(chosen))
            _rateGroup(g.rate, g.taxable, inter: inv.inter, charged: !isRcm),
        ];
        final row = Gstr1Invoice(
          ctin: inv.gstin,
          party: inv.partyName,
          number: inv.number,
          date: inv.date,
          value: value,
          pos: inv.pos,
          reverseCharge: isRcm,
          groups: groups,
        );
        (isRcm ? b2bRcm : b2b).add(row);
      }
    } else if (forward.isNotEmpty) {
      if (inv.inter && value > kB2clLimit) {
        b2cl.add(
          Gstr1Invoice(
            ctin: null,
            party: inv.partyName,
            number: inv.number,
            date: inv.date,
            value: value,
            pos: inv.pos,
            reverseCharge: false,
            groups: [
              for (final g in groupLinesByRate(forward))
                _rateGroup(g.rate, g.taxable, inter: true),
            ],
          ),
        );
      } else {
        b2csInvoices++;
        b2csValue += value;
        for (final g in groupLinesByRate(forward)) {
          final key = '${inv.inter}|${inv.pos}|${g.rate}';
          final cur = b2csAcc[key];
          b2csAcc[key] = (
            inter: inv.inter,
            pos: inv.pos,
            rate: g.rate,
            taxable: (cur?.taxable ?? 0) + g.taxable,
          );
        }
      }
    }

    if (exempt.isNotEmpty) {
      exemptInvoices++;
      final amount = exempt.fold(0.0, (s, l) => s + l.taxable);
      if (inv.registered) {
        if (inv.inter) {
          interB2b += amount;
        } else {
          intraB2b += amount;
        }
      } else if (inv.inter) {
        interB2c += amount;
      } else {
        intraB2c += amount;
      }
    }

    // ── HSN summary (every filed line) ─────────────────────────────────
    for (final l in lines) {
      final key = '${inv.registered}|${l.hsn}|${l.rate}';
      final acc = hsnAcc.putIfAbsent(
        key,
        () => _HsnAcc(_sacDescription(l.hsn, l.itemName)),
      );
      acc.qty += l.qty;
      if (l.treatment == GstTreatment.taxable) {
        if (inv.inter) {
          acc.interCharged += l.taxable;
        } else {
          acc.intraCharged += l.taxable;
        }
      } else {
        acc.notCharged += l.taxable;
      }
    }
  }

  // B2CS rows, ordered by place of supply then rate.
  final b2cs =
      <Gstr1B2csRow>[
        for (final v in b2csAcc.values)
          Gstr1B2csRow(
            v.inter,
            v.pos,
            v.rate,
            _rateGroup(v.rate, v.taxable, inter: v.inter),
          ),
      ]..sort((a, b) {
        final c = a.pos.compareTo(b.pos);
        return c != 0 ? c : a.rate.compareTo(b.rate);
      });

  // HSN rows.
  final hsn = <Gstr1HsnRow>[];
  hsnAcc.forEach((key, acc) {
    final parts = key.split('|');
    final b2bRow = parts[0] == 'true';
    final code = parts[1];
    final rate = double.parse(parts[2]);
    final inter = taxSplit(acc.interCharged, rate, inter: true);
    final intra = taxSplit(acc.intraCharged, rate, inter: false);
    hsn.add(
      Gstr1HsnRow(
        b2b: b2bRow,
        hsn: code,
        description: acc.description,
        uqc: 'OTH',
        qty: r2(acc.qty),
        rate: rate,
        taxable: r2(acc.interCharged + acc.intraCharged + acc.notCharged),
        igst: inter.igst,
        cgst: intra.cgst,
        sgst: intra.sgst,
      ),
    );
  });
  hsn.sort((a, b) {
    final c = a.hsn.compareTo(b.hsn);
    return c != 0 ? c : a.rate.compareTo(b.rate);
  });

  // Document series.
  final byPrefix = <String, List<({int seq, String digits, GstDoc doc})>>{};
  final unsplit = <GstDoc>[];
  for (final d in ds.docs) {
    final s = splitInvoiceNumber(d.number);
    if (s == null) {
      unsplit.add(d);
    } else {
      byPrefix.putIfAbsent(s.prefix, () => []).add((
        seq: s.seq,
        digits: s.digits,
        doc: d,
      ));
    }
  }
  final docs = <Gstr1DocRow>[];
  final prefixes = byPrefix.keys.toList()..sort();
  for (final p in prefixes) {
    final list = byPrefix[p]!..sort((a, b) => a.seq.compareTo(b.seq));
    final first = list.first;
    final last = list.last;
    final total = last.seq - first.seq + 1;
    final live = list.where((x) => !x.doc.cancelled).length;
    docs.add(
      Gstr1DocRow(
        'Invoices for outward supply',
        '$p${first.digits}',
        '$p${last.digits}',
        total,
        total - live,
      ),
    );
  }
  for (final d in unsplit) {
    docs.add(
      Gstr1DocRow(
        'Invoices for outward supply',
        d.number,
        d.number,
        1,
        d.cancelled ? 1 : 0,
      ),
    );
  }

  return Gstr1(
    gstin: all.firmGstin,
    firmName: firmName,
    period: period,
    firmState: all.firmState,
    b2b: b2b,
    b2bRcm: b2bRcm,
    b2cl: b2cl,
    b2cs: b2cs,
    b2csInvoices: b2csInvoices,
    b2csInvoiceValue: r2(b2csValue),
    exempt: Gstr1Exempt(r2(interB2b), r2(intraB2b), r2(interB2c), r2(intraB2c)),
    exemptInvoices: exemptInvoices,
    hsn: hsn,
    docs: docs,
  );
}

// ── GSTR-1 tables ───────────────────────────────────────────────────────────

/// The summary in the layout of the GSTR-1 summary PDF: Particulars, number
/// of vouchers, taxable value, the three taxes, cess, tax amount and invoice
/// amount.
GstTable gstr1SummaryTable(Gstr1 g) {
  const cols = [
    GstColumn('Particulars', width: 3.4),
    GstColumn('No. of vouchers', numeric: true, width: 1.1),
    GstColumn('Taxable Value', numeric: true, width: 1.3),
    GstColumn('Integrated Tax', numeric: true, width: 1.2),
    GstColumn('Central Tax', numeric: true, width: 1.2),
    GstColumn('State Tax', numeric: true, width: 1.2),
    GstColumn('Cess', numeric: true, width: 0.8),
    GstColumn('Tax Amount', numeric: true, width: 1.2),
    GstColumn('Invoice Amount', numeric: true, width: 1.3),
  ];

  List<Object?> sum(String label, Iterable<Gstr1Invoice> invoices) {
    var t = 0.0, i = 0.0, c = 0.0, s = 0.0, v = 0.0;
    for (final inv in invoices) {
      v += inv.value;
      for (final x in inv.groups) {
        t += x.taxable;
        i += x.igst;
        c += x.cgst;
        s += x.sgst;
      }
    }
    return [
      label,
      invoices.length,
      r2(t),
      r2(i),
      r2(c),
      r2(s),
      0.0,
      r2(i + c + s),
      r2(v),
    ];
  }

  final b2csTaxable = g.b2cs.fold(0.0, (s, r) => s + r.group.taxable);
  final b2csI = g.b2cs.fold(0.0, (s, r) => s + r.group.igst);
  final b2csC = g.b2cs.fold(0.0, (s, r) => s + r.group.cgst);
  final b2csS = g.b2cs.fold(0.0, (s, r) => s + r.group.sgst);

  final taxable = sum('  Taxable Sales', g.b2b);
  final rcm = sum('  Reverse charge supplies', g.b2bRcm);
  final large = sum('B2C(Large) Invoices - 5A, 5B', g.b2cl);
  final small = <Object?>[
    'B2C(Small) Invoices - 7',
    g.b2csInvoices,
    r2(b2csTaxable),
    r2(b2csI),
    r2(b2csC),
    r2(b2csS),
    0.0,
    r2(b2csI + b2csC + b2csS),
    g.b2csInvoiceValue,
  ];

  final hsnTaxable = g.hsn.fold(0.0, (s, h) => s + h.taxable);
  final hsnI = g.hsn.fold(0.0, (s, h) => s + h.igst);
  final hsnC = g.hsn.fold(0.0, (s, h) => s + h.cgst);
  final hsnS = g.hsn.fold(0.0, (s, h) => s + h.sgst);
  final hsnValue = g.hsn.fold(0.0, (s, h) => s + h.value);
  final docTotal = g.docs.fold<int>(0, (s, d) => s + d.total);

  final exemptTotal = g.exempt.total;

  // Grand total of the supply sections above (HSN / documents excluded —
  // they re-state the same supplies).
  double col(int i) =>
      [taxable, rcm, large, small].fold(0.0, (s, r) => s + (r[i] as num));
  final nVouchers =
      g.b2b.length +
      g.b2bRcm.length +
      g.b2cl.length +
      g.b2csInvoices +
      g.exemptInvoices;

  List<Object?> blank(String label) => [
    label,
    null,
    null,
    null,
    null,
    null,
    null,
    null,
    null,
  ];

  return GstTable(
    title: 'GSTR-1 Summary',
    subtitle: '${g.period.label}  ·  GSTIN ${g.gstin}',
    columns: cols,
    rows: [
      blank('B2B Invoices - 4A, 4B, 4C, 6B, 6C'),
      taxable,
      rcm,
      large,
      small,
      sum('Credit/Debit Notes(Registered) - 9B', const []),
      sum('Credit/Debit Notes(Unregistered) - 9B', const []),
      sum('Exports Invoices - 6A', const []),
      blank('Tax Liability(Advances received) - 11A(1),11A(2)'),
      blank('Adjustment of Advances - 11B(1), 11B(2)'),
      [
        'Nil Rated Invoices - 8A, 8B, 8C, 8D',
        g.exemptInvoices,
        exemptTotal,
        0.0,
        0.0,
        0.0,
        0.0,
        0.0,
        exemptTotal,
      ],
      ['  Nil Rated Supplies', null, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
      [
        '  Exempted Supplies',
        null,
        exemptTotal,
        0.0,
        0.0,
        0.0,
        0.0,
        0.0,
        exemptTotal,
      ],
      ['  Non-GST Supplies', null, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
      [
        'HSN/SAC Summary',
        g.hsn.length,
        r2(hsnTaxable),
        r2(hsnI),
        r2(hsnC),
        r2(hsnS),
        0.0,
        r2(hsnI + hsnC + hsnS),
        r2(hsnValue),
      ],
      ['Document Summary', docTotal, null, null, null, null, null, null, null],
    ],
    total: [
      'Total',
      nVouchers,
      r2(col(2) + exemptTotal),
      r2(col(3)),
      r2(col(4)),
      r2(col(5)),
      0.0,
      r2(col(7)),
      r2(col(8) + exemptTotal),
    ],
    notes: const [
      'Reverse-charge supplies: the client pays the GST; shown here with reverse charge = Y and no tax collected.',
      'Credit / debit notes, exports and advances are not recorded in the app and are therefore nil.',
    ],
  );
}

List<Object?> _invoiceRow(
  Gstr1Invoice inv,
  RateGroup g, {
  required bool first,
}) => [
  if (inv.ctin != null) inv.ctin,
  inv.party,
  inv.number,
  fmtDate(inv.date),
  first ? inv.value : null,
  stateLabel(inv.pos),
  if (inv.ctin != null) (inv.reverseCharge ? 'Y' : 'N'),
  g.rate,
  g.taxable,
  g.igst,
  g.cgst,
  g.sgst,
];

GstTable gstr1B2bTable(Gstr1 g) {
  final invoices = [...g.b2b, ...g.b2bRcm]
    ..sort((a, b) => a.date.compareTo(b.date));
  final rows = <List<Object?>>[];
  var t = 0.0, i = 0.0, c = 0.0, s = 0.0, v = 0.0;
  for (final inv in invoices) {
    v += inv.value;
    for (var k = 0; k < inv.groups.length; k++) {
      final grp = inv.groups[k];
      rows.add(_invoiceRow(inv, grp, first: k == 0));
      t += grp.taxable;
      i += grp.igst;
      c += grp.cgst;
      s += grp.sgst;
    }
  }
  return GstTable(
    title: 'B2B Invoices (4A, 4B, 6B, 6C)',
    subtitle: 'Sales to GST-registered clients',
    columns: const [
      GstColumn('GSTIN of recipient', width: 1.6),
      GstColumn('Recipient', width: 1.8),
      GstColumn('Invoice no.', width: 1.4),
      GstColumn('Date', width: 1.1),
      GstColumn('Invoice value', numeric: true, width: 1.2),
      GstColumn('Place of supply', width: 1.6),
      GstColumn('Rev. charge', width: 0.8),
      GstColumn('Rate %', numeric: true, width: 0.7),
      GstColumn('Taxable value', numeric: true, width: 1.2),
      GstColumn('IGST', numeric: true, width: 1),
      GstColumn('CGST', numeric: true, width: 1),
      GstColumn('SGST', numeric: true, width: 1),
    ],
    rows: rows,
    total: rows.isEmpty
        ? null
        : [
            'Total',
            null,
            null,
            null,
            r2(v),
            null,
            null,
            null,
            r2(t),
            r2(i),
            r2(c),
            r2(s),
          ],
    emptyText: 'No sales to GST-registered clients in this period.',
  );
}

GstTable gstr1B2clTable(Gstr1 g) {
  final rows = <List<Object?>>[];
  var t = 0.0, i = 0.0, v = 0.0;
  for (final inv in g.b2cl) {
    v += inv.value;
    for (var k = 0; k < inv.groups.length; k++) {
      final grp = inv.groups[k];
      rows.add(_invoiceRow(inv, grp, first: k == 0));
      t += grp.taxable;
      i += grp.igst;
    }
  }
  // B2CL has no GSTIN / reverse-charge columns: drop them from each row.
  final trimmed = [
    for (final r in rows) [r[1], r[2], r[3], r[4], r[5], r[6], r[7], r[8]],
  ];
  return GstTable(
    title: 'B2C Large Invoices (5A, 5B)',
    subtitle: 'Inter-State sales to unregistered clients above ₹1,00,000',
    columns: const [
      GstColumn('Recipient', width: 1.8),
      GstColumn('Invoice no.', width: 1.4),
      GstColumn('Date', width: 1.1),
      GstColumn('Invoice value', numeric: true, width: 1.2),
      GstColumn('Place of supply', width: 1.6),
      GstColumn('Rate %', numeric: true, width: 0.7),
      GstColumn('Taxable value', numeric: true, width: 1.2),
      GstColumn('IGST', numeric: true, width: 1),
    ],
    rows: trimmed,
    total: trimmed.isEmpty
        ? null
        : ['Total', null, null, r2(v), null, null, r2(t), r2(i)],
    emptyText: 'No large inter-State sales to unregistered clients.',
  );
}

GstTable gstr1B2csTable(Gstr1 g) {
  final rows = [
    for (final r in g.b2cs)
      [
        'OE',
        stateLabel(r.pos),
        r.rate,
        r.group.taxable,
        r.group.igst,
        r.group.cgst,
        r.group.sgst,
        0.0,
      ],
  ];
  final t = g.b2cs.fold(0.0, (s, r) => s + r.group.taxable);
  final i = g.b2cs.fold(0.0, (s, r) => s + r.group.igst);
  final c = g.b2cs.fold(0.0, (s, r) => s + r.group.cgst);
  final s2 = g.b2cs.fold(0.0, (s, r) => s + r.group.sgst);
  return GstTable(
    title: 'B2C Small (7)',
    subtitle: 'Sales to unregistered clients, grouped by state and rate',
    columns: const [
      GstColumn('Type', width: 0.7),
      GstColumn('Place of supply', width: 1.8),
      GstColumn('Rate %', numeric: true, width: 0.8),
      GstColumn('Taxable value', numeric: true, width: 1.3),
      GstColumn('IGST', numeric: true, width: 1),
      GstColumn('CGST', numeric: true, width: 1),
      GstColumn('SGST', numeric: true, width: 1),
      GstColumn('Cess', numeric: true, width: 0.7),
    ],
    rows: rows,
    total: rows.isEmpty
        ? null
        : ['Total', null, null, r2(t), r2(i), r2(c), r2(s2), 0.0],
    emptyText: 'No taxable sales to unregistered clients.',
  );
}

GstTable gstr1ExemptTable(Gstr1 g) {
  final e = g.exempt;
  return GstTable(
    title: 'Nil rated, exempted and non-GST supplies (8)',
    subtitle: 'Legal services to individuals and small businesses (exempt)',
    columns: const [
      GstColumn('Description', width: 2.6),
      GstColumn('Nil rated supplies', numeric: true, width: 1.2),
      GstColumn('Exempted', numeric: true, width: 1.2),
      GstColumn('Non-GST supplies', numeric: true, width: 1.2),
    ],
    rows: [
      ['Inter-State supplies to registered persons', 0.0, e.interB2b, 0.0],
      ['Intra-State supplies to registered persons', 0.0, e.intraB2b, 0.0],
      ['Inter-State supplies to unregistered persons', 0.0, e.interB2c, 0.0],
      ['Intra-State supplies to unregistered persons', 0.0, e.intraB2c, 0.0],
    ],
    total: ['Total', 0.0, e.total, 0.0],
  );
}

GstTable _hsnTable(String title, String subtitle, List<Gstr1HsnRow> rows) {
  final data = [
    for (final h in rows)
      [
        h.hsn,
        h.description,
        h.uqc,
        h.qty,
        h.rate,
        h.value,
        h.taxable,
        h.igst,
        h.cgst,
        h.sgst,
      ],
  ];
  return GstTable(
    title: title,
    subtitle: subtitle,
    columns: const [
      GstColumn('HSN / SAC', width: 1),
      GstColumn('Description', width: 2),
      GstColumn('UQC', width: 0.6),
      GstColumn('Qty', numeric: true, width: 0.7),
      GstColumn('Rate %', numeric: true, width: 0.7),
      GstColumn('Total value', numeric: true, width: 1.2),
      GstColumn('Taxable value', numeric: true, width: 1.2),
      GstColumn('IGST', numeric: true, width: 1),
      GstColumn('CGST', numeric: true, width: 1),
      GstColumn('SGST', numeric: true, width: 1),
    ],
    rows: data,
    total: data.isEmpty
        ? null
        : [
            'Total',
            null,
            null,
            null,
            null,
            r2(rows.fold(0.0, (s, h) => s + h.value)),
            r2(rows.fold(0.0, (s, h) => s + h.taxable)),
            r2(rows.fold(0.0, (s, h) => s + h.igst)),
            r2(rows.fold(0.0, (s, h) => s + h.cgst)),
            r2(rows.fold(0.0, (s, h) => s + h.sgst)),
          ],
  );
}

GstTable gstr1HsnB2bTable(Gstr1 g) => _hsnTable(
  'HSN / SAC summary - B2B (12)',
  'Supplies to GST-registered clients',
  g.hsnB2b,
);

GstTable gstr1HsnB2cTable(Gstr1 g) => _hsnTable(
  'HSN / SAC summary - B2C (12)',
  'Supplies to unregistered clients',
  g.hsnB2c,
);

GstTable gstr1DocsTable(Gstr1 g) {
  final rows = [
    for (final d in g.docs)
      [d.nature, d.from, d.to, d.total, d.cancelled, d.netIssued],
  ];
  return GstTable(
    title: 'Documents issued (13)',
    subtitle: 'Invoice series for the period',
    columns: const [
      GstColumn('Nature of document', width: 2.4),
      GstColumn('Sr. no. from', width: 1.4),
      GstColumn('Sr. no. to', width: 1.4),
      GstColumn('Total number', numeric: true, width: 1),
      GstColumn('Cancelled', numeric: true, width: 1),
      GstColumn('Net issued', numeric: true, width: 1),
    ],
    rows: rows,
    total: rows.isEmpty
        ? null
        : [
            'Total',
            null,
            null,
            g.docs.fold<int>(0, (s, d) => s + d.total),
            g.docs.fold<int>(0, (s, d) => s + d.cancelled),
            g.docs.fold<int>(0, (s, d) => s + d.netIssued),
          ],
  );
}

/// All GSTR-1 tables in filing order (summary first).
List<GstTable> gstr1Tables(Gstr1 g) => [
  gstr1SummaryTable(g),
  gstr1B2bTable(g),
  gstr1B2clTable(g),
  gstr1B2csTable(g),
  gstr1ExemptTable(g),
  gstr1HsnB2bTable(g),
  gstr1HsnB2cTable(g),
  gstr1DocsTable(g),
];
