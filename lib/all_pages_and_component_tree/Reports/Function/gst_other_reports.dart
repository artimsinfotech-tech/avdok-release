import 'gst_core.dart';
import 'gst_returns.dart';

// ─────────────────────────────────────────────────────────────────────────────
// GSTR-3B, GSTR-9, GST Tax Register and Internal Audit — all built from the
// same [GstDataset] as GSTR-1, so the numbers always agree.
//
// These are outward-service working papers for the CA, not complete returns.
// Purchase-side GST, ITC, inward reverse charge and payments are outside scope;
// untracked amounts must not be represented as zero.
// ─────────────────────────────────────────────────────────────────────────────

const String kGstServiceScopeNote =
    'CA working paper — outward service supplies only, not a complete GST return. '
    'Purchase-side GST, input tax credit (ITC), inward reverse charge and actual '
    'tax payments are outside scope, not assumed zero. Your CA must review '
    'expense-related GST and portal records separately before filing.';

const String kRcmNote =
    'For outward reverse-charge services, the client pays the GST. These '
    'remain separate from exempt services and are not included in the firm\'s '
    'GST charged. They appear in GSTR-1 and the annual service summary.';

// ── GSTR-3B ─────────────────────────────────────────────────────────────────

class Gstr3b {
  final GstPeriod period;
  final String gstin;
  final Gstr1 gstr1;

  const Gstr3b(this.period, this.gstin, this.gstr1);

  ({double taxable, double igst, double cgst, double sgst}) get outward =>
      gstr1.forwardTotals;

  double get exempt => gstr1.exempt.total;
  double get rcmValue => gstr1.rcmTaxable;

  double get outputTax => r2(outward.igst + outward.cgst + outward.sgst);

  /// Inter-State supplies to unregistered persons by place of supply (3.2).
  List<({String pos, double taxable, double igst})> get interUnregistered {
    final m = <String, ({double taxable, double igst})>{};
    void add(String pos, double t, double i) {
      final c = m[pos];
      m[pos] = (taxable: (c?.taxable ?? 0) + t, igst: (c?.igst ?? 0) + i);
    }

    for (final inv in gstr1.b2cl) {
      for (final g in inv.groups) {
        add(inv.pos, g.taxable, g.igst);
      }
    }
    for (final r in gstr1.b2cs.where((r) => r.inter)) {
      add(r.pos, r.group.taxable, r.group.igst);
    }
    final keys = m.keys.toList()..sort();
    return [
      for (final k in keys)
        (pos: k, taxable: r2(m[k]!.taxable), igst: r2(m[k]!.igst)),
    ];
  }
}

Gstr3b buildGstr3b(GstDataset all, GstPeriod period) =>
    Gstr3b(period, all.firmGstin, buildGstr1(all, period));

List<GstTable> gstr3bTables(Gstr3b r) {
  final o = r.outward;
  const taxCols = [
    GstColumn('Nature of supplies', width: 3.4),
    GstColumn('Total taxable value', numeric: true, width: 1.3),
    GstColumn('Integrated tax', numeric: true, width: 1.1),
    GstColumn('Central tax', numeric: true, width: 1.1),
    GstColumn('State/UT tax', numeric: true, width: 1.1),
    GstColumn('Cess', numeric: true, width: 0.8),
  ];

  final inter = r.interUnregistered;

  return [
    GstTable(
      title: '3.1 Outward service supplies (CA working paper)',
      subtitle:
          '${r.period.label}  ·  GSTIN ${r.gstin}  ·  Outward services only',
      columns: taxCols,
      rows: [
        [
          '(a) Outward taxable supplies (other than zero rated, nil rated and exempted)',
          o.taxable,
          o.igst,
          o.cgst,
          o.sgst,
          0.0,
        ],
        ['(b) Outward taxable supplies (zero rated)', 0.0, 0.0, 0.0, 0.0, 0.0],
        [
          '(c) Other outward supplies (nil rated, exempted)',
          r.exempt,
          null,
          null,
          null,
          null,
        ],

        ['(e) Non-GST outward supplies', 0.0, null, null, null, null],
      ],
      total: ['Total', r2(o.taxable + r.exempt), o.igst, o.cgst, o.sgst, 0.0],
      notes: [
        if (r.rcmValue > 0)
          'Reverse-charge sales of ₹${gstCell(r.rcmValue)} are excluded from the '
              'rows above. $kRcmNote'
        else
          kRcmNote,
        kGstServiceScopeNote,
      ],
    ),
    GstTable(
      title: '3.2 Inter-State services to unregistered persons',
      subtitle: 'CA working paper · Outward services by place of supply',
      columns: const [
        GstColumn('Place of supply (State/UT)', width: 3),
        GstColumn('Total taxable value', numeric: true, width: 1.4),
        GstColumn('Amount of integrated tax', numeric: true, width: 1.4),
      ],
      rows: [
        for (final x in inter) [stateLabel(x.pos), x.taxable, x.igst],
      ],
      total: inter.isEmpty
          ? null
          : [
              'Total',
              r2(inter.fold(0.0, (s, x) => s + x.taxable)),
              r2(inter.fold(0.0, (s, x) => s + x.igst)),
            ],
      emptyText: 'No inter-State services to unregistered persons.',
      notes: const [kGstServiceScopeNote],
    ),
  ];
}

// ── GSTR-9 (annual) ─────────────────────────────────────────────────────────

class Gstr9 {
  final GstPeriod year;
  final String gstin;
  final Gstr1 gstr1;
  final List<Gstr1> months;

  const Gstr9(this.year, this.gstin, this.gstr1, this.months);
}

Gstr9 buildGstr9(GstDataset all, int fyStart) {
  final year = GstPeriod.year(fyStart);
  return Gstr9(year, all.firmGstin, buildGstr1(all, year), [
    for (var i = 0; i < 12; i++) buildGstr1(all, GstPeriod.month(fyStart, i)),
  ]);
}

List<GstTable> gstr9Tables(Gstr9 r) {
  final g = r.gstr1;

  ({double t, double i, double c, double s}) sumInv(
    Iterable<Gstr1Invoice> inv,
  ) {
    var t = 0.0, i = 0.0, c = 0.0, s = 0.0;
    for (final x in inv) {
      for (final grp in x.groups) {
        t += grp.taxable;
        i += grp.igst;
        c += grp.cgst;
        s += grp.sgst;
      }
    }
    return (t: r2(t), i: r2(i), c: r2(c), s: r2(s));
  }

  final b2c = sumInv(g.b2cl);
  var ct = b2c.t, ci = b2c.i, cc = b2c.c, cs = b2c.s;
  for (final row in g.b2cs) {
    ct += row.group.taxable;
    ci += row.group.igst;
    cc += row.group.cgst;
    cs += row.group.sgst;
  }
  final b2b = sumInv(g.b2b);

  List<Object?> row(String label, double t, double i, double c, double s) => [
    label,
    r2(t),
    r2(i),
    r2(c),
    r2(s),
    0.0,
  ];

  final r4 = [
    row('4A  Supplies made to un-registered persons (B2C)', ct, ci, cc, cs),
    row(
      '4B  Supplies made to registered persons (B2B, excluding reverse charge)',
      b2b.t,
      b2b.i,
      b2b.c,
      b2b.s,
    ),
    row('4C  Zero rated supply (Export) on payment of tax', 0, 0, 0, 0),
    row('4D  Supply to SEZs on payment of tax', 0, 0, 0, 0),
    row('4E  Deemed exports', 0, 0, 0, 0),
    row(
      '4F  Advances on which tax has been paid but invoice not issued',
      0,
      0,
      0,
      0,
    ),
  ];
  final sub4 = [
    'Outward sub-total (4A to 4F)',
    r2(ct + b2b.t),
    r2(ci + b2b.i),
    r2(cc + b2b.c),
    r2(cs + b2b.s),
    0.0,
  ];

  final rcm = g.rcmTaxable;
  final exempt = g.exempt.total;

  final fy = r.year.label;
  final monthRows = <List<Object?>>[];
  var mInv = 0, mFwd = 0.0, mRcm = 0.0, mEx = 0.0, mTax = 0.0;
  for (var i = 0; i < 12; i++) {
    final m = r.months[i];
    final f = m.forwardTotals;
    final inv =
        m.b2b.length +
        m.b2bRcm.length +
        m.b2cl.length +
        m.b2csInvoices +
        m.exemptInvoices;
    final tax = r2(f.igst + f.cgst + f.sgst);
    monthRows.add([
      GstPeriod.month(r.year.fyStart, i).label,
      inv,
      f.taxable,
      m.rcmTaxable,
      m.exempt.total,
      tax,
    ]);
    mInv += inv;
    mFwd += f.taxable;
    mRcm += m.rcmTaxable;
    mEx += m.exempt.total;
    mTax += tax;
  }

  // Table 17: HSN summary for the year (B2B and B2C rows merged).
  final merged = <String, Gstr1HsnRow>{};
  for (final h in g.hsn) {
    final key = '${h.hsn}|${h.rate}';
    final c = merged[key];
    merged[key] = c == null
        ? Gstr1HsnRow(
            b2b: true,
            hsn: h.hsn,
            description: h.description,
            uqc: h.uqc,
            qty: h.qty,
            rate: h.rate,
            taxable: h.taxable,
            igst: h.igst,
            cgst: h.cgst,
            sgst: h.sgst,
          )
        : Gstr1HsnRow(
            b2b: true,
            hsn: h.hsn,
            description: c.description,
            uqc: c.uqc,
            qty: r2(c.qty + h.qty),
            rate: h.rate,
            taxable: r2(c.taxable + h.taxable),
            igst: r2(c.igst + h.igst),
            cgst: r2(c.cgst + h.cgst),
            sgst: r2(c.sgst + h.sgst),
          );
  }
  final hsnRows = merged.values.toList()
    ..sort((a, b) {
      final c = a.hsn.compareTo(b.hsn);
      return c != 0 ? c : a.rate.compareTo(b.rate);
    });

  const taxCols = [
    GstColumn('Nature of supplies', width: 3.8),
    GstColumn('Taxable value', numeric: true, width: 1.3),
    GstColumn('Integrated tax', numeric: true, width: 1.1),
    GstColumn('Central tax', numeric: true, width: 1.1),
    GstColumn('State/UT tax', numeric: true, width: 1.1),
    GstColumn('Cess', numeric: true, width: 0.8),
  ];

  return [
    GstTable(
      title: 'Table 4 - Outward service supplies (CA working paper)',
      subtitle: '$fy  ·  GSTIN ${r.gstin}  ·  Outward services only',
      columns: taxCols,
      rows: r4,
      total: sub4,
      notes: const [kGstServiceScopeNote],
    ),
    GstTable(
      title: 'Table 5 - Reverse-charge and exempt outward services',
      subtitle: 'CA working paper · Outward services only',
      columns: const [
        GstColumn('Nature of supplies', width: 4.4),
        GstColumn('Value', numeric: true, width: 1.4),
      ],
      rows: [
        ['5A  Zero rated supply (Export) without payment of tax', 0.0],
        ['5B  Supply to SEZs without payment of tax', 0.0],
        [
          '5C  Supplies on which tax is to be paid by the recipient on reverse charge basis',
          rcm,
        ],
        ['5D  Exempted', exempt],
        ['5E  Nil rated', 0.0],
        ['5F  Non-GST supply', 0.0],
      ],
      total: ['Sub-total (5A to 5F)', r2(rcm + exempt)],
      notes: const [
        'Legal services to registered businesses (reverse charge) appear in 5C; '
            'legal services to individuals and small businesses (exempt) in 5D.',
        kGstServiceScopeNote,
      ],
    ),
    GstTable(
      title: 'GST charged on service invoices',
      subtitle: 'CA working paper · Not a tax payment statement',
      columns: const [
        GstColumn('Tax component', width: 2.6),
        GstColumn('GST charged', numeric: true, width: 1.3),
      ],
      rows: [
        ['Integrated tax', r2(ci + b2b.i)],
        ['Central tax', r2(cc + b2b.c)],
        ['State/UT tax', r2(cs + b2b.s)],
        ['Cess', 0.0],
      ],
      total: ['Total', r2(ci + b2b.i + cc + b2b.c + cs + b2b.s)],
      notes: const [kGstServiceScopeNote],
    ),
    GstTable(
      title: 'Month-wise outward turnover',
      subtitle: 'CA working paper · Use to reconcile recorded service invoices',
      notes: const [kGstServiceScopeNote],
      columns: const [
        GstColumn('Month', width: 1.6),
        GstColumn('Invoices', numeric: true, width: 0.9),
        GstColumn('Taxable (tax charged)', numeric: true, width: 1.4),
        GstColumn('Reverse charge', numeric: true, width: 1.3),
        GstColumn('Exempt', numeric: true, width: 1.2),
        GstColumn('Tax charged', numeric: true, width: 1.2),
      ],
      rows: monthRows,
      total: ['Total', mInv, r2(mFwd), r2(mRcm), r2(mEx), r2(mTax)],
    ),
    GstTable(
      title: 'Table 17 - HSN / SAC summary of outward services',
      subtitle: 'CA working paper · Outward services only',
      notes: const [kGstServiceScopeNote],
      columns: const [
        GstColumn('HSN / SAC', width: 1),
        GstColumn('Description', width: 2.2),
        GstColumn('UQC', width: 0.6),
        GstColumn('Qty', numeric: true, width: 0.7),
        GstColumn('Rate %', numeric: true, width: 0.7),
        GstColumn('Total value', numeric: true, width: 1.2),
        GstColumn('Taxable value', numeric: true, width: 1.2),
        GstColumn('IGST', numeric: true, width: 1),
        GstColumn('CGST', numeric: true, width: 1),
        GstColumn('SGST', numeric: true, width: 1),
      ],
      rows: [
        for (final h in hsnRows)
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
      ],
    ),
  ];
}

// ── GST Tax Register ────────────────────────────────────────────────────────

class RegisterRow {
  final GstInvoice invoice;
  final GstLine line;
  final String section;
  final String treatment;
  final double igst;
  final double cgst;
  final double sgst;

  const RegisterRow({
    required this.invoice,
    required this.line,
    required this.section,
    required this.treatment,
    required this.igst,
    required this.cgst,
    required this.sgst,
  });

  double get tax => r2(igst + cgst + sgst);
  double get total => r2(line.taxable + tax);
}

List<RegisterRow> buildTaxRegister(GstDataset all, GstPeriod period) {
  final ds = all.forPeriod(period);
  final out = <RegisterRow>[];
  for (final inv in ds.invoices) {
    final value = inv.value;
    final b2cl = !inv.registered && inv.inter && value > kB2clLimit;
    for (final l in inv.lines) {
      String section;
      String treatment;
      var charged = false;
      switch (l.treatment) {
        case GstTreatment.taxable:
          charged = true;
          treatment = 'Taxable';
          section = inv.registered ? 'B2B' : (b2cl ? 'B2CL' : 'B2CS');
        case GstTreatment.reverseCharge:
          treatment = 'Reverse charge';
          section = inv.isMixed ? 'Not filed (split invoice)' : 'B2B (RCM)';
        case GstTreatment.exempt:
          treatment = 'Exempt';
          section = 'Exempt';
      }
      final s = taxSplit(l.taxable, l.rate, inter: inv.inter, charged: charged);
      out.add(
        RegisterRow(
          invoice: inv,
          line: l,
          section: section,
          treatment: treatment,
          igst: s.igst,
          cgst: s.cgst,
          sgst: s.sgst,
        ),
      );
    }
  }
  return out;
}

GstTable gstTaxRegisterTable(GstDataset all, GstPeriod period) {
  final rows = buildTaxRegister(all, period);
  final data = [
    for (final r in rows)
      [
        fmtDate(r.invoice.date),
        r.invoice.number,
        r.invoice.partyName,
        r.invoice.gstin ?? 'Unregistered',
        stateLabel(r.invoice.pos),
        r.section,
        r.treatment,
        r.line.hsn,
        r.line.rate,
        r.line.taxable,
        r.igst,
        r.cgst,
        r.sgst,
        r.tax,
        r.total,
      ],
  ];
  double sum(double Function(RegisterRow) f) =>
      r2(rows.fold(0.0, (s, r) => s + f(r)));
  return GstTable(
    title: 'GST Tax Register',
    subtitle:
        '${period.label}  ·  GSTIN ${all.firmGstin}  ·  one row per service invoice line',
    columns: const [
      GstColumn('Date', width: 1.1),
      GstColumn('Invoice no.', width: 1.4),
      GstColumn('Client', width: 1.8),
      GstColumn('GSTIN', width: 1.6),
      GstColumn('Place of supply', width: 1.5),
      GstColumn('Section', width: 1),
      GstColumn('Treatment', width: 1.1),
      GstColumn('HSN / SAC', width: 0.9),
      GstColumn('Rate %', numeric: true, width: 0.7),
      GstColumn('Taxable value', numeric: true, width: 1.2),
      GstColumn('IGST', numeric: true, width: 1),
      GstColumn('CGST', numeric: true, width: 1),
      GstColumn('SGST', numeric: true, width: 1),
      GstColumn('Total tax', numeric: true, width: 1),
      GstColumn('Line total', numeric: true, width: 1.2),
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
            null,
            null,
            null,
            null,
            sum((r) => r.line.taxable),
            sum((r) => r.igst),
            sum((r) => r.cgst),
            sum((r) => r.sgst),
            sum((r) => r.tax),
            sum((r) => r.total),
          ],
    emptyText: 'No invoices in this period.',
    notes: const [
      'Reverse-charge and exempt lines carry no tax in the invoice; reverse-charge tax is paid by the client.',
    ],
  );
}

// ── Internal Audit ──────────────────────────────────────────────────────────

String gstCheckLabel(String code) => switch (code) {
  'FIRM_GSTIN' => 'Firm GSTIN',
  'DATE_MISSING' => 'Invoice date',
  'NUMBER_LENGTH' => 'Invoice number length',
  'NUMBER_CHARS' => 'Invoice number format',
  'CLIENT_MISSING' => 'Client missing',
  'CLIENT_GSTIN' => 'Client GSTIN',
  'STATE_MISMATCH' => 'State mismatch',
  'STATE_MISSING' => 'Client state',
  'HSN_MISSING' => 'HSN/SAC missing',
  'HSN_INVALID' => 'HSN/SAC invalid',
  'RATE_UNUSUAL' => 'Unusual GST rate',
  'TAX_MISMATCH' => 'GST amount',
  'LEGAL_WITH_GST' => 'GST on legal service',
  'NO_ITEMS' => 'No item details',
  'MIXED_RCM' => 'Mixed reverse charge',
  'RCM_APPLIED' => 'Reverse charge applied',
  'DUPLICATE_NUMBER' => 'Duplicate number',
  'SERIES_GAP' => 'Series gap',
  _ => code,
};

String gstSeverityLabel(GstSeverity s) => switch (s) {
  GstSeverity.error => 'Error',
  GstSeverity.warning => 'Warning',
  GstSeverity.info => 'Info',
};

/// Issues of [period], errors first.
List<GstIssue> auditIssues(GstDataset all, GstPeriod period) {
  final list = all.forPeriod(period).issues.toList()
    ..sort((a, b) {
      final s = a.severity.index.compareTo(b.severity.index);
      if (s != 0) return s;
      final d = (a.date ?? DateTime(1970)).compareTo(b.date ?? DateTime(1970));
      return d != 0
          ? d
          : (a.invoiceNumber ?? '').compareTo(b.invoiceNumber ?? '');
    });
  return list;
}

GstTable gstAuditTable(GstDataset all, GstPeriod period) {
  final issues = auditIssues(all, period);
  return GstTable(
    title: 'Internal Audit',
    subtitle: '${period.label}  ·  checks run before filing',
    columns: const [
      GstColumn('Severity', width: 0.9),
      GstColumn('Invoice no.', width: 1.4),
      GstColumn('Date', width: 1.1),
      GstColumn('Check', width: 1.6),
      GstColumn('Details', width: 5),
    ],
    rows: [
      for (final i in issues)
        [
          gstSeverityLabel(i.severity),
          i.invoiceNumber ?? '-',
          i.date == null ? '-' : fmtDate(i.date!),
          gstCheckLabel(i.code),
          i.message,
        ],
    ],
    emptyText: 'No issues found - the data looks ready to file.',
  );
}
