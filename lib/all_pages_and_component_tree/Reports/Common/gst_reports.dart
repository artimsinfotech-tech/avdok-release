import 'package:avdok/Global/functions/financial_year.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../../../Global/Components/section_card.dart';
import '../../../../Global/functions/save_file.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../database/database.dart';
import '../../../../services/globals.dart';
import '../Function/generate_gst_pdf.dart';
import '../Function/gst_core.dart';
import '../Function/gst_export.dart';
import '../Function/gst_other_reports.dart';
import '../Function/gst_returns.dart';
import '../Function/profit_loss_data.dart' show formatInr;
import 'gst_report_heads.dart';
import 'report_email_button.dart';
import 'report_live.dart';
import 'report_ui_parts.dart';

/// The details panel of the GST card: one widget for every GST report, so the
/// period you picked stays when you switch from GSTR-1 to GSTR-3B.
class GstReportsPanel extends StatefulWidget {
  /// Which GST report to show — an id from [kGstSections].
  final String sectionId;

  /// Lets a report send the user to another one (e.g. "Review in Internal
  /// Audit").
  final ValueChanged<String>? onOpenSection;

  const GstReportsPanel({
    super.key,
    required this.sectionId,
    this.onOpenSection,
    this.testData,
  });

  /// Pre-loaded rows that replace the database (widget tests).
  @visibleForTesting
  final ({
    String gstin,
    String? state,
    String name,
    List<Invoice> invoices,
    List<Client> clients,
  })?
  testData;

  @override
  State<GstReportsPanel> createState() => _GstReportsPanelState();
}

class _GstReportsPanelState extends State<GstReportsPanel>
    with LiveFirmReport<GstReportsPanel> {
  static const _keys = ['invoices', 'clients', 'services'];

  late int _fyStart;
  bool _quarterly = false;
  late int _monthIndex;
  late int _quarterIndex;

  List<Invoice> _invoices = [];
  List<Client> _clients = [];
  Map<String, String> _serviceNames = {};

  final Set<String> _loaded = {};
  final List<StreamSubscription> _subs = [];
  GstDataset? _cache;

  bool get _loading => _loaded.length < _keys.length;

  String get _gstin =>
      widget.testData?.gstin ?? Globals.firmDetails?.gstNumber?.trim() ?? '';

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _fyStart = FinancialYear.gst.startYearOf(now);
    final currentMonthIndex = (now.month + 8) % 12; // April = 0
    _monthIndex = (currentMonthIndex + 11) % 12;
    _quarterIndex = (currentMonthIndex ~/ 3 + 3) % 4;
    final t = widget.testData;
    if (t != null) {
      _invoices = t.invoices;
      _clients = t.clients;
      _loaded.addAll(_keys);
      return;
    }
    attachLiveFirm();
    _initStreams();
  }

  @override
  void dispose() {
    detachLiveFirm();
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  @override
  void restartStreams() {
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    _loaded.clear();
    _invoices = [];
    _clients = [];
    _serviceNames = {};
    _cache = null;
    _initStreams();
  }

  /// The firm's GSTIN or state feeds the dataset (state code, intra / inter
  /// State split), so a change to either recalculates everything.
  @override
  void onFirmDetailsChanged() => _cache = null;

  void _listen<T>(
    Stream<List<T>> stream,
    String key,
    void Function(List<T>) assign,
  ) {
    _subs.add(
      stream.listen((rows) {
        if (!mounted) return;
        setState(() {
          assign(rows);
          _cache = null;
          _loaded.add(key);
        });
      }),
    );
  }

  void _initStreams() {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) {
      _loaded.addAll(_keys);
      return;
    }
    final db = AppDatabase.instance;

    // Cancelled (soft-deleted) invoices are loaded too: the document summary
    // has to count them. They never become sales.
    _listen<Invoice>(
      (db.select(db.invoices)..where((t) => t.firmId.equals(firmId))).watch(),
      'invoices',
      (rows) => _invoices = rows,
    );
    _listen<Client>(
      (db.select(db.clients)..where((t) => t.firmId.equals(firmId))).watch(),
      'clients',
      (rows) => _clients = rows,
    );
    _listen<Service>(
      (db.select(db.services)..where((t) => t.firmId.equals(firmId))).watch(),
      'services',
      (rows) => _serviceNames = {
        for (final s in rows)
          if (s.serviceName != null) s.id: s.serviceName!,
      },
    );
  }

  GstDataset get _dataset => _cache ??= buildGstDataset(
    firmGstin: _gstin,
    firmStateName: widget.testData != null
        ? widget.testData!.state
        : Globals.firmDetails?.state,
    invoices: _invoices,
    clients: _clients,
    serviceNames: _serviceNames,
  );

  GstPeriod get _period => _quarterly
      ? GstPeriod.quarter(_fyStart, _quarterIndex)
      : GstPeriod.month(_fyStart, _monthIndex);

  List<int> _financialYears() {
    final years = <int>{FinancialYear.gst.startYearOf(DateTime.now())};
    for (final i in _invoices) {
      years.add(FinancialYear.gst.startYearOf(i.invoiceDate ?? i.createdAt));
    }
    return years.toList()..sort((a, b) => b.compareTo(a));
  }

  String get _firmName =>
      widget.testData?.name ?? Globals.firmDetails?.firmName ?? '';

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final head = gstSectionById(widget.sectionId) ?? kGstSections.first;

    if (!isValidGstin(_gstin)) {
      return _Unavailable(
        icon: Icons.error_outline_rounded,
        title: 'Firm GSTIN missing or invalid',
        body: _gstin.isEmpty
            ? 'Add your firm\'s GST number to see GST reports.'
            : 'The GST number "$_gstin" on your firm profile is not a valid '
                  '15-character GSTIN.',
        needs: const [],
        onOpen: null,
      );
    }

    final fys = _financialYears();
    final fy = fys.contains(_fyStart) ? _fyStart : fys.first;
    if (fy != _fyStart) _fyStart = fy;

    final controls = _controls(fys, head.id == 'gstr9');

    if (_loading) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            controls,
            const Expanded(child: Center(child: CircularProgressIndicator())),
          ],
        ),
      );
    }

    final List<Widget> body;
    switch (head.id) {
      case 'gstr3b':
        body = _gstr3b();
      case 'gstr9':
        body = _gstr9();
      case 'gst_register':
        body = _register();
      case 'gst_audit':
        body = _audit();
      default:
        body = _gstr1();
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [controls, const SizedBox(height: 16), ...body],
      ),
    );
  }

  // ── Period bar ────────────────────────────────────────────────────────────

  Widget _controls(List<int> fys, bool yearOnly) {
    final cs = Theme.of(context).colorScheme;
    final fy = fys.contains(_fyStart) ? _fyStart : fys.first;

    final periodItems = _quarterly
        ? [
            for (var q = 0; q < 4; q++)
              DropdownMenuItem<int>(
                value: q,
                child: Text(GstPeriod.quarter(fy, q).label),
              ),
          ]
        : [
            for (var m = 0; m < 12; m++)
              DropdownMenuItem<int>(
                value: m,
                child: Text(GstPeriod.month(fy, m).label),
              ),
          ];

    return SizedBox(
      width: double.infinity,
      child: Wrap(
        spacing: 16,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.end,
        children: [
          SizedBox(
            width: 200,
            child: CustomDropdown<int>(
              value: fy,
              title: 'Financial Year',
              items: [
                for (final y in fys)
                  DropdownMenuItem<int>(
                    value: y,
                    child: Text('FY ${FinancialYear.gst.label(y)}'),
                  ),
              ],
              onChanged: (v) {
                if (v != null) setState(() => _fyStart = v);
              },
              hintText: 'Financial Year',
              validate: false,
              isRequired: false,
              menuMaxHeight: 280,
            ),
          ),
          if (!yearOnly) ...[
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Filing',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: cs.onSurface.withValues(alpha: 0.7),
                  ),
                ),
                const SizedBox(height: 6),
                _FilingToggle(
                  quarterly: _quarterly,
                  onChanged: (q) => setState(() => _quarterly = q),
                ),
              ],
            ),
            SizedBox(
              width: _quarterly ? 280 : 220,
              child: CustomDropdown<int>(
                value: _quarterly ? _quarterIndex : _monthIndex,
                title: _quarterly ? 'Quarter' : 'Month',
                items: periodItems,
                onChanged: (v) {
                  if (v == null) return;
                  setState(() {
                    if (_quarterly) {
                      _quarterIndex = v;
                    } else {
                      _monthIndex = v;
                    }
                  });
                },
                hintText: _quarterly ? 'Quarter' : 'Month',
                validate: false,
                isRequired: false,
                menuMaxHeight: 320,
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ── GSTR-1 ────────────────────────────────────────────────────────────────

  List<Widget> _gstr1() {
    final p = _period;
    final ds = _dataset;
    final g = buildGstr1(ds, p, firmName: _firmName);
    final tables = gstr1Tables(g);
    final f = g.forwardTotals;
    final periodDs = ds.forPeriod(p);
    final tax = r2(f.igst + f.cgst + f.sgst);

    // Usual due date: 11th (monthly) / 13th (quarterly, QRMP) of next month.
    final due = DateTime(p.to.year, p.to.month, _quarterly ? 13 : 11);

    return [
      _auditBanner(periodDs),
      _MetricRow(
        metrics: [
          _Metric(
            'Invoices',
            '${periodDs.invoices.length}',
            Icons.receipt_long_rounded,
            Colors.blue,
          ),
          _Metric(
            'Taxable value',
            formatInr(f.taxable),
            Icons.account_balance_wallet_rounded,
            Colors.indigo,
          ),
          _Metric(
            'GST charged',
            formatInr(tax),
            Icons.percent_rounded,
            Colors.green,
          ),
          _Metric(
            'Reverse charge',
            formatInr(g.rcmTaxable),
            Icons.swap_horiz_rounded,
            Colors.orange,
            hint: 'client pays the GST',
          ),
          _Metric(
            'Exempt',
            formatInr(g.exempt.total),
            Icons.block_rounded,
            Colors.blueGrey,
          ),
        ],
      ),
      const SizedBox(height: 16),
      SectionCard(
        title: 'GSTR-1 · ${p.label}',
        icon: Icons.outbox_rounded,
        headerActions: [
          SectionCardActionButton(
            icon: Icons.picture_as_pdf_rounded,
            tooltip: 'Export PDF',
            color: Colors.red,
            onPressed: () => _exportPdf('GSTR-1', p, tables),
          ),
          const SizedBox(width: 8),
          SectionCardActionButton(
            icon: Icons.table_view_rounded,
            tooltip: 'Export Excel (GSTR-1 offline-tool format)',
            color: Colors.green,
            onPressed: () => _exportFile(
              '${_fileBase('GSTR-1', p)}.xlsx',
              buildGstr1Xlsx(g, overview: tables),
              kMimeXlsx,
            ),
          ),
          const SizedBox(width: 8),
          SectionCardActionButton(
            icon: Icons.data_object_rounded,
            tooltip: 'Export JSON (GST offline-tool format)',
            color: Colors.indigo,
            onPressed: () => _exportFile(
              '${_fileBase('GSTR-1', p)}.json',
              Uint8List.fromList(utf8.encode(buildGstr1Json(g))),
              kMimeJson,
            ),
          ),
          const SizedBox(width: 8),
          _emailButton(
            title: 'GSTR-1',
            period: p,
            tables: tables,
            buildExcel: () => buildGstr1Xlsx(g, overview: tables),
          ),
        ],
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ReportPill(
                  icon: Icons.numbers_rounded,
                  text: 'GSTIN ${g.gstin}',
                  color: Colors.indigo,
                ),
                ReportPill(
                  icon: Icons.event_rounded,
                  text:
                      '${_quarterly ? 'Quarterly' : 'Monthly'} · period ${p.rangeLabel}',
                  color: Colors.blue,
                ),
                ReportPill(
                  icon: Icons.alarm_rounded,
                  text: 'Usual due date ${fmtDate(due)} (extensions may apply)',
                  color: Colors.orange,
                ),
              ],
            ),
          ),
          GstTableView(table: tables.first, boldRows: const {}),
          for (final n in tables.first.notes)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Note: $n',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(
                    context,
                  ).colorScheme.onSurface.withValues(alpha: 0.55),
                ),
              ),
            ),
        ],
      ),
      for (final t in tables.skip(1)) ...[
        const SizedBox(height: 16),
        _tableCard(t, icon: Icons.table_chart_rounded),
      ],
      const SizedBox(height: 16),
      ReportNotesCard(
        notes: [
          'Legal services to a GST-registered client are filed under reverse '
              'charge (client pays 18 % GST; you collect none). Services with '
              'GST charged on the invoice are filed as normal-charge sales.',
          'Legal services to clients without a GSTIN (individuals, small '
              'businesses) are exempt and appear in Nil rated / exempted (8).',
          'A client counts as registered only if its GSTIN is saved on the '
              'client. If a registered client\'s turnover is up to ₹20 lakh, '
              'the supply is exempt rather than reverse charge — your CA '
              'should confirm.',
          'Credit / debit notes, exports and advances are not recorded in '
              'Avdok, so those sections are empty.',
          'The Excel file follows the GSTR-1 offline-tool workbook and the '
              'JSON follows the offline-tool file, so both can be imported '
              'as they are. Run Internal Audit first.',
        ],
      ),
      const SizedBox(height: 8),
    ];
  }

  // ── GSTR-3B ───────────────────────────────────────────────────────────────

  List<Widget> _gstr3b() {
    final p = _period;
    final ds = _dataset;
    final r = buildGstr3b(ds, p);
    final tables = gstr3bTables(r);
    final o = r.outward;

    return [
      const ReportNotesCard(
        title: 'Service sales only · CA working paper',
        notes: [kGstServiceScopeNote],
      ),
      const SizedBox(height: 16),
      _auditBanner(ds.forPeriod(p)),
      _MetricRow(
        metrics: [
          _Metric(
            'GST charged on services',
            formatInr(r.outputTax),
            Icons.payments_rounded,
            Colors.red,
            hint: 'not final cash payable',
          ),
          _Metric(
            'Taxable services (3.1a)',
            formatInr(o.taxable),
            Icons.account_balance_wallet_rounded,
            Colors.indigo,
          ),
          _Metric(
            'Exempt (3.1c)',
            formatInr(r.exempt),
            Icons.block_rounded,
            Colors.blueGrey,
          ),
          _Metric(
            'Outward reverse charge',
            formatInr(r.rcmValue),
            Icons.swap_horiz_rounded,
            Colors.orange,
          ),
        ],
      ),
      const SizedBox(height: 16),
      for (var i = 0; i < tables.length; i++) ...[
        if (i > 0) const SizedBox(height: 16),
        _tableCard(
          tables[i],
          icon: Icons.summarize_rounded,
          actions: i == 0
              ? _tableActions(
                  title: 'GSTR-3B - Outward Services - CA Working Paper',
                  period: p,
                  tables: tables,
                )
              : const [],
        ),
      ],
    ];
  }

  // ── GSTR-9 ────────────────────────────────────────────────────────────────

  List<Widget> _gstr9() {
    final ds = _dataset;
    final r = buildGstr9(ds, _fyStart);
    final tables = gstr9Tables(r);
    final f = r.gstr1.forwardTotals;

    return [
      const ReportNotesCard(
        title: 'Annual service sales · CA working paper',
        notes: [kGstServiceScopeNote],
      ),
      const SizedBox(height: 16),
      _MetricRow(
        metrics: [
          _Metric(
            'Taxable service turnover',
            formatInr(f.taxable),
            Icons.account_balance_wallet_rounded,
            Colors.indigo,
          ),
          _Metric(
            'GST charged',
            formatInr(f.igst + f.cgst + f.sgst),
            Icons.percent_rounded,
            Colors.green,
          ),
          _Metric(
            'Reverse charge (5C)',
            formatInr(r.gstr1.rcmTaxable),
            Icons.swap_horiz_rounded,
            Colors.orange,
          ),
          _Metric(
            'Exempt (5D)',
            formatInr(r.gstr1.exempt.total),
            Icons.block_rounded,
            Colors.blueGrey,
          ),
        ],
      ),
      const SizedBox(height: 16),
      for (var i = 0; i < tables.length; i++) ...[
        if (i > 0) const SizedBox(height: 16),
        _tableCard(
          tables[i],
          icon: Icons.event_note_rounded,
          actions: i == 0
              ? _tableActions(
                  title: 'GSTR-9 - Outward Services - CA Working Paper',
                  period: r.year,
                  tables: tables,
                )
              : const [],
        ),
      ],
      const SizedBox(height: 16),
      const ReportNotesCard(
        notes: [
          'This working paper summarizes recorded service invoices for the '
              'financial year. It is not a complete GSTR-9 return.',
          'Your CA determines the filing requirements and completes any '
              'remaining sections using expense GST records and the GST portal.',
        ],
      ),
    ];
  }

  // ── Register ──────────────────────────────────────────────────────────────

  List<Widget> _register() {
    final p = _period;
    final ds = _dataset;
    final rows = buildTaxRegister(ds, p);
    final table = gstTaxRegisterTable(ds, p);
    double sum(double Function(RegisterRow) f) =>
        r2(rows.fold(0.0, (s, r) => s + f(r)));

    return [
      _auditBanner(ds.forPeriod(p)),
      _MetricRow(
        metrics: [
          _Metric(
            'Lines',
            '${rows.length}',
            Icons.list_alt_rounded,
            Colors.blue,
          ),
          _Metric(
            'Taxable value',
            formatInr(sum((r) => r.line.taxable)),
            Icons.account_balance_wallet_rounded,
            Colors.indigo,
          ),
          _Metric(
            'GST charged',
            formatInr(sum((r) => r.tax)),
            Icons.percent_rounded,
            Colors.green,
          ),
        ],
      ),
      const SizedBox(height: 16),
      _tableCard(
        table,
        icon: Icons.menu_book_rounded,
        actions: _tableActions(
          title: 'GST Tax Register',
          period: p,
          tables: [table],
        ),
      ),
    ];
  }

  // ── Internal audit ────────────────────────────────────────────────────────

  List<Widget> _audit() {
    final p = _period;
    final ds = _dataset;
    final issues = auditIssues(ds, p);
    final table = gstAuditTable(ds, p);
    int count(GstSeverity s) => issues.where((i) => i.severity == s).length;

    return [
      _MetricRow(
        metrics: [
          _Metric(
            'Errors',
            '${count(GstSeverity.error)}',
            Icons.error_rounded,
            Colors.red,
            hint: 'fix before filing',
          ),
          _Metric(
            'Warnings',
            '${count(GstSeverity.warning)}',
            Icons.warning_amber_rounded,
            Colors.orange,
            hint: 'review',
          ),
          _Metric(
            'Notes',
            '${count(GstSeverity.info)}',
            Icons.info_outline_rounded,
            Colors.blue,
            hint: 'for the CA',
          ),
        ],
      ),
      const SizedBox(height: 16),
      _tableCard(
        table,
        icon: Icons.fact_check_rounded,
        actions: _tableActions(
          title: 'Internal Audit',
          period: p,
          tables: [table],
        ),
        cellColor: (row, col, value) {
          if (col != 0) return null;
          return switch (value) {
            'Error' => Colors.red,
            'Warning' => Colors.orange.shade800,
            'Info' => Colors.blue,
            _ => null,
          };
        },
      ),
    ];
  }

  // ── Shared pieces ─────────────────────────────────────────────────────────

  Widget _auditBanner(GstDataset periodDs) {
    final e = periodDs.errorCount;
    final w = periodDs.warningCount;
    if (e == 0 && w == 0) return const SizedBox.shrink();
    final color = e > 0 ? Colors.red : Colors.orange;

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Row(
          children: [
            Icon(
              e > 0 ? Icons.error_outline_rounded : Icons.warning_amber_rounded,
              color: color,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '${[if (e > 0) '$e error${e == 1 ? '' : 's'}', if (w > 0) '$w warning${w == 1 ? '' : 's'}'].join(' and ')}'
                ' found in this period. '
                '${e > 0 ? 'Fix errors before filing.' : 'Please review them.'}',
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            if (widget.onOpenSection != null && widget.sectionId != 'gst_audit')
              TextButton(
                onPressed: () => widget.onOpenSection!('gst_audit'),
                child: const Text('Review in Internal Audit'),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _tableActions({
    required String title,
    required GstPeriod period,
    required List<GstTable> tables,
  }) => [
    SectionCardActionButton(
      icon: Icons.picture_as_pdf_rounded,
      tooltip: 'Export PDF',
      color: Colors.red,
      onPressed: () => _exportPdf(title, period, tables),
    ),
    const SizedBox(width: 8),
    SectionCardActionButton(
      icon: Icons.table_view_rounded,
      tooltip: 'Export Excel',
      color: Colors.green,
      onPressed: () => _exportFile(
        '${_fileBase(title, period)}.xlsx',
        buildTablesXlsx(tables),
        kMimeXlsx,
      ),
    ),
    const SizedBox(width: 8),
    _emailButton(
      title: title,
      period: period,
      tables: tables,
      buildExcel: () => buildTablesXlsx(tables),
    ),
  ];

  /// Email button for a GST report: PDF and/or Excel.
  Widget _emailButton({
    required String title,
    required GstPeriod period,
    required List<GstTable> tables,
    required Uint8List Function() buildExcel,
  }) {
    final periodLabel = period.isYear ? period.label : period.rangeLabel;
    return ReportEmailButton(
      reportTitle: title,
      periodLabel: periodLabel,
      pdfFileName: '${_fileBase(title, period)}.pdf',
      buildPdf: () async => generateGstPdf(
        reportTitle: title,
        periodLabel: periodLabel,
        tables: tables,
        firmDetails: await loadReportFirmRecord(),
      ),
      excelFileName: '${_fileBase(title, period)}.xlsx',
      buildExcel: buildExcel,
    );
  }

  Widget _tableCard(
    GstTable table, {
    required IconData icon,
    List<Widget> actions = const [],
    Color? Function(int row, int col, Object? value)? cellColor,
  }) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return SectionCard(
      title: table.title,
      icon: icon,
      headerActions: actions,
      children: [
        if (table.subtitle != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              table.subtitle!,
              style: tt.bodySmall?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.55),
              ),
            ),
          ),
        GstTableView(table: table, cellColor: cellColor),
        for (final n in table.notes)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Note: $n',
              style: tt.bodySmall?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.55),
              ),
            ),
          ),
      ],
    );
  }

  // ── Export ────────────────────────────────────────────────────────────────

  /// "GSTR-1 01-10-2026 to 31-10-2026" (or "GSTR-9 FY 2026-27").
  String _fileBase(String title, GstPeriod p) =>
      '$title ${p.isYear ? p.label : p.rangeLabel}';

  Future<void> _exportPdf(
    String title,
    GstPeriod period,
    List<GstTable> tables,
  ) async {
    Firm? firm;
    final firmId = Globals.firmDetails?.id;
    if (widget.testData == null && firmId != null) {
      try {
        final db = AppDatabase.instance;
        firm = await (db.select(
          db.firms,
        )..where((t) => t.id.equals(firmId))).getSingleOrNull();
      } catch (e) {
        debugPrint('Error fetching firm details: $e');
      }
    }
    if (!mounted) return;
    await openGstPdf(
      context: context,
      reportTitle: title,
      periodLabel: period.isYear ? period.label : period.rangeLabel,
      tables: tables,
      fileName: '${_fileBase(title, period)}.pdf',
      firmDetails: firm,
    );
  }

  Future<void> _exportFile(
    String fileName,
    Uint8List bytes,
    String mime,
  ) async {
    try {
      final path = await saveFileBytes(bytes, fileName, mimeType: mime);
      if (!mounted || path == null) return;
      ToastService.show(
        path == 'web_download'
            ? 'Download started: $fileName'
            : 'Saved to $path',
        type: ToastType.success,
      );
    } catch (error) {
      debugPrint('GST export failed: $error');
      if (mounted) {
        ToastService.show('Could not save $fileName', type: ToastType.error);
      }
    }
  }
}

// ---------------------------------------------------------------------------
// Monthly / Quarterly toggle
// ---------------------------------------------------------------------------

class _FilingToggle extends StatelessWidget {
  final bool quarterly;
  final ValueChanged<bool> onChanged;

  const _FilingToggle({required this.quarterly, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    Widget seg(String label, bool value) {
      final selected = quarterly == value;
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: () => onChanged(value),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? cs.primary : Colors.transparent,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: selected
                    ? cs.onPrimary
                    : cs.onSurface.withValues(alpha: 0.7),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      height: 36,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: cs.primary.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outline.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [seg('Monthly', false), seg('Quarterly', true)],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Metrics
// ---------------------------------------------------------------------------

class _Metric {
  final String label;
  final String value;
  final IconData icon;
  final Color color;
  final String? hint;

  const _Metric(this.label, this.value, this.icon, this.color, {this.hint});
}

class _MetricRow extends StatelessWidget {
  final List<_Metric> metrics;

  const _MetricRow({required this.metrics});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return LayoutBuilder(
      builder: (context, c) {
        final cols = math.min(
          metrics.length,
          c.maxWidth >= 900 ? 5 : (c.maxWidth >= 600 ? 3 : 2),
        );
        const gap = 12.0;
        final w = (c.maxWidth - gap * (cols - 1)) / cols;

        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final m in metrics)
              SizedBox(
                width: w,
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: cs.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: cs.outline.withValues(alpha: 0.5),
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: m.color.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(m.icon, color: m.color, size: 18),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              m.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: tt.bodySmall?.copyWith(
                                color: cs.onSurface.withValues(alpha: 0.6),
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 2),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                m.value,
                                style: tt.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  color: cs.onSurface,
                                ),
                              ),
                            ),
                            if (m.hint != null)
                              Text(
                                m.hint!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: tt.labelSmall?.copyWith(
                                  color: cs.onSurface.withValues(alpha: 0.45),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Table view
// ---------------------------------------------------------------------------

/// Renders a [GstTable] as a horizontally scrollable grid with a header row
/// and a bold totals row.
class GstTableView extends StatelessWidget {
  final GstTable table;

  /// Rows to draw in bold (by index) — none by default.
  final Set<int> boldRows;

  /// Colour for one cell, or null for the default.
  final Color? Function(int row, int col, Object? value)? cellColor;

  const GstTableView({
    super.key,
    required this.table,
    this.boldRows = const {},
    this.cellColor,
  });

  static const double _unit = 88;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    if (table.rows.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Text(
          table.emptyText,
          style: tt.bodyMedium?.copyWith(
            color: cs.onSurface.withValues(alpha: 0.5),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, c) {
        final base = [
          for (final col in table.columns) math.max(64.0, col.width * _unit),
        ];
        final sum = base.fold(0.0, (s, w) => s + w);
        final avail = c.maxWidth.isFinite ? c.maxWidth : sum;
        final scale = sum >= avail ? 1.0 : avail / sum;
        final widths = [for (final w in base) w * scale];

        TableRow row(
          List<Object?> cells, {
          bool bold = false,
          Color? bg,
          int? index,
        }) {
          return TableRow(
            decoration: BoxDecoration(
              color: bg,
              border: Border(
                top: BorderSide(color: cs.outline.withValues(alpha: 0.3)),
              ),
            ),
            children: [
              for (var i = 0; i < table.columns.length; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  child: Text(
                    gstCell(i < cells.length ? cells[i] : null),
                    textAlign: table.columns[i].numeric
                        ? TextAlign.right
                        : TextAlign.left,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight:
                          bold || (index != null && boldRows.contains(index))
                          ? FontWeight.w800
                          : FontWeight.w500,
                      color:
                          (index != null
                              ? cellColor?.call(
                                  index,
                                  i,
                                  i < cells.length ? cells[i] : null,
                                )
                              : null) ??
                          cs.onSurface,
                    ),
                  ),
                ),
            ],
          );
        }

        return Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: cs.outline.withValues(alpha: 0.5)),
          ),
          clipBehavior: Clip.hardEdge,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: math.max(sum, avail - 2),
              child: Table(
                defaultVerticalAlignment: TableCellVerticalAlignment.top,
                columnWidths: {
                  for (var i = 0; i < widths.length; i++)
                    i: FixedColumnWidth(widths[i]),
                },
                children: [
                  TableRow(
                    decoration: BoxDecoration(
                      color: cs.primary.withValues(alpha: 0.1),
                    ),
                    children: [
                      for (final col in table.columns)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 10,
                          ),
                          child: Text(
                            col.label,
                            textAlign: col.numeric
                                ? TextAlign.right
                                : TextAlign.left,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: cs.onSurface,
                            ),
                          ),
                        ),
                    ],
                  ),
                  for (var r = 0; r < table.rows.length; r++)
                    row(table.rows[r], index: r),
                  if (table.total != null)
                    row(
                      table.total!,
                      bold: true,
                      bg: cs.onSurface.withValues(alpha: 0.05),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// "Not available" panel
// ---------------------------------------------------------------------------

class _Unavailable extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;
  final List<String> needs;
  final ValueChanged<String>? onOpen;

  const _Unavailable({
    required this.icon,
    required this.title,
    required this.body,
    required this.needs,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: 0.08),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 36, color: cs.primary),
              ),
              const SizedBox(height: 18),
              Text(
                title,
                textAlign: TextAlign.center,
                style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 10),
              Text(
                body,
                textAlign: TextAlign.center,
                style: tt.bodyMedium?.copyWith(
                  color: cs.onSurface.withValues(alpha: 0.65),
                  height: 1.4,
                ),
              ),
              if (needs.isNotEmpty) ...[
                const SizedBox(height: 18),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'What is needed',
                    style: tt.labelLarge?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(height: 6),
                for (final n in needs)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 6, right: 8),
                          child: Container(
                            width: 5,
                            height: 5,
                            decoration: BoxDecoration(
                              color: cs.onSurface.withValues(alpha: 0.5),
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            n,
                            style: tt.bodyMedium?.copyWith(
                              color: cs.onSurface.withValues(alpha: 0.7),
                              height: 1.35,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
              if (onOpen != null) ...[
                const SizedBox(height: 14),
                OutlinedButton.icon(
                  onPressed: () => onOpen!('gstr1'),
                  icon: const Icon(Icons.outbox_rounded, size: 18),
                  label: const Text('Open GSTR-1'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
