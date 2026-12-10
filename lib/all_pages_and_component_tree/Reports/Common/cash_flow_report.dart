import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../Global/Components/section_card.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../database/database.dart';
import '../../../../services/globals.dart';
import '../Function/cash_flow_data.dart';
import '../Function/financial_reports_excel.dart';
import '../Function/generate_cash_flow_pdf.dart';
import '../Function/profit_loss_data.dart'
    show
        PnlView,
        formatInr,
        formatInrCompact,
        formatInrPlain,
        fyLabelOf,
        fyStartOf;
import '../Function/report_excel.dart';
import 'report_email_button.dart';
import 'report_excel_button.dart';
import 'report_live.dart';
import 'report_ui_parts.dart';

/// Cash Flow Statement — where cash really came from and went, by financial
/// year, quarter or month, with an estimated opening / closing balance.
class CashFlowReport extends StatefulWidget {
  const CashFlowReport({super.key, this.testData});

  /// Pre-loaded rows that replace the local database streams (widget tests).
  @visibleForTesting
  final ({
    List<Invoice> invoices,
    List<ReceiptPaymentData> receipts,
    List<Expense> expenses,
    List<PayslipList> payslips,
    List<Loan> loans,
  })?
  testData;

  @override
  State<CashFlowReport> createState() => _CashFlowReportState();
}

class _CashFlowReportState extends State<CashFlowReport>
    with LiveFirmReport<CashFlowReport> {
  static const _keys = [
    'invoices',
    'receipts',
    'expenses',
    'payslips',
    'loans',
  ];

  int _fyStart = fyStartOf(DateTime.now());
  PnlView _view = PnlView.year;

  /// Index of the focused quarter / month, or null for the whole year.
  int? _focus;

  List<Invoice> _invoices = [];
  List<ReceiptPaymentData> _receipts = [];
  List<Expense> _expenses = [];
  List<PayslipList> _payslips = [];
  List<Loan> _loans = [];

  final Set<String> _loaded = {};
  final List<StreamSubscription> _subs = [];

  CashResult? _cache;
  int? _cacheFy;

  bool get _loading => _loaded.length < _keys.length;

  @override
  void initState() {
    super.initState();
    final test = widget.testData;
    if (test != null) {
      _invoices = test.invoices;
      _receipts = test.receipts;
      _expenses = test.expenses;
      _payslips = test.payslips;
      _loans = test.loans;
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
    _receipts = [];
    _expenses = [];
    _payslips = [];
    _loans = [];
    _cache = null;
    _initStreams();
  }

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

    _listen<Invoice>(
      (db.select(db.invoices)
            ..where((t) => t.firmId.equals(firmId))
            ..where((t) => t.rowDeleted.equals(false)))
          .watch(),
      'invoices',
      (rows) => _invoices = rows,
    );
    _listen<ReceiptPaymentData>(
      (db.select(db.receiptPayment)
            ..where((t) => t.firmId.equals(firmId))
            ..where((t) => t.rowDeleted.equals(false)))
          .watch(),
      'receipts',
      (rows) => _receipts = rows,
    );
    _listen<Expense>(
      (db.select(db.expenses)
            ..where((t) => t.firmId.equals(firmId))
            ..where((t) => t.rowDeleted.equals(false)))
          .watch(),
      'expenses',
      (rows) => _expenses = rows,
    );
    _listen<PayslipList>(
      (db.select(db.payslipLists)
            ..where((t) => t.firmId.equals(firmId))
            ..where((t) => t.rowDeleted.equals(false)))
          .watch(),
      'payslips',
      (rows) => _payslips = rows,
    );
    _listen<Loan>(
      (db.select(db.loans)
            ..where((t) => t.firmId.equals(firmId))
            ..where((t) => t.rowDeleted.equals(false)))
          .watch(),
      'loans',
      (rows) => _loans = rows,
    );
  }

  CashResult _result(int fy) {
    if (_cache == null || _cacheFy != fy) {
      _cache = computeCashFlow(
        fyStart: fy,
        invoices: _invoices,
        receipts: _receipts,
        expenses: _expenses,
        payslips: _payslips,
        loans: _loans,
      );
      _cacheFy = fy;
    }
    return _cache!;
  }

  String get _viewLabel => switch (_view) {
    PnlView.year => 'Full Year',
    PnlView.quarter => 'Quarterly',
    PnlView.month => 'Monthly',
  };

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final fys = cashFyStarts(
      invoices: _invoices,
      receipts: _receipts,
      expenses: _expenses,
      payslips: _payslips,
      loans: _loans,
    ).toList()..sort((a, b) => b.compareTo(a));
    final fy = fys.contains(_fyStart) ? _fyStart : fys.first;

    // Wraps onto a second line when the panel is narrow.
    final controls = SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.end,
        spacing: 16,
        runSpacing: 12,
        children: [
          SizedBox(
            width: 240,
            child: CustomDropdown<int>(
              value: fy,
              title: 'Financial Year',
              items: fys
                  .map(
                    (y) => DropdownMenuItem<int>(
                      value: y,
                      child: Text('FY ${fyLabelOf(y)}'),
                    ),
                  )
                  .toList(),
              onChanged: (v) {
                if (v == null) return;
                setState(() {
                  _fyStart = v;
                  _focus = null;
                });
              },
              hintText: 'Financial Year',
              validate: false,
              isRequired: false,
              menuMaxHeight: 280,
            ),
          ),
          ReportViewPicker(
            selected: _view,
            onChanged: (v) => setState(() {
              _view = v;
              _focus = null;
            }),
          ),
        ],
      ),
    );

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

    final result = _result(fy);
    final columns = buildCashColumns(result, _view);
    final fyTotal = columns.firstWhere((c) => c.isTotal);
    final periodCols = _view == PnlView.year
        ? <CashColumn>[]
        : columns.where((c) => !c.isTotal).toList();
    final focus = (_focus != null && _focus! < periodCols.length)
        ? _focus
        : null;
    final active = focus == null ? fyTotal : periodCols[focus];
    final f = active.figures;
    final fyText = 'FY ${fyLabelOf(fy)}';
    final scopeText = focus == null
        ? '$fyText · Full year'
        : '$fyText · ${active.label} (${active.subLabel})';

    // The chart always shows periods: months for the full-year view.
    final chartCols = _view == PnlView.year
        ? buildCashColumns(
            result,
            PnlView.month,
          ).where((c) => !c.isTotal).toList()
        : periodCols;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          controls,
          if (_view != PnlView.year) ...[
            const SizedBox(height: 14),
            ReportPeriodChips(
              labels: [for (final c in periodCols) c.label],
              focus: focus,
              onSelected: (i) => setState(() => _focus = i),
            ),
          ],
          const SizedBox(height: 16),

          if (result.total.isEmpty && result.opening == 0)
            _emptyCard(colorScheme, textTheme, fyText)
          else ...[
            _hero(f, active, scopeText),
            const SizedBox(height: 16),

            LayoutBuilder(
              builder: (context, c) {
                final came = _cameFromCard(f);
                final went = _wentToCard(f);
                if (c.maxWidth < 760) {
                  return Column(
                    children: [came, const SizedBox(height: 16), went],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: came),
                    const SizedBox(width: 16),
                    Expanded(child: went),
                  ],
                );
              },
            ),
            const SizedBox(height: 16),

            SectionCard(
              title: _view == PnlView.quarter
                  ? 'Cash in vs Cash out · by quarter'
                  : 'Cash in vs Cash out · by month',
              icon: Icons.bar_chart_rounded,
              headerActions: const [
                ReportLegendDot(color: kReportGreen, label: 'Cash in'),
                SizedBox(width: 14),
                ReportLegendDot(color: kReportRed, label: 'Cash out'),
              ],
              children: [
                ReportBarChart(
                  key: ValueKey('$fy-$_view'),
                  groups: [for (final c in chartCols) _group(c)],
                  focus: _view == PnlView.year ? null : focus,
                  onTap: _view == PnlView.year
                      ? null
                      : (i) => setState(() => _focus = focus == i ? null : i),
                ),
              ],
            ),
            const SizedBox(height: 16),

            SectionCard(
              title: 'Cash Flow Statement · $_viewLabel',
              icon: Icons.table_chart_rounded,
              headerActions: [
                SectionCardActionButton(
                  icon: Icons.picture_as_pdf_rounded,
                  tooltip: 'Export PDF',
                  onPressed: () => _exportPdf(fy, columns, fyTotal),
                  color: Colors.red,
                ),
                const SizedBox(width: 8),
                ReportExcelButton(
                  fileName: reportExcelFileName(
                    'Cash Flow',
                    period: 'FY ${fyLabelOf(fy)} - $_viewLabel',
                  ),
                  buildBytes: () => buildCashFlowXlsx(
                    financialYear: fyLabelOf(fy),
                    viewLabel: _viewLabel,
                    columns: columns,
                    fyTotal: fyTotal,
                    firmName: Globals.firmDetails?.firmName ?? '',
                  ),
                ),
                const SizedBox(width: 8),
                ReportEmailButton(
                  reportTitle: 'Cash Flow',
                  periodLabel: 'FY ${fyLabelOf(fy)} - $_viewLabel',
                  pdfFileName: 'Cash Flow (FY ${fyLabelOf(fy)} - $_viewLabel)',
                  buildPdf: () async => generateCashFlowPdf(
                    financialYear: fyLabelOf(fy),
                    viewLabel: _viewLabel,
                    columns: columns,
                    fyTotal: fyTotal,
                    firmDetails: await loadReportFirmRecord(),
                  ),
                  excelFileName: reportExcelFileName(
                    'Cash Flow',
                    period: 'FY ${fyLabelOf(fy)} - $_viewLabel',
                  ),
                  buildExcel: () => buildCashFlowXlsx(
                    financialYear: fyLabelOf(fy),
                    viewLabel: _viewLabel,
                    columns: columns,
                    fyTotal: fyTotal,
                    firmName: Globals.firmDetails?.firmName ?? '',
                  ),
                ),
              ],
              children: [_CashStatementTable(columns: columns, focus: focus)],
            ),
            const SizedBox(height: 16),

            SectionCard(
              title: 'Money still to move',
              icon: Icons.pending_actions_rounded,
              children: [
                ReportInfoTileGrid(
                  tiles: [
                    ReportInfoTile(
                      label: 'Still to collect from clients',
                      value: formatInr(result.receivable),
                      hint: 'Unpaid credit invoices, as of today.',
                      icon: Icons.south_west_rounded,
                      color: const Color(0xFF16A34A),
                    ),
                    ReportInfoTile(
                      label: 'Still to pay on credit expenses',
                      value: formatInr(result.payable),
                      hint: 'Credit purchases not fully paid, as of today.',
                      icon: Icons.north_east_rounded,
                      color: const Color(0xFFEF4444),
                    ),
                    ReportInfoTile(
                      label: 'Staff loans still to come back',
                      value: formatInr(result.loanOutstanding),
                      hint: 'Balance employees still owe, as of today.',
                      icon: Icons.account_balance_rounded,
                      color: const Color(0xFFF59E0B),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 16),

            ReportNotesCard(
              notes: [
                'Cash basis: each amount is counted on the day the money '
                    'moved — a client payment on its receipt date, a credit '
                    'expense on the date it was actually paid.',
                'Opening and closing cash are estimates built from the cash '
                    'flows recorded in the app. No bank opening balance is '
                    'tracked, so the true bank balance can differ.',
                'Salaries are counted on the salary paid date (net pay, '
                    'after attendance / leave deductions). PF is assumed '
                    'deposited the same day. Insurance, advance and asset '
                    'recoveries are not shown as cash out.',
                if (result.unpaidPayslips > 0)
                  '${result.unpaidPayslips} generated payslip'
                      '${result.unpaidPayslips == 1 ? ' has' : 's have'} '
                      'no paid date yet, so no salary cash is counted for '
                      '${result.unpaidPayslips == 1 ? 'it' : 'them'}.',
                'Staff loans are counted on their approval date. Amounts are '
                    'rounded to the nearest rupee.',
              ],
            ),
            const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }

  Widget _emptyCard(ColorScheme cs, TextTheme tt, String fyText) {
    return SectionCard(
      title: 'Cash Flow',
      icon: Icons.water_drop_rounded,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 40),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.inbox_rounded,
                  size: 56,
                  color: cs.primary.withValues(alpha: 0.25),
                ),
                const SizedBox(height: 16),
                Text(
                  'No cash movements recorded in $fyText',
                  style: tt.bodyLarge?.copyWith(
                    color: cs.onSurface.withValues(alpha: 0.4),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ── Pieces ────────────────────────────────────────────────────────────────

  Widget _hero(CashFigures f, CashColumn active, String scope) {
    final positive = f.netChange >= 0;
    final inn = f.totalIn;
    final out = f.totalOut;

    String sentence;
    if (f.isEmpty) {
      sentence = 'No cash moved in this period.';
    } else if (f.netChange == 0) {
      sentence = 'Exactly as much cash went out as came in.';
    } else if (positive) {
      sentence =
          'More cash came in than went out — your cash grew by '
          '${formatInr(f.netChange)}.';
    } else {
      sentence =
          'More cash went out than came in — your cash shrank by '
          '${formatInr(f.netChange.abs())}.';
    }

    final paidPct = inn > 0 ? (out / inn * 100).round() : null;

    return ReportHeroCard(
      isPositive: positive,
      title: positive ? 'Net Cash Inflow' : 'Net Cash Outflow',
      scope: scope,
      amount: formatInr(f.netChange.abs()),
      badge: 'Closing cash ${formatInrCompact(active.closing)} (est.)',
      sentence: sentence,
      usedShare: f.isEmpty ? null : (inn > 0 ? out / inn : 1.0),
      barLeft: paidPct != null
          ? 'Paid out $paidPct% of the cash received'
          : 'Paid out ${formatInr(out)} with no cash received',
      barRight: (positive && inn > 0 && paidPct != null)
          ? 'Kept ${100 - paidPct}%'
          : null,
      stats: [
        ReportHeroStat(
          'Cash received',
          formatInr(inn),
          Icons.south_west_rounded,
        ),
        ReportHeroStat(
          'Cash paid out',
          formatInr(out),
          Icons.north_east_rounded,
        ),
        ReportHeroStat(
          'From day-to-day business',
          formatInr(f.netOperating),
          Icons.storefront_rounded,
        ),
      ],
    );
  }

  Widget _cameFromCard(CashFigures f) {
    final items = <({String label, double amount, Color color, IconData icon})>[
      (
        label: 'Received from clients',
        amount: f.clientReceipts,
        color: const Color(0xFF3B82F6),
        icon: Icons.handshake_rounded,
      ),
      (
        label: 'Cash sales',
        amount: f.cashSales,
        color: const Color(0xFF0D9488),
        icon: Icons.payments_rounded,
      ),
      (
        label: 'Staff loan EMI recovered',
        amount: f.loanEmiRecovered,
        color: const Color(0xFF8B5CF6),
        icon: Icons.published_with_changes_rounded,
      ),
    ].where((e) => e.amount.round() != 0).toList();

    return _FlowCard(
      title: 'Where the cash came from',
      icon: Icons.south_west_rounded,
      totalLabel: 'Total cash in',
      total: f.totalIn,
      totalColor: kReportGreen,
      emptyText: 'No cash came in during this period.',
      items: items,
    );
  }

  Widget _wentToCard(CashFigures f) {
    final items = <({String label, double amount, Color color, IconData icon})>[
      (
        label: 'Regular expenses',
        amount: f.regularExpensesPaid,
        color: const Color(0xFF3B82F6),
        icon: Icons.receipt_rounded,
      ),
      (
        label: 'Recurring expenses',
        amount: f.recurringExpensesPaid,
        color: const Color(0xFF6366F1),
        icon: Icons.repeat_rounded,
      ),
      (
        label: 'Salaries & allowances',
        amount: f.salariesPaid,
        color: const Color(0xFF8B5CF6),
        icon: Icons.badge_rounded,
      ),
      (
        label: 'PF deposited',
        amount: f.pfDeposited,
        color: const Color(0xFF0D9488),
        icon: Icons.savings_rounded,
      ),
      (
        label: 'Loans given to staff',
        amount: f.loansGiven,
        color: const Color(0xFFF59E0B),
        icon: Icons.account_balance_rounded,
      ),
    ].where((e) => e.amount.round() != 0).toList();

    return _FlowCard(
      title: 'Where the cash went',
      icon: Icons.north_east_rounded,
      totalLabel: 'Total cash out',
      total: f.totalOut,
      totalColor: kReportRed,
      emptyText: 'No cash went out during this period.',
      items: items,
    );
  }

  ReportBarGroup _group(CashColumn c) {
    final f = c.figures;
    final net = f.netChange;
    return ReportBarGroup(
      label: c.label,
      a: f.totalIn,
      b: f.totalOut,
      topText: f.isEmpty
          ? null
          : '${net >= 0 ? '+' : ''}${formatInrCompact(net)}',
      topColor: net >= 0 ? kReportGreen : kReportRed,
      tooltip:
          '${c.label} ${c.subLabel}\n'
          'Cash in: ${formatInr(f.totalIn)}\n'
          'Cash out: ${formatInr(f.totalOut)}\n'
          '${net >= 0 ? 'Net inflow' : 'Net outflow'}: ${formatInr(net.abs())}\n'
          'Closing cash (est.): ${formatInr(c.closing)}',
    );
  }

  // ── PDF ───────────────────────────────────────────────────────────────────

  Future<void> _exportPdf(
    int fy,
    List<CashColumn> columns,
    CashColumn fyTotal,
  ) async {
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;
    Firm? firmRecord;
    if (firmId != null) {
      try {
        firmRecord = await (db.select(
          db.firms,
        )..where((t) => t.id.equals(firmId))).getSingleOrNull();
      } catch (e) {
        debugPrint('Error fetching firm details: $e');
      }
    }
    if (!mounted) return;
    await openCashFlowPdf(
      context: context,
      financialYear: fyLabelOf(fy),
      viewLabel: _viewLabel,
      columns: columns,
      fyTotal: fyTotal,
      firmDetails: firmRecord,
    );
  }
}

// ---------------------------------------------------------------------------
// Where cash came from / went
// ---------------------------------------------------------------------------

class _FlowCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final String totalLabel;
  final double total;
  final Color totalColor;
  final String emptyText;
  final List<({String label, double amount, Color color, IconData icon})> items;

  const _FlowCard({
    required this.title,
    required this.icon,
    required this.totalLabel,
    required this.total,
    required this.totalColor,
    required this.emptyText,
    required this.items,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final sum = items.fold<double>(0, (s, e) => s + e.amount);

    return SectionCard(
      title: title,
      icon: icon,
      children: [
        if (items.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              emptyText,
              style: tt.bodyMedium?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.5),
              ),
            ),
          ),
        for (final e in items)
          ReportShareRow(
            icon: e.icon,
            label: e.label,
            amountText: formatInr(e.amount),
            share: sum <= 0 ? 0 : e.amount / sum,
            color: e.color,
          ),
        Divider(color: cs.outline.withValues(alpha: 0.4), height: 1),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Text(
                totalLabel,
                style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            Text(
              formatInr(total),
              style: tt.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
                color: totalColor,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Statement table
// ---------------------------------------------------------------------------

class _CashStatementTable extends StatefulWidget {
  final List<CashColumn> columns;
  final int? focus;

  const _CashStatementTable({required this.columns, required this.focus});

  @override
  State<_CashStatementTable> createState() => _CashStatementTableState();
}

class _CashStatementTableState extends State<_CashStatementTable> {
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final rows = cashStatementRows();
    final columns = widget.columns;
    final n = columns.length;

    return LayoutBuilder(
      builder: (context, c) {
        final rawAvail = c.maxWidth.isFinite ? c.maxWidth : 900.0;
        final avail = math.max(0.0, rawAvail - 2.0);
        final isCompact = avail < 600;

        final double labelW;
        final double colW;
        final double width;
        final bool canScroll;

        if (n == 1) {
          // Single column view (Full Year) — adapts to full available width
          // so numbers and labels are never cut off.
          colW = isCompact
              ? math.min(130.0, math.max(110.0, avail * 0.34))
              : math.max(160.0, avail * 0.28);
          labelW = math.max(140.0, avail - colW);
          width = avail;
          canScroll = false;
        } else if (n == 2) {
          final targetColW = isCompact ? 95.0 : 130.0;
          if (targetColW * 2 + 150.0 <= avail) {
            colW = targetColW;
            labelW = avail - colW * 2;
            width = avail;
            canScroll = false;
          } else {
            labelW = isCompact ? 150.0 : 240.0;
            colW = targetColW;
            width = labelW + colW * 2;
            canScroll = width > avail;
          }
        } else {
          // Multiple columns (Quarters: 5, Months: 13)
          final baseLabelW = isCompact
              ? math.max(145.0, math.min(175.0, avail * 0.44))
              : 260.0;
          final minCol = isCompact ? 92.0 : 108.0;
          if (baseLabelW + minCol * n <= avail) {
            labelW = baseLabelW;
            colW = (avail - baseLabelW) / n;
            width = avail;
            canScroll = false;
          } else {
            labelW = baseLabelW;
            colW = minCol;
            width = baseLabelW + colW * n;
            canScroll = true;
          }
        }

        final tableContent = SizedBox(
          width: canScroll ? width : double.infinity,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(cs, labelW, colW, canScroll),
              for (final row in rows) _row(cs, row, labelW, colW, canScroll),
            ],
          ),
        );

        final tableBox = Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: cs.outline.withValues(alpha: 0.5)),
          ),
          clipBehavior: Clip.hardEdge,
          child: canScroll
              ? Scrollbar(
                  controller: _scrollController,
                  thumbVisibility: true,
                  child: SingleChildScrollView(
                    controller: _scrollController,
                    scrollDirection: Axis.horizontal,
                    child: tableContent,
                  ),
                )
              : tableContent,
        );

        if (!canScroll) {
          return tableBox;
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Icon(
                    Icons.swipe_rounded,
                    size: 13,
                    color: cs.primary.withValues(alpha: 0.8),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    'Swipe horizontally for all $n columns',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: cs.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                ],
              ),
            ),
            tableBox,
          ],
        );
      },
    );
  }

  Widget _header(ColorScheme cs, double labelW, double colW, bool canScroll) {
    final labelWidget = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Text(
        'Particulars (₹)',
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          color: cs.onSurface,
        ),
      ),
    );

    return Container(
      color: cs.primary.withValues(alpha: 0.08),
      child: Row(
        children: [
          if (canScroll)
            SizedBox(width: labelW, child: labelWidget)
          else
            Expanded(child: labelWidget),
          for (var i = 0; i < widget.columns.length; i++)
            Container(
              width: colW,
              padding: EdgeInsets.symmetric(
                horizontal: labelW < 200 ? 8 : 12,
                vertical: 8,
              ),
              color: widget.focus == i
                  ? cs.primary.withValues(alpha: 0.12)
                  : null,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    widget.columns[i].label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: widget.columns[i].isTotal
                          ? cs.primary
                          : cs.onSurface,
                    ),
                  ),
                  Text(
                    widget.columns[i].subLabel,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: cs.onSurface.withValues(alpha: 0.5),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _row(
    ColorScheme cs,
    CashRow row,
    double labelW,
    double colW,
    bool canScroll,
  ) {
    final kind = row.kind;

    if (kind == CashRowKind.section) {
      return Container(
        width: double.infinity,
        color: cs.primary.withValues(alpha: 0.05),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Text(
          row.label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.6,
            color: cs.primary,
          ),
        ),
      );
    }

    final isNet = kind == CashRowKind.net;
    final bold = kind != CashRowKind.line;
    final indent = switch (kind) {
      CashRowKind.line => labelW < 200 ? 18.0 : 26.0,
      CashRowKind.subtotal => 14.0,
      _ => 14.0,
    };
    final fontSize = isNet ? (labelW < 200 ? 13.0 : 14.0) : 12.5;

    Color? bg;
    if (kind == CashRowKind.total) bg = cs.onSurface.withValues(alpha: 0.04);
    if (kind == CashRowKind.balance) bg = cs.primary.withValues(alpha: 0.04);
    if (isNet) {
      final v = widget.columns.last.figures.netChange;
      bg = (v >= 0 ? kReportGreen : kReportRed).withValues(alpha: 0.08);
    }

    Color? colorFor(double v) {
      if (isNet) return v >= 0 ? kReportGreen : kReportRed;
      if (kind == CashRowKind.line && v < 0) return kReportRed;
      return null;
    }

    return Container(
      decoration: BoxDecoration(
        color: bg,
        border: Border(
          top: BorderSide(
            color: cs.outline.withValues(
              alpha:
                  (kind == CashRowKind.subtotal ||
                      kind == CashRowKind.total ||
                      isNet)
                  ? 0.8
                  : 0.25,
            ),
          ),
        ),
      ),
      child: Row(
        children: [
          if (canScroll)
            SizedBox(
              width: labelW,
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  indent,
                  isNet ? 12 : 9,
                  8,
                  isNet ? 12 : 9,
                ),
                child: Text(
                  row.label,
                  style: TextStyle(
                    fontSize: fontSize,
                    fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
                    color: cs.onSurface,
                  ),
                ),
              ),
            )
          else
            Expanded(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  indent,
                  isNet ? 12 : 9,
                  8,
                  isNet ? 12 : 9,
                ),
                child: Text(
                  row.label,
                  style: TextStyle(
                    fontSize: fontSize,
                    fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
                    color: cs.onSurface,
                  ),
                ),
              ),
            ),
          for (var i = 0; i < widget.columns.length; i++)
            () {
              final v = row.value?.call(widget.columns[i]) ?? 0;
              final keepZero =
                  kind != CashRowKind.line && kind != CashRowKind.subtotal;
              final text = (v.round() == 0 && !keepZero)
                  ? '–'
                  : formatInrPlain(v);
              return Container(
                width: colW,
                padding: EdgeInsets.symmetric(
                  horizontal: labelW < 200 ? 8 : 12,
                  vertical: isNet ? 12 : 9,
                ),
                color: widget.focus == i
                    ? cs.primary.withValues(alpha: 0.06)
                    : null,
                child: Text(
                  text,
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: fontSize,
                    fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
                    color: text == '–'
                        ? cs.onSurface.withValues(alpha: 0.3)
                        : (colorFor(v) ?? cs.onSurface),
                  ),
                ),
              );
            }(),
        ],
      ),
    );
  }
}
