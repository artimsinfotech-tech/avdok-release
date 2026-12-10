import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../Global/Components/section_card.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../database/database.dart';
import '../../../../services/globals.dart';
import '../Function/financial_reports_excel.dart';
import '../Function/generate_profit_loss_pdf.dart';
import '../Function/profit_loss_data.dart';
import '../Function/report_excel.dart';
import 'report_email_button.dart';
import 'report_excel_button.dart';
import 'report_live.dart';
import 'report_ui_parts.dart';

// Palette used across the report.
const _kIncomeColor = kReportGreen;
const _kExpenseColor = kReportRed;

/// Profit & Loss — a financial year at a glance, with quarterly and monthly
/// views. Pulls sales, expenses, payroll and staff loans together.
class ProfitLossReport extends StatefulWidget {
  const ProfitLossReport({super.key, this.testData});

  /// Pre-loaded rows that replace the local database streams (widget tests).
  @visibleForTesting
  final ({
    List<Invoice> invoices,
    List<Expense> expenses,
    List<PayslipList> payslips,
    List<Loan> loans,
  })?
  testData;

  @override
  State<ProfitLossReport> createState() => _ProfitLossReportState();
}

class _ProfitLossReportState extends State<ProfitLossReport>
    with LiveFirmReport<ProfitLossReport> {
  int _fyStart = fyStartOf(DateTime.now());
  PnlView _view = PnlView.year;

  /// Index of the focused quarter / month, or null for the whole year.
  int? _focus;

  List<Invoice> _invoices = [];
  List<Expense> _expenses = [];
  List<PayslipList> _payslips = [];
  List<Loan> _loans = [];

  final Set<String> _loaded = {};
  final List<StreamSubscription> _subs = [];

  PnlResult? _cache;
  int? _cacheFy;

  bool get _loading => _loaded.length < 4;

  @override
  void initState() {
    super.initState();
    final test = widget.testData;
    if (test != null) {
      _invoices = test.invoices;
      _expenses = test.expenses;
      _payslips = test.payslips;
      _loans = test.loans;
      _loaded.addAll(const ['invoices', 'expenses', 'payslips', 'loans']);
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
      // Firm not loaded yet — show the (empty) report instead of a spinner.
      _loaded.addAll(const ['invoices', 'expenses', 'payslips', 'loans']);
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

  PnlResult _result(int fy) {
    if (_cache == null || _cacheFy != fy) {
      _cache = computePnl(
        fyStart: fy,
        invoices: _invoices,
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

    final fys = pnlFyStarts(
      invoices: _invoices,
      expenses: _expenses,
      payslips: _payslips,
      loans: _loans,
    ).toList()..sort((a, b) => b.compareTo(a));
    final fy = fys.contains(_fyStart) ? _fyStart : fys.first;

    // Wraps onto a second line when the panel is narrow.
    final controls = Wrap(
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
    );

    if (_loading) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            SizedBox(width: double.infinity, child: controls),
            const Expanded(child: Center(child: CircularProgressIndicator())),
          ],
        ),
      );
    }

    final result = _result(fy);
    final columns = buildPnlColumns(result, _view);
    final periodCols = _view == PnlView.year
        ? <PnlColumn>[]
        : columns.sublist(0, columns.length - 1);
    final focus = (_focus != null && _focus! < periodCols.length)
        ? _focus
        : null;
    final focusCol = focus == null ? null : periodCols[focus];
    final figures = focusCol?.figures ?? result.total;
    final fyText = 'FY ${fyLabelOf(fy)}';
    final scopeText = focusCol == null
        ? '$fyText · Full year'
        : '$fyText · ${focusCol.label} (${focusCol.subLabel})';

    // The chart always shows periods: months for the full-year view.
    final chartCols = _view == PnlView.year
        ? buildPnlColumns(
            result,
            PnlView.month,
          ).where((c) => !c.isTotal).toList()
        : periodCols;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: double.infinity, child: controls),
          if (_view != PnlView.year) ...[
            const SizedBox(height: 14),
            ReportPeriodChips(
              labels: [for (final c in periodCols) c.label],
              focus: focus,
              onSelected: (i) => setState(() => _focus = i),
            ),
          ],
          const SizedBox(height: 16),

          if (result.total.isEmpty)
            SectionCard(
              title: 'Profit & Loss',
              icon: Icons.account_balance_wallet_rounded,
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
                          color: colorScheme.primary.withValues(alpha: 0.25),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'No sales, expenses or payroll recorded in $fyText',
                          style: textTheme.bodyLarge?.copyWith(
                            color: colorScheme.onSurface.withValues(alpha: 0.4),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            )
          else ...[
            _hero(figures, scopeText),
            const SizedBox(height: 16),

            LayoutBuilder(
              builder: (context, c) {
                final income = _IncomeCard(figures: figures);
                final spend = _ExpenseCard(figures: figures);
                if (c.maxWidth < 760) {
                  return Column(
                    children: [income, const SizedBox(height: 16), spend],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 2, child: income),
                    const SizedBox(width: 16),
                    Expanded(flex: 3, child: spend),
                  ],
                );
              },
            ),
            const SizedBox(height: 16),

            SectionCard(
              title: _view == PnlView.quarter
                  ? 'Income vs Expenses · by quarter'
                  : 'Income vs Expenses · by month',
              icon: Icons.bar_chart_rounded,
              headerActions: const [
                ReportLegendDot(color: kReportGreen, label: 'Income'),
                SizedBox(width: 14),
                ReportLegendDot(color: kReportRed, label: 'Expenses'),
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
              title: 'Profit & Loss Statement · $_viewLabel',
              icon: Icons.table_chart_rounded,
              headerActions: [
                SectionCardActionButton(
                  icon: Icons.picture_as_pdf_rounded,
                  tooltip: 'Export PDF',
                  onPressed: () => _exportPdf(fy, columns, result.total),
                  color: Colors.red,
                ),
                const SizedBox(width: 8),
                ReportExcelButton(
                  fileName: reportExcelFileName(
                    'Profit and Loss',
                    period: 'FY ${fyLabelOf(fy)} - $_viewLabel',
                  ),
                  buildBytes: () => buildProfitLossXlsx(
                    financialYear: fyLabelOf(fy),
                    viewLabel: _viewLabel,
                    columns: columns,
                    total: result.total,
                    firmName: Globals.firmDetails?.firmName ?? '',
                  ),
                ),
                const SizedBox(width: 8),
                ReportEmailButton(
                  reportTitle: 'Profit & Loss',
                  periodLabel: 'FY ${fyLabelOf(fy)} - $_viewLabel',
                  pdfFileName:
                      'Profit and Loss (FY ${fyLabelOf(fy)} - $_viewLabel)',
                  buildPdf: () async => generateProfitLossPdf(
                    financialYear: fyLabelOf(fy),
                    viewLabel: _viewLabel,
                    columns: columns,
                    total: result.total,
                    firmDetails: await loadReportFirmRecord(),
                  ),
                  excelFileName: reportExcelFileName(
                    'Profit and Loss',
                    period: 'FY ${fyLabelOf(fy)} - $_viewLabel',
                  ),
                  buildExcel: () => buildProfitLossXlsx(
                    financialYear: fyLabelOf(fy),
                    viewLabel: _viewLabel,
                    columns: columns,
                    total: result.total,
                    firmName: Globals.firmDetails?.firmName ?? '',
                  ),
                ),
              ],
              children: [_StatementTable(columns: columns, focus: focus)],
            ),
            const SizedBox(height: 16),

            _OutsideProfitCard(
              figures: figures,
              loanOutstanding: result.loanOutstanding,
            ),
            const SizedBox(height: 16),

            _notes(result.total.payslipCount),
            const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }

  // ── Pieces ────────────────────────────────────────────────────────────────

  Widget _hero(PnlFigures f, String scope) {
    final isProfit = f.profit >= 0;
    final margin = f.marginPercent;
    final spentPct = f.income > 0
        ? (f.totalExpenses / f.income * 100).round()
        : null;

    String sentence;
    if (f.income <= 0 && f.totalExpenses <= 0) {
      sentence = 'Nothing was earned or spent in this period.';
    } else if (spentPct == null) {
      sentence =
          'No sales were recorded in this period, so the money spent '
          'shows up as a loss.';
    } else if (isProfit) {
      sentence =
          'For every ₹100 you earned, ₹$spentPct went on expenses and '
          '₹${100 - spentPct} stayed with you as profit.';
    } else {
      sentence =
          'You spent ₹$spentPct for every ₹100 you earned — '
          '₹${spentPct - 100} more than you brought in.';
    }

    return ReportHeroCard(
      isPositive: isProfit,
      title: isProfit ? 'Net Profit' : 'Net Loss',
      scope: scope,
      amount: formatInr(f.profit.abs()),
      badge: margin == null
          ? null
          : '${margin >= 0 ? '' : '−'}${margin.abs().toStringAsFixed(1)}% margin',
      sentence: sentence,
      usedShare: f.income > 0 ? f.totalExpenses / f.income : 1.0,
      barLeft: spentPct != null
          ? 'Spent $spentPct% of income'
          : 'Spent ${formatInr(f.totalExpenses)}',
      barRight: (isProfit && spentPct != null)
          ? 'Kept ${100 - spentPct}%'
          : null,
      stats: [
        ReportHeroStat(
          'Total Income',
          formatInr(f.income),
          Icons.south_west_rounded,
        ),
        ReportHeroStat(
          'Total Expenses',
          formatInr(f.totalExpenses),
          Icons.north_east_rounded,
        ),
        ReportHeroStat(
          'Staff cost (payroll)',
          formatInr(f.payrollCost),
          Icons.groups_rounded,
        ),
      ],
    );
  }

  ReportBarGroup _group(PnlColumn p) {
    final f = p.figures;
    return ReportBarGroup(
      label: p.label,
      a: f.income,
      b: f.totalExpenses,
      topText: f.isEmpty
          ? null
          : '${f.profit >= 0 ? '+' : ''}${formatInrCompact(f.profit)}',
      topColor: f.profit >= 0 ? _kIncomeColor : _kExpenseColor,
      tooltip:
          '${p.label} ${p.subLabel}\n'
          'Income: ${formatInr(f.income)}\n'
          'Expenses: ${formatInr(f.totalExpenses)}\n'
          '${f.profit >= 0 ? 'Profit' : 'Loss'}: ${formatInr(f.profit.abs())}',
    );
  }

  Widget _notes(int payslipCount) {
    return ReportNotesCard(
      notes: [
        'Income is the sale value of invoices, without GST, by invoice date.',
        'Expenses are by expense date. Payroll comes from the $payslipCount '
            'generated payslip${payslipCount == 1 ? '' : 's'} of this year '
            '(by payroll month) — months whose payslips are not generated yet '
            'are not counted.',
        'Payroll cost = salary + allowances + the employer’s PF share, minus '
            'salary not paid because of absence, paid leave or penalties.',
        'Amounts are rounded to the nearest rupee.',
      ],
    );
  }

  // ── PDF ───────────────────────────────────────────────────────────────────

  Future<void> _exportPdf(
    int fy,
    List<PnlColumn> columns,
    PnlFigures total,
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
    await openProfitLossPdf(
      context: context,
      financialYear: fyLabelOf(fy),
      viewLabel: _viewLabel,
      columns: columns,
      total: total,
      firmDetails: firmRecord,
    );
  }
}

// ---------------------------------------------------------------------------
// View toggle + period chips
// ---------------------------------------------------------------------------

// ---------------------------------------------------------------------------
// Hero card — the one number everybody wants
// ---------------------------------------------------------------------------

// ---------------------------------------------------------------------------
// Income card
// ---------------------------------------------------------------------------

class _IncomeCard extends StatelessWidget {
  final PnlFigures figures;

  const _IncomeCard({required this.figures});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final f = figures;
    final avg = f.invoiceCount > 0 ? f.sales / f.invoiceCount : 0.0;

    return SectionCard(
      title: 'Income',
      icon: Icons.south_west_rounded,
      children: [
        Text(
          'Sales (excluding GST)',
          style: tt.bodySmall?.copyWith(
            color: cs.onSurface.withValues(alpha: 0.6),
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            formatInr(f.sales),
            style: tt.headlineSmall?.copyWith(
              fontWeight: FontWeight.w800,
              color: _kIncomeColor,
            ),
          ),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ReportPill(
              icon: Icons.receipt_long_rounded,
              text:
                  '${f.invoiceCount} ${f.invoiceCount == 1 ? 'invoice' : 'invoices'}',
              color: Colors.blue,
            ),
            if (f.invoiceCount > 0)
              ReportPill(
                icon: Icons.functions_rounded,
                text: 'Avg ${formatInrCompact(avg)} / invoice',
                color: Colors.indigo,
              ),
          ],
        ),
        const SizedBox(height: 14),
        Divider(color: cs.outline.withValues(alpha: 0.4), height: 1),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Text(
                'GST collected',
                style: tt.bodySmall?.copyWith(
                  color: cs.onSurface.withValues(alpha: 0.7),
                ),
              ),
            ),
            Text(
              formatInr(f.gstCollected),
              style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Collected for the government — not counted as your income.',
          style: tt.labelSmall?.copyWith(
            color: cs.onSurface.withValues(alpha: 0.5),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Expense card — where the money went
// ---------------------------------------------------------------------------

class _ExpenseCard extends StatelessWidget {
  final PnlFigures figures;

  const _ExpenseCard({required this.figures});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final f = figures;

    final items = <({String label, double amount, Color color, IconData icon})>[
      (
        label: 'Regular expenses',
        amount: f.regularExpenses,
        color: const Color(0xFF3B82F6),
        icon: Icons.receipt_rounded,
      ),
      (
        label: 'Recurring expenses',
        amount: f.recurringExpenses,
        color: const Color(0xFF6366F1),
        icon: Icons.repeat_rounded,
      ),
      (
        label: 'Salaries',
        amount: f.salary,
        color: const Color(0xFF8B5CF6),
        icon: Icons.badge_rounded,
      ),
      (
        label: 'Allowances, bonus & incentives',
        amount: f.allowances,
        color: const Color(0xFFEC4899),
        icon: Icons.card_giftcard_rounded,
      ),
      (
        label: 'Employer PF contribution',
        amount: f.employerPf,
        color: const Color(0xFF0D9488),
        icon: Icons.savings_rounded,
      ),
    ].where((e) => e.amount.round() != 0).toList();

    final gross = items.fold<double>(0, (s, e) => s + e.amount);

    return SectionCard(
      title: 'Where the money went',
      icon: Icons.pie_chart_rounded,
      children: [
        if (items.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              'No expenses in this period.',
              style: tt.bodyMedium?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.5),
              ),
            ),
          ),
        for (final e in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(e.icon, size: 16, color: e.color),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        e.label,
                        overflow: TextOverflow.ellipsis,
                        style: tt.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Text(
                      formatInr(e.amount),
                      style: tt.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SizedBox(
                      width: 52,
                      child: Text(
                        '${(e.amount / gross * 100).toStringAsFixed(0)}%',
                        textAlign: TextAlign.right,
                        style: tt.bodySmall?.copyWith(
                          color: cs.onSurface.withValues(alpha: 0.55),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: gross <= 0 ? 0 : (e.amount / gross).clamp(0, 1),
                    minHeight: 7,
                    backgroundColor: e.color.withValues(alpha: 0.12),
                    valueColor: AlwaysStoppedAnimation<Color>(e.color),
                  ),
                ),
              ],
            ),
          ),
        if (f.deductionsSaved.round() != 0) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _kIncomeColor.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: _kIncomeColor.withValues(alpha: 0.25)),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.remove_circle_outline_rounded,
                  size: 18,
                  color: _kIncomeColor,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Salary saved through deductions',
                        style: tt.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        'Absence, paid-leave and penalty deductions',
                        style: tt.labelSmall?.copyWith(
                          color: cs.onSurface.withValues(alpha: 0.55),
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  '−${formatInr(f.deductionsSaved)}',
                  style: tt.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: _kIncomeColor,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        Divider(color: cs.outline.withValues(alpha: 0.4), height: 1),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Text(
                'Total expenses',
                style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            Text(
              formatInr(f.totalExpenses),
              style: tt.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
                color: _kExpenseColor,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Trend chart — income vs expenses per period, profit on top
// ---------------------------------------------------------------------------

// ---------------------------------------------------------------------------
// Statement table
// ---------------------------------------------------------------------------

class _StatementTable extends StatelessWidget {
  final List<PnlColumn> columns;
  final int? focus;

  const _StatementTable({required this.columns, required this.focus});

  static const double _labelW = 260;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final rows = pnlStatementRows();
    final showPct = columns.length == 1;
    final dataCount = columns.length + (showPct ? 1 : 0);
    final income = columns.first.figures.income;

    return LayoutBuilder(
      builder: (context, c) {
        final avail = c.maxWidth.isFinite ? c.maxWidth : 900.0;
        final minCol = dataCount <= 2 ? 150.0 : 108.0;
        final colW = math.max(minCol, (avail - _labelW) / dataCount);
        final width = _labelW + colW * dataCount;

        return Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: cs.outline.withValues(alpha: 0.5)),
          ),
          clipBehavior: Clip.hardEdge,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: width,
              child: Column(
                children: [
                  _header(context, colW, showPct),
                  for (final row in rows)
                    _row(context, row, colW, showPct, income),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _header(BuildContext context, double colW, bool showPct) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      color: cs.primary.withValues(alpha: 0.08),
      child: Row(
        children: [
          SizedBox(
            width: _labelW,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Text(
                'Particulars (₹)',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: cs.onSurface,
                ),
              ),
            ),
          ),
          for (var i = 0; i < columns.length; i++)
            Container(
              width: colW,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              color: focus == i ? cs.primary.withValues(alpha: 0.12) : null,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    columns[i].label,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: columns[i].isTotal ? cs.primary : cs.onSurface,
                    ),
                  ),
                  Text(
                    columns[i].subLabel,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: cs.onSurface.withValues(alpha: 0.5),
                    ),
                  ),
                ],
              ),
            ),
          if (showPct)
            SizedBox(
              width: colW,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
                child: Text(
                  '% of Income',
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: cs.onSurface,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  String _text(PnlRow row, double? v) {
    switch (row.kind) {
      case PnlRowKind.percent:
        return v == null ? '–' : '${v.toStringAsFixed(1)}%';
      case PnlRowKind.profit:
      case PnlRowKind.total:
        return formatInrPlain(v ?? 0);
      default:
        return (v == null || v.round() == 0) ? '–' : formatInrPlain(v);
    }
  }

  Widget _row(
    BuildContext context,
    PnlRow row,
    double colW,
    bool showPct,
    double income,
  ) {
    final cs = Theme.of(context).colorScheme;
    final kind = row.kind;

    // Section headers: a single tinted bar.
    if (kind == PnlRowKind.section || kind == PnlRowKind.memoHeader) {
      final memo = kind == PnlRowKind.memoHeader;
      return Container(
        width: double.infinity,
        color: memo
            ? cs.onSurface.withValues(alpha: 0.05)
            : cs.primary.withValues(alpha: 0.05),
        padding: EdgeInsets.symmetric(horizontal: 14, vertical: memo ? 9 : 8),
        child: Text(
          row.label,
          style: TextStyle(
            fontSize: memo ? 11 : 11.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.6,
            color: memo ? cs.onSurface.withValues(alpha: 0.55) : cs.primary,
          ),
        ),
      );
    }

    final bold =
        kind == PnlRowKind.total ||
        kind == PnlRowKind.subtotal ||
        kind == PnlRowKind.profit;
    final isProfit = kind == PnlRowKind.profit;
    final isMemo = kind == PnlRowKind.memo;
    final isPercent = kind == PnlRowKind.percent;
    final indent = switch (kind) {
      PnlRowKind.line || PnlRowKind.deduction || PnlRowKind.memo => 26.0,
      PnlRowKind.subtotal => 14.0,
      _ => 14.0,
    };

    Color? textColorFor(double? v) {
      if (isProfit) return (v ?? 0) >= 0 ? _kIncomeColor : _kExpenseColor;
      if (kind == PnlRowKind.deduction) return _kIncomeColor;
      if (isMemo || isPercent) return cs.onSurface.withValues(alpha: 0.6);
      return null;
    }

    Color? rowBg;
    if (kind == PnlRowKind.total) rowBg = cs.onSurface.withValues(alpha: 0.04);
    if (isProfit) {
      final v = columns.last.figures.profit;
      rowBg = (v >= 0 ? _kIncomeColor : _kExpenseColor).withValues(alpha: 0.08);
    }

    final fontSize = isProfit ? 14.0 : 12.5;

    Widget valueCell(String text, Color? color, {required bool focused}) {
      return Container(
        width: colW,
        padding: EdgeInsets.symmetric(
          horizontal: 12,
          vertical: isProfit ? 12 : 9,
        ),
        color: focused ? cs.primary.withValues(alpha: 0.06) : null,
        child: Text(
          text,
          textAlign: TextAlign.right,
          style: TextStyle(
            fontSize: fontSize,
            fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
            fontStyle: isPercent ? FontStyle.italic : FontStyle.normal,
            color: text == '–'
                ? cs.onSurface.withValues(alpha: 0.3)
                : (color ?? cs.onSurface),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: rowBg,
        border: Border(
          top: BorderSide(
            color: cs.outline.withValues(
              alpha: (kind == PnlRowKind.subtotal || kind == PnlRowKind.total)
                  ? 0.8
                  : 0.25,
            ),
          ),
        ),
      ),
      child: Row(
        children: [
          SizedBox(
            width: _labelW,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                indent,
                isProfit ? 12 : 9,
                8,
                isProfit ? 12 : 9,
              ),
              child: Text(
                row.label,
                style: TextStyle(
                  fontSize: fontSize,
                  fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
                  fontStyle: isPercent ? FontStyle.italic : FontStyle.normal,
                  color: kind == PnlRowKind.deduction
                      ? _kIncomeColor
                      : (isMemo || isPercent
                            ? cs.onSurface.withValues(alpha: 0.6)
                            : cs.onSurface),
                ),
              ),
            ),
          ),
          for (var i = 0; i < columns.length; i++)
            () {
              final v = row.value?.call(columns[i].figures);
              return valueCell(
                _text(row, v),
                textColorFor(v),
                focused: focus == i,
              );
            }(),
          if (showPct)
            () {
              String text = '';
              if (!isMemo && !isPercent && income > 0) {
                final v = row.value?.call(columns.first.figures) ?? 0;
                text = (v.round() == 0 && !isProfit && kind != PnlRowKind.total)
                    ? '–'
                    : '${(v / income * 100).toStringAsFixed(1)}%';
              }
              return valueCell(
                text,
                isProfit
                    ? ((row.value?.call(columns.first.figures) ?? 0) >= 0
                          ? _kIncomeColor
                          : _kExpenseColor)
                    : cs.onSurface.withValues(alpha: 0.6),
                focused: false,
              );
            }(),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Money that moves but is not profit
// ---------------------------------------------------------------------------

class _OutsideProfitCard extends StatelessWidget {
  final PnlFigures figures;
  final double loanOutstanding;

  const _OutsideProfitCard({
    required this.figures,
    required this.loanOutstanding,
  });

  @override
  Widget build(BuildContext context) {
    final tiles =
        <
          ({
            String label,
            String value,
            String hint,
            IconData icon,
            Color color,
          })
        >[
          (
            label: 'Staff loans given',
            value: formatInr(figures.loansGiven),
            hint:
                'Money lent to employees — it comes back, so it is not a cost.',
            icon: Icons.account_balance_rounded,
            color: const Color(0xFF3B82F6),
          ),
          (
            label: 'Loan EMI recovered',
            value: formatInr(figures.loanEmiRecovered),
            hint: 'Repaid through payroll deductions.',
            icon: Icons.published_with_changes_rounded,
            color: const Color(0xFF16A34A),
          ),
          (
            label: 'Loans still outstanding',
            value: formatInr(loanOutstanding),
            hint: 'Balance employees still owe, as of today.',
            icon: Icons.hourglass_bottom_rounded,
            color: const Color(0xFFF59E0B),
          ),
          (
            label: 'GST collected',
            value: formatInr(figures.gstCollected),
            hint: 'Belongs to the government, not to you.',
            icon: Icons.account_balance_wallet_rounded,
            color: const Color(0xFF8B5CF6),
          ),
          (
            label: 'TDS deducted by clients',
            value: formatInr(figures.tdsDeducted),
            hint: 'Tax already paid on your behalf — claim it as credit.',
            icon: Icons.receipt_long_rounded,
            color: const Color(0xFF0D9488),
          ),
        ];

    return SectionCard(
      title: 'Money in & out that is not profit',
      icon: Icons.swap_horiz_rounded,
      children: [
        ReportInfoTileGrid(
          tiles: [
            for (final t in tiles)
              ReportInfoTile(
                label: t.label,
                value: t.value,
                hint: t.hint,
                icon: t.icon,
                color: t.color,
              ),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Notes
// ---------------------------------------------------------------------------
