import 'package:avdok/Global/functions/financial_year.dart';
import 'dart:convert';

import '../../../../database/database.dart';

// ─────────────────────────────────────────────────────────────────────────────
// GST engine for an advocate / law firm — turns invoices into GST figures.
//
// How a line item of an invoice is treated:
//
//   GST % > 0 ............................ taxable, forward charge: the firm
//                                           collects the GST (CGST+SGST within
//                                           the state, IGST across states).
//   GST % = 0, legal SAC (99821x), and
//   the client has a GSTIN ................ taxable, REVERSE CHARGE (Notification
//                                           13/2017-CT(R), entry 2): the client
//                                           pays 18 % GST, the firm collects
//                                           none. Reported in GSTR-1 with
//                                           reverse charge = Y.
//   anything else (GST % = 0) ............. exempt (legal services to
//                                           individuals / small businesses —
//                                           Notification 12/2017-CT(R) entry 45).
//
// These are the standard rules for advocates; the reports tell the CA to
// confirm them (e.g. a registered client below the ₹20 lakh threshold is
// actually exempt, not reverse charge).
// ─────────────────────────────────────────────────────────────────────────────

/// SAC prefix of legal services (998211 – 998216).
const String kLegalSacPrefix = '99821';

/// GST rate that applies to legal services under reverse charge.
const double kRcmRate = 18;

/// Invoice value above which an unregistered inter-state sale is B2C Large.
const double kB2clLimit = 100000;

double r2(double v) => (v * 100).roundToDouble() / 100;

// ── States ──────────────────────────────────────────────────────────────────

/// GST state code → label used by the GSTR-1 workbook ("19-West Bengal").
const Map<String, String> kGstStates = {
  '01': 'Jammu & Kashmir',
  '02': 'Himachal Pradesh',
  '03': 'Punjab',
  '04': 'Chandigarh',
  '05': 'Uttarakhand',
  '06': 'Haryana',
  '07': 'Delhi',
  '08': 'Rajasthan',
  '09': 'Uttar Pradesh',
  '10': 'Bihar',
  '11': 'Sikkim',
  '12': 'Arunachal Pradesh',
  '13': 'Nagaland',
  '14': 'Manipur',
  '15': 'Mizoram',
  '16': 'Tripura',
  '17': 'Meghalaya',
  '18': 'Assam',
  '19': 'West Bengal',
  '20': 'Jharkhand',
  '21': 'Odisha',
  '22': 'Chhattisgarh',
  '23': 'Madhya Pradesh',
  '24': 'Gujarat',
  '25': 'Daman & Diu',
  '26': 'Dadra & Nagar Haveli & Daman & Diu',
  '27': 'Maharashtra',
  '29': 'Karnataka',
  '30': 'Goa',
  '31': 'Lakshdweep',
  '32': 'Kerala',
  '33': 'Tamil Nadu',
  '34': 'Puducherry',
  '35': 'Andaman & Nicobar Islands',
  '36': 'Telangana',
  '37': 'Andhra Pradesh',
  '38': 'Ladakh',
  '97': 'Other Territory',
};

String _normState(String s) =>
    s.toLowerCase().replaceAll('&', 'and').replaceAll(RegExp(r'[^a-z]'), '');

final Map<String, String> _stateByName = () {
  final m = <String, String>{
    for (final e in kGstStates.entries) _normState(e.value): e.key,
  };
  // Spellings used by the app's state list and common aliases.
  m[_normState('Jammu and Kashmir')] = '01';
  m[_normState('Lakshadweep')] = '31';
  m[_normState('Andaman and Nicobar Islands')] = '35';
  m[_normState('Dadra and Nagar Haveli and Daman and Diu')] = '26';
  m[_normState('Dadra and Nagar Haveli')] = '26';
  m[_normState('Daman and Diu')] = '26';
  m[_normState('Orissa')] = '21';
  m[_normState('New Delhi')] = '07';
  m[_normState('Pondicherry')] = '34';
  m[_normState('Uttaranchal')] = '05';
  return m;
}();

/// State code for a state name, or null when unknown.
String? stateCodeForName(String? name) {
  if (name == null || name.trim().isEmpty) return null;
  return _stateByName[_normState(name)];
}

/// "19-West Bengal" — the label the GSTR-1 workbook uses for place of supply.
String stateLabel(String code) => '$code-${kGstStates[code] ?? 'Unknown'}';

String stateName(String code) => kGstStates[code] ?? code;

// ── GSTIN ───────────────────────────────────────────────────────────────────

final RegExp _gstinPattern = RegExp(
  r'^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$',
);

/// Shape check (state code, PAN, entity, Z, checksum char) — the checksum
/// digit itself is not verified.
bool isValidGstin(String? s) {
  if (s == null) return false;
  final g = s.trim().toUpperCase();
  return _gstinPattern.hasMatch(g) && kGstStates.containsKey(g.substring(0, 2));
}

String? stateCodeFromGstin(String? gstin) {
  if (!isValidGstin(gstin)) return null;
  return gstin!.trim().toUpperCase().substring(0, 2);
}

// ── Period ──────────────────────────────────────────────────────────────────

/// A filing period: a month, a quarter or a whole financial year. GST periods
/// always use the statutory April–March year ([FinancialYear.gst]), whatever
/// the organization's own financial year is.
class GstPeriod {
  final int fyStart;
  final DateTime from;

  /// Exclusive end.
  final DateTime to;
  final String label;

  /// Return period as MMYYYY (the last month of the period) — the `fp` field
  /// of the GSTR-1 JSON.
  final String fp;
  final bool isYear;

  const GstPeriod._({
    required this.fyStart,
    required this.from,
    required this.to,
    required this.label,
    required this.fp,
    this.isYear = false,
  });

  static const _names = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  static String _fp(DateTime lastMonth) =>
      '${lastMonth.month.toString().padLeft(2, '0')}${lastMonth.year}';

  /// [index] 0 = April … 11 = March of the FY starting in [fyStart].
  factory GstPeriod.month(int fyStart, int index) {
    final first = DateTime(fyStart, 4 + index, 1);
    return GstPeriod._(
      fyStart: fyStart,
      from: first,
      to: DateTime(first.year, first.month + 1, 1),
      label: '${_names[first.month - 1]} ${first.year}',
      fp: _fp(first),
    );
  }

  /// [index] 0 = Q1 (Apr–Jun) … 3 = Q4 (Jan–Mar).
  factory GstPeriod.quarter(int fyStart, int index) {
    final first = DateTime(fyStart, 4 + index * 3, 1);
    final last = DateTime(first.year, first.month + 2, 1);
    return GstPeriod._(
      fyStart: fyStart,
      from: first,
      to: DateTime(first.year, first.month + 3, 1),
      label:
          'Q${index + 1} FY ${FinancialYear.gst.label(fyStart)} '
          '(${_names[first.month - 1].substring(0, 3)}–'
          '${_names[last.month - 1].substring(0, 3)} ${last.year})',
      fp: _fp(last),
    );
  }

  factory GstPeriod.year(int fyStart) => GstPeriod._(
    fyStart: fyStart,
    from: DateTime(fyStart, 4, 1),
    to: DateTime(fyStart + 1, 4, 1),
    label: 'FY ${FinancialYear.gst.label(fyStart)}',
    fp: _fp(DateTime(fyStart + 1, 3, 1)),
    isYear: true,
  );

  bool contains(DateTime d) => !d.isBefore(from) && d.isBefore(to);

  /// "01-10-2026 to 31-10-2026".
  String get rangeLabel {
    String f(DateTime d) =>
        '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';
    return '${f(from)} to ${f(to.subtract(const Duration(days: 1)))}';
  }

  @override
  bool operator ==(Object other) =>
      other is GstPeriod && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(from, to);
}

// ── Model ───────────────────────────────────────────────────────────────────

enum GstTreatment { taxable, reverseCharge, exempt }

enum GstSeverity { error, warning, info }

class GstIssue {
  final GstSeverity severity;

  /// Short machine-ish code, e.g. 'HSN_MISSING'.
  final String code;
  final String? invoiceNumber;
  final DateTime? date;
  final String message;

  const GstIssue(
    this.severity,
    this.code,
    this.message, {
    this.invoiceNumber,
    this.date,
  });
}

/// One line item of an invoice, classified.
class GstLine {
  final String itemName;
  final String hsn;
  final double qty;

  /// Value after discount, before GST.
  final double taxable;

  /// GST rate in percent (for reverse charge: the rate the client pays).
  final double rate;
  final GstTreatment treatment;

  const GstLine({
    required this.itemName,
    required this.hsn,
    required this.qty,
    required this.taxable,
    required this.rate,
    required this.treatment,
  });

  bool get isLegal => hsn.startsWith(kLegalSacPrefix);
}

/// Tax split for [taxable] at [rate] %; zero unless [charged].
({double igst, double cgst, double sgst}) taxSplit(
  double taxable,
  double rate, {
  required bool inter,
  bool charged = true,
}) {
  if (!charged || rate <= 0) return (igst: 0, cgst: 0, sgst: 0);
  if (inter) return (igst: r2(taxable * rate / 100), cgst: 0, sgst: 0);
  final half = r2(taxable * rate / 200);
  return (igst: 0, cgst: half, sgst: half);
}

class GstInvoice {
  final String id;
  final String number;
  final DateTime date;
  final String partyName;

  /// Client GSTIN when valid, else null (= unregistered).
  final String? gstin;

  /// Place of supply state code ("19").
  final String pos;
  final bool posAssumed;
  final bool inter;
  final List<GstLine> lines;

  const GstInvoice({
    required this.id,
    required this.number,
    required this.date,
    required this.partyName,
    required this.gstin,
    required this.pos,
    required this.posAssumed,
    required this.inter,
    required this.lines,
  });

  bool get registered => gstin != null;

  Iterable<GstLine> get forwardLines =>
      lines.where((l) => l.treatment == GstTreatment.taxable);
  Iterable<GstLine> get rcmLines =>
      lines.where((l) => l.treatment == GstTreatment.reverseCharge);
  Iterable<GstLine> get exemptLines =>
      lines.where((l) => l.treatment == GstTreatment.exempt);

  bool get hasForward => forwardLines.isNotEmpty;
  bool get hasRcm => rcmLines.isNotEmpty;
  bool get isMixed => hasForward && hasRcm;

  /// Reverse-charge flag as filed: Y only when every taxable line is RCM.
  bool get reverseCharge => hasRcm && !hasForward;

  /// Total of tax actually charged on the invoice.
  double get taxCharged {
    var t = 0.0;
    for (final g in _groupByRate(forwardLines)) {
      final s = taxSplit(g.taxable, g.rate, inter: inter);
      t += s.igst + s.cgst + s.sgst;
    }
    return r2(t);
  }

  /// Invoice value as filed (taxable + tax, before any TDS).
  double get value {
    var v = 0.0;
    for (final l in lines) {
      v += l.taxable;
    }
    return r2(v + taxCharged);
  }
}

/// (rate, taxable) pairs of [lines], one per distinct rate.
List<({double rate, double taxable})> _groupByRate(Iterable<GstLine> lines) {
  final m = <double, double>{};
  for (final l in lines) {
    m[l.rate] = (m[l.rate] ?? 0) + l.taxable;
  }
  final keys = m.keys.toList()..sort();
  return [for (final k in keys) (rate: k, taxable: r2(m[k]!))];
}

List<({double rate, double taxable})> groupLinesByRate(
  Iterable<GstLine> lines,
) => _groupByRate(lines);

/// A numbered document of the outward series (for the document summary).
class GstDoc {
  final String number;
  final DateTime date;
  final bool cancelled;

  const GstDoc(this.number, this.date, this.cancelled);
}

class GstDataset {
  /// Firm GSTIN (upper-case) and its state code.
  final String firmGstin;
  final String firmState;

  /// Live invoices, oldest first.
  final List<GstInvoice> invoices;

  /// Every numbered document (live and cancelled).
  final List<GstDoc> docs;
  final List<GstIssue> issues;

  const GstDataset({
    required this.firmGstin,
    required this.firmState,
    required this.invoices,
    required this.docs,
    required this.issues,
  });

  /// The part of the dataset that falls inside [p].
  GstDataset forPeriod(GstPeriod p) => GstDataset(
    firmGstin: firmGstin,
    firmState: firmState,
    invoices: [
      for (final i in invoices)
        if (p.contains(i.date)) i,
    ],
    docs: [
      for (final d in docs)
        if (p.contains(d.date)) d,
    ],
    issues: [
      for (final i in issues)
        if (i.date == null || p.contains(i.date!)) i,
    ],
  );

  int get errorCount =>
      issues.where((i) => i.severity == GstSeverity.error).length;
  int get warningCount =>
      issues.where((i) => i.severity == GstSeverity.warning).length;
}

// ── Parsing helpers ─────────────────────────────────────────────────────────

double? _num(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString().trim());
}

List<dynamic> _decodeItems(String? json) {
  final t = json?.trim();
  if (t == null || t.isEmpty || t == '[]' || t == 'null') return const [];
  try {
    var d = jsonDecode(t);
    // Some rows hold a JSON string that itself contains the JSON array.
    if (d is String) d = jsonDecode(d);
    return d is List ? d : const [];
  } catch (_) {
    return const [];
  }
}

const _validRates = <double>[
  0,
  0.1,
  0.25,
  1,
  1.5,
  3,
  5,
  6,
  7.5,
  12,
  18,
  28,
  40,
];

final RegExp _invoiceNoChars = RegExp(r'^[A-Za-z0-9/\-]+$');

/// Splits "INV-26-27-008" into (prefix "INV-26-27-", number 8, digits "008").
({String prefix, int seq, String digits})? splitInvoiceNumber(String number) {
  final m = RegExp(r'^(.*?)(\d+)$').firstMatch(number);
  if (m == null) return null;
  return (
    prefix: m.group(1)!,
    seq: int.parse(m.group(2)!),
    digits: m.group(2)!,
  );
}

/// Builds the GST dataset from raw invoices and clients.
///
/// [invoices] should include cancelled (soft-deleted) rows so the document
/// summary can count them; they never become sales.
GstDataset buildGstDataset({
  required String firmGstin,
  String? firmStateName,
  required Iterable<Invoice> invoices,
  required Iterable<Client> clients,
  Map<String, String> serviceNames = const {},
  String defaultHsn = '998212',
}) {
  final gstin = firmGstin.trim().toUpperCase();
  final firmState =
      stateCodeFromGstin(gstin) ?? stateCodeForName(firmStateName) ?? '';
  final clientById = {for (final c in clients) c.id: c};

  final issues = <GstIssue>[];
  final out = <GstInvoice>[];
  final docs = <GstDoc>[];

  if (!isValidGstin(gstin)) {
    issues.add(
      GstIssue(
        GstSeverity.error,
        'FIRM_GSTIN',
        'Your firm GSTIN "$firmGstin" is not a valid 15-character GSTIN.',
      ),
    );
  }

  final sorted = invoices.toList()
    ..sort((a, b) {
      final da = a.invoiceDate ?? a.createdAt;
      final db = b.invoiceDate ?? b.createdAt;
      final c = da.compareTo(db);
      return c != 0
          ? c
          : (a.invoiceNumber ?? '').compareTo(b.invoiceNumber ?? '');
    });

  for (final inv in sorted) {
    final number = inv.invoiceNumber?.trim() ?? '';
    final date = inv.invoiceDate == null
        ? null
        : DateTime(
            inv.invoiceDate!.year,
            inv.invoiceDate!.month,
            inv.invoiceDate!.day,
          );

    // Drafts have no number yet — never filed.
    if (number.isEmpty) continue;

    if (inv.rowDeleted) {
      docs.add(GstDoc(number, date ?? inv.createdAt, true));
      continue;
    }

    if (date == null) {
      issues.add(
        GstIssue(
          GstSeverity.error,
          'DATE_MISSING',
          'Invoice has no date, so it cannot be placed in any return period.',
          invoiceNumber: number,
        ),
      );
      continue;
    }
    docs.add(GstDoc(number, date, false));

    void issue(GstSeverity s, String code, String msg) =>
        issues.add(GstIssue(s, code, msg, invoiceNumber: number, date: date));

    if (number.length > 16) {
      issue(
        GstSeverity.error,
        'NUMBER_LENGTH',
        'Invoice number is longer than 16 characters (GST portal limit).',
      );
    }
    if (!_invoiceNoChars.hasMatch(number)) {
      issue(
        GstSeverity.error,
        'NUMBER_CHARS',
        'Invoice number may only contain letters, digits, "/" and "-".',
      );
    }

    // ── Client / place of supply ──────────────────────────────────────────
    final client = inv.clientId == null ? null : clientById[inv.clientId];
    String partyName = 'Unknown client';
    String? partyGstin;
    String? clientState;
    if (client == null) {
      issue(
        GstSeverity.warning,
        'CLIENT_MISSING',
        'Invoice has no client — treated as an unregistered buyer in your state.',
      );
    } else {
      final referred =
          (client.clientSource?.trim().toLowerCase() ?? '') == 'referred';
      partyName = (referred && client.refFirmName?.trim().isNotEmpty == true)
          ? client.refFirmName!.trim()
          : (client.name ?? 'Unknown client');
      final raw = client.gstNumber?.trim().toUpperCase();
      if (raw != null && raw.isNotEmpty) {
        if (isValidGstin(raw)) {
          partyGstin = raw;
        } else {
          issue(
            GstSeverity.error,
            'CLIENT_GSTIN',
            'Client "$partyName" has an invalid GSTIN "$raw" — treated as unregistered.',
          );
        }
      }
      clientState = stateCodeForName(client.state);
    }

    String pos;
    var posAssumed = false;
    final gstinState = stateCodeFromGstin(partyGstin);
    if (gstinState != null) {
      pos = gstinState;
      if (clientState != null && clientState != gstinState) {
        issue(
          GstSeverity.warning,
          'STATE_MISMATCH',
          'Client state (${stateName(clientState)}) differs from the state in '
              'its GSTIN (${stateName(gstinState)}). GSTIN state is used.',
        );
      }
    } else if (clientState != null) {
      pos = clientState;
    } else {
      pos = firmState;
      posAssumed = true;
      if (client != null) {
        issue(
          GstSeverity.warning,
          'STATE_MISSING',
          'Client "$partyName" has no recognisable state — place of supply '
              'assumed to be your own state.',
        );
      }
    }
    final inter = firmState.isNotEmpty && pos != firmState;
    final registered = partyGstin != null;

    // ── Lines ─────────────────────────────────────────────────────────────
    final rawItems = _decodeItems(inv.items);
    final lines = <GstLine>[];

    for (final it in rawItems) {
      if (it is! Map) continue;
      final id = it['id']?.toString();
      final name = (it['name']?.toString().trim().isNotEmpty == true)
          ? it['name'].toString().trim()
          : (id != null ? (serviceNames[id] ?? 'Service') : 'Service');
      final qty = _num(it['qty']) ?? 1;
      final rateField = _num(it['rate']) ?? 0;
      final taxable = r2(_num(it['total']) ?? (qty * rateField));
      // Old invoices have no `hsn` key — the invoice screen shows them with
      // the legal-services SAC, so do the same. A key that is present but
      // blank is a real gap and is flagged below.
      var hsn = it['hsn'] == null
          ? defaultHsn
          : it['hsn'].toString().replaceAll(RegExp(r'\s'), '');
      final gstPct = _num(it['gst']) ?? 0;

      final GstTreatment treatment;
      final double rate;
      if (gstPct > 0) {
        treatment = GstTreatment.taxable;
        rate = gstPct;
      } else if (registered && hsn.startsWith(kLegalSacPrefix)) {
        treatment = GstTreatment.reverseCharge;
        rate = kRcmRate;
      } else {
        treatment = GstTreatment.exempt;
        rate = 0;
      }
      lines.add(
        GstLine(
          itemName: name,
          hsn: hsn,
          qty: qty,
          taxable: taxable,
          rate: rate,
          treatment: treatment,
        ),
      );

      // Per-line checks.
      if (hsn.isEmpty) {
        issue(
          GstSeverity.error,
          'HSN_MISSING',
          '"$name" has no HSN/SAC code (mandatory in the HSN summary).',
        );
      } else if (!RegExp(r'^\d{4,8}$').hasMatch(hsn)) {
        issue(
          GstSeverity.error,
          'HSN_INVALID',
          '"$name" has an invalid HSN/SAC "$hsn" (expected 4–8 digits).',
        );
      }
      if (gstPct > 0) {
        if (!_validRates.contains(gstPct)) {
          issue(
            GstSeverity.warning,
            'RATE_UNUSUAL',
            '"$name" uses GST rate $gstPct %, which is not a standard slab.',
          );
        }
        final stored = _num(it['gst_amount']);
        final expected = taxable * gstPct / 100;
        if (stored != null && (stored - expected).abs() > 1) {
          issue(
            GstSeverity.error,
            'TAX_MISMATCH',
            '"$name": GST on the invoice is ₹${stored.toStringAsFixed(2)} but '
                '$gstPct % of ₹${taxable.toStringAsFixed(2)} is '
                '₹${expected.toStringAsFixed(2)}.',
          );
        }
        if (hsn.startsWith(kLegalSacPrefix)) {
          issue(
            GstSeverity.warning,
            'LEGAL_WITH_GST',
            '"$name" is a legal service (SAC $hsn) but GST was charged on it. '
                'Legal services by advocates are normally reverse charge (to '
                'businesses) or exempt — CA to confirm.',
          );
        }
      }
    }

    if (lines.isEmpty) {
      // No item detail: keep the money visible, but flag it.
      final total = r2(inv.grandTotal ?? 0);
      lines.add(
        GstLine(
          itemName: 'Services',
          hsn: defaultHsn,
          qty: 1,
          taxable: total,
          rate: 0,
          treatment: GstTreatment.exempt,
        ),
      );
      issue(
        GstSeverity.error,
        'NO_ITEMS',
        'Invoice has no item details; its total ₹${total.toStringAsFixed(2)} '
            'is shown as exempt until items are added.',
      );
    }

    final gi = GstInvoice(
      id: inv.id,
      number: number,
      date: date,
      partyName: partyName,
      gstin: partyGstin,
      pos: pos,
      posAssumed: posAssumed,
      inter: inter,
      lines: lines,
    );
    out.add(gi);

    if (gi.isMixed) {
      issue(
        GstSeverity.error,
        'MIXED_RCM',
        'Invoice mixes reverse-charge and normal-charge services. GSTR-1 '
            'allows one reverse-charge flag per invoice, so only the normal-charge '
            'lines are filed — split this invoice.',
      );
    } else if (gi.hasRcm) {
      issue(
        GstSeverity.info,
        'RCM_APPLIED',
        'Legal service to a GST-registered client: filed under reverse charge '
            '(client pays 18 %). If the client\'s turnover is up to ₹20 lakh the '
            'supply is exempt instead — CA to confirm.',
      );
    }
  }

  // ── Series checks ─────────────────────────────────────────────────────────
  final seen = <String>{};
  for (final d in docs.where((d) => !d.cancelled)) {
    if (!seen.add(d.number)) {
      issues.add(
        GstIssue(
          GstSeverity.error,
          'DUPLICATE_NUMBER',
          'Invoice number is used more than once.',
          invoiceNumber: d.number,
          date: d.date,
        ),
      );
    }
  }

  final byPrefix = <String, List<({int seq, GstDoc doc})>>{};
  for (final d in docs) {
    final s = splitInvoiceNumber(d.number);
    if (s == null) continue;
    byPrefix.putIfAbsent(s.prefix, () => []).add((seq: s.seq, doc: d));
  }
  for (final e in byPrefix.entries) {
    final list = e.value..sort((a, b) => a.seq.compareTo(b.seq));
    final present = {for (final x in list) x.seq};
    for (var n = list.first.seq; n <= list.last.seq; n++) {
      if (!present.contains(n)) {
        // Anchor the gap to the date of the next document.
        final next = list.firstWhere((x) => x.seq > n).doc;
        issues.add(
          GstIssue(
            GstSeverity.warning,
            'SERIES_GAP',
            'Invoice ${e.key}${n.toString().padLeft(list.first.doc.number.length - e.key.length, '0')} '
                'is missing from the series (deleted or never issued) — it is '
                'counted as cancelled in the document summary.',
            date: next.date,
          ),
        );
      }
    }
  }

  return GstDataset(
    firmGstin: gstin,
    firmState: firmState,
    invoices: out,
    docs: docs,
    issues: issues,
  );
}
