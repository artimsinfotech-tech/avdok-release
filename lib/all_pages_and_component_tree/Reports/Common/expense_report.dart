import 'package:avdok/Global/functions/financial_year.dart';
import 'dart:async';
import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../../../Global/Components/section_card.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../database/database.dart';
import '../../../../services/globals.dart';
import '../Function/financial_reports_excel.dart';
import '../Function/generate_expense_report_pdf.dart';
import '../Function/report_excel.dart';
import 'report_email_button.dart';
import 'report_excel_button.dart';
import 'report_live.dart';

/// Expense report — filter by financial year, month and expense type, with a
/// summary and PDF export.
class ExpenseReport extends StatefulWidget {
  const ExpenseReport({super.key});

  @override
  State<ExpenseReport> createState() => _ExpenseReportState();
}

class _ExpenseReportState extends State<ExpenseReport>
    with LiveFirmReport<ExpenseReport> {
  static const String _allYears = 'all';
  static const int _allMonths = 0;
  static const List<String> _types = ['All', 'Cash', 'Credit', 'Recurring'];

  late String _selectedFy;
  // Defaults to the current month.
  int _selectedMonth = DateTime.now().month;
  String _selectedType = 'All';

  List<Expense> _expenses = [];
  bool _loading = true;
  StreamSubscription<List<Expense>>? _expensesSub;

  @override
  void initState() {
    super.initState();
    _selectedFy = _currentFinancialYear();
    attachLiveFirm();
    _setupExpensesStream();
  }

  @override
  void dispose() {
    detachLiveFirm();
    _expensesSub?.cancel();
    super.dispose();
  }

  @override
  void restartStreams() {
    _expenses = [];
    _loading = true;
    _setupExpensesStream();
  }

  void _setupExpensesStream() {
    _expensesSub?.cancel();
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) {
      _loading = false;
      return;
    }

    final query = db.select(db.expenses)
      ..where((t) => t.rowDeleted.equals(false))
      ..where((t) => t.firmId.equals(firmId))
      ..orderBy([(t) => OrderingTerm.desc(t.date)]);

    _expensesSub = query.watch().listen((rows) {
      if (!mounted || Globals.firmDetails?.id != firmId) return;
      setState(() {
        _expenses = rows;
        _loading = false;
      });
    });
  }

  // ── Financial-year helpers (organization's financial year) ────────────────

  static int _fyStartYearOf(DateTime d) =>
      FinancialYear.current.startYearOf(d);

  /// "26-27" (or "26" for a January start).
  static String _fyLabel(int startYear) =>
      FinancialYear.current.shortLabel(startYear);

  static String _currentFinancialYear() =>
      _fyLabel(_fyStartYearOf(DateTime.now()));

  static int _fyStartYear(String fy) => 2000 + int.parse(fy.split('-').first);

  DateTime _entryDate(Expense e) => e.date ?? e.createdAt;

  String _entryType(Expense e) {
    if (e.recurringExpenseHeaderId != null) return 'Recurring';
    return e.purchaseType == 'Credit' ? 'Credit' : 'Cash';
  }

  double _paidOf(Expense e) {
    final amount = e.expenceAmount ?? 0;
    final paid = e.paymentAmount ?? 0;
    return paid > amount ? amount : paid;
  }

  List<String> _availableFinancialYears() {
    final years = <int>{_fyStartYearOf(DateTime.now())};
    for (final e in _expenses) {
      years.add(_fyStartYearOf(_entryDate(e)));
    }
    final sorted = years.toList()..sort((a, b) => b.compareTo(a));
    return sorted.map(_fyLabel).toList();
  }

  List<Expense> _filtered(String fy) {
    final list = _expenses.where((e) {
      final d = _entryDate(e);
      if (fy != _allYears && _fyStartYearOf(d) != _fyStartYear(fy)) {
        return false;
      }
      if (_selectedMonth != _allMonths && d.month != _selectedMonth) {
        return false;
      }
      if (_selectedType != 'All' && _entryType(e) != _selectedType) {
        return false;
      }
      return true;
    }).toList();
    list.sort((a, b) => _entryDate(b).compareTo(_entryDate(a)));
    return list;
  }

  String _monthLabel(String fy) {
    if (_selectedMonth == _allMonths) return 'All Months';
    if (fy == _allYears) {
      return DateFormat('MMMM').format(DateTime(2000, _selectedMonth));
    }
    final start = _fyStartYear(fy);
    final year = _selectedMonth >= FinancialYear.current.startMonth
        ? start
        : start + 1;
    return DateFormat('MMMM yyyy').format(DateTime(year, _selectedMonth));
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final availableFys = _availableFinancialYears();
    final fy = (_selectedFy == _allYears || availableFys.contains(_selectedFy))
        ? _selectedFy
        : _currentFinancialYear();

    final rows = _filtered(fy);

    double totalAmount = 0;
    double totalPaid = 0;
    for (final e in rows) {
      totalAmount += e.expenceAmount ?? 0;
      totalPaid += _paidOf(e);
    }
    final balance = totalAmount - totalPaid;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
            child: Row(
              children: [
                Expanded(child: _buildFyDropdown(availableFys, fy)),
                const SizedBox(width: 16),
                Expanded(child: _buildMonthDropdown(fy)),
                const SizedBox(width: 16),
                Expanded(child: _buildTypeDropdown()),
              ],
            ),
          ),
          const SizedBox(height: 16),

          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 60),
              child: Center(child: CircularProgressIndicator()),
            )
          else ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final isCompact = constraints.maxWidth < 600;
                  final entriesCard = _SummaryMetricCard(
                    label: 'Total Entries',
                    count: rows.length,
                    icon: Icons.receipt_long_rounded,
                    color: Colors.blue,
                  );
                  final expensesCard = _SummaryMetricCard(
                    label: 'Total Expenses',
                    amount: totalAmount,
                    icon: Icons.money_off_rounded,
                    color: Colors.red,
                  );
                  final paidCard = _SummaryMetricCard(
                    label: 'Paid',
                    amount: totalPaid,
                    icon: Icons.check_circle_outline_rounded,
                    color: Colors.green,
                  );
                  final balanceCard = _SummaryMetricCard(
                    label: 'Balance',
                    amount: balance < 0 ? 0 : balance,
                    icon: Icons.pending_actions_rounded,
                    color: balance > 0 ? Colors.orange : Colors.green,
                  );

                  if (isCompact) {
                    return Column(
                      children: [
                        Row(
                          children: [
                            Expanded(child: entriesCard),
                            const SizedBox(width: 12),
                            Expanded(child: expensesCard),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(child: paidCard),
                            const SizedBox(width: 12),
                            Expanded(child: balanceCard),
                          ],
                        ),
                      ],
                    );
                  }

                  return Row(
                    children: [
                      Expanded(child: entriesCard),
                      const SizedBox(width: 12),
                      Expanded(child: expensesCard),
                      const SizedBox(width: 12),
                      Expanded(child: paidCard),
                      const SizedBox(width: 12),
                      Expanded(child: balanceCard),
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: 16),

            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
              child: SectionCard(
                title: 'Expenses',
                icon: Icons.money_off_rounded,
                headerActions: [
                  SectionCardActionButton(
                    icon: Icons.picture_as_pdf_rounded,
                    tooltip: 'Export PDF',
                    onPressed: () => _generatePdf(rows, fy),
                    color: Colors.red,
                  ),
                  const SizedBox(width: 8),
                  ReportExcelButton(
                    fileName: reportExcelFileName(
                      'Expense Report',
                      subject: _selectedType == 'All'
                          ? 'All Types'
                          : _selectedType,
                      period:
                          '${fy == _allYears ? 'All Years' : 'FY $fy'} - ${_monthLabel(fy)}',
                    ),
                    buildBytes: () => buildExpenseReportXlsx(
                      entries: _exportEntries(rows),
                      financialYear: fy == _allYears ? 'All Years' : fy,
                      monthLabel: _monthLabel(fy),
                      typeLabel: _selectedType == 'All'
                          ? 'All Types'
                          : _selectedType,
                      firmName: Globals.firmDetails?.firmName ?? '',
                    ),
                  ),
                  const SizedBox(width: 8),
                  ReportEmailButton(
                    reportTitle: 'Expense Report',
                    periodLabel:
                        '${fy == _allYears ? 'All Years' : 'FY $fy'} - ${_monthLabel(fy)}'
                        '${_selectedType == 'All' ? '' : ' ($_selectedType)'}',
                    pdfFileName:
                        'Expense Report (${fy == _allYears ? 'All Years' : 'FY $fy'} - ${_monthLabel(fy)})',
                    buildPdf: () async => generateExpenseReportPdf(
                      entries: _exportEntries(rows),
                      financialYear: fy == _allYears ? 'All Years' : fy,
                      monthLabel: _monthLabel(fy),
                      typeLabel: _selectedType == 'All'
                          ? 'All Types'
                          : _selectedType,
                      firmDetails: await loadReportFirmRecord(),
                    ),
                    excelFileName: reportExcelFileName(
                      'Expense Report',
                      subject: _selectedType == 'All'
                          ? 'All Types'
                          : _selectedType,
                      period:
                          '${fy == _allYears ? 'All Years' : 'FY $fy'} - ${_monthLabel(fy)}',
                    ),
                    buildExcel: () => buildExpenseReportXlsx(
                      entries: _exportEntries(rows),
                      financialYear: fy == _allYears ? 'All Years' : fy,
                      monthLabel: _monthLabel(fy),
                      typeLabel: _selectedType == 'All'
                          ? 'All Types'
                          : _selectedType,
                      firmName: Globals.firmDetails?.firmName ?? '',
                    ),
                  ),
                ],
                children: [
                  rows.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 40),
                          child: _buildEmptyState(
                            icon: Icons.inbox_rounded,
                            message:
                                'No expenses found for the selected period',
                            colorScheme: colorScheme,
                            textTheme: textTheme,
                          ),
                        )
                      : ListView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: rows.length,
                          itemBuilder: (context, index) {
                            final e = rows[index];
                            return _ExpenseRow(
                              date: _entryDate(e),
                              number: e.expenceNumber,
                              details: e.expenceDetails,
                              type: _entryType(e),
                              mode: e.transactionType,
                              amount: e.expenceAmount ?? 0,
                              paid: _paidOf(e),
                              isLast: index == rows.length - 1,
                            );
                          },
                        ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ── Filters ───────────────────────────────────────────────────────────────

  Widget _buildFyDropdown(List<String> availableFys, String effectiveFy) {
    return CustomDropdown<String>(
      value: effectiveFy,
      title: 'Financial Year',
      items: [
        const DropdownMenuItem<String>(
          value: _allYears,
          child: Text('All Years'),
        ),
        ...availableFys.map(
          (fy) => DropdownMenuItem<String>(value: fy, child: Text('FY $fy')),
        ),
      ],
      onChanged: (val) {
        if (val != null) setState(() => _selectedFy = val);
      },
      hintText: 'Financial Year',
      validate: false,
      isRequired: false,
      menuMaxHeight: 280,
    );
  }

  Widget _buildMonthDropdown(String fy) {
    // Financial-year order, with the year shown when a single FY is picked.
    final monthOrder = FinancialYear.current.monthOrder;
    String labelFor(int month) {
      if (fy == _allYears) {
        return DateFormat('MMMM').format(DateTime(2000, month));
      }
      final start = _fyStartYear(fy);
      final year = month >= FinancialYear.current.startMonth
          ? start
          : start + 1;
      return DateFormat('MMMM yyyy').format(DateTime(year, month));
    }

    return CustomDropdown<int>(
      value: _selectedMonth,
      title: 'Month',
      items: [
        const DropdownMenuItem<int>(
          value: _allMonths,
          child: Text('All Months'),
        ),
        ...monthOrder.map(
          (m) => DropdownMenuItem<int>(value: m, child: Text(labelFor(m))),
        ),
      ],
      onChanged: (val) {
        if (val != null) setState(() => _selectedMonth = val);
      },
      hintText: 'Month',
      validate: false,
      isRequired: false,
      menuMaxHeight: 320,
    );
  }

  Widget _buildTypeDropdown() {
    return CustomDropdown<String>(
      value: _selectedType,
      title: 'Type',
      items: _types
          .map(
            (t) => DropdownMenuItem<String>(
              value: t,
              child: Text(t == 'All' ? 'All Types' : t),
            ),
          )
          .toList(),
      onChanged: (val) {
        if (val != null) setState(() => _selectedType = val);
      },
      hintText: 'Type',
      validate: false,
      isRequired: false,
    );
  }

  Widget _buildEmptyState({
    required IconData icon,
    required String message,
    required ColorScheme colorScheme,
    required TextTheme textTheme,
  }) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            icon,
            size: 56,
            color: colorScheme.primary.withValues(alpha: 0.25),
          ),
          const SizedBox(height: 16),
          Text(
            message,
            style: textTheme.bodyLarge?.copyWith(
              color: colorScheme.onSurface.withValues(alpha: 0.4),
            ),
          ),
        ],
      ),
    );
  }

  List<ExpenseReportEntry> _exportEntries(List<Expense> rows) {
    final ordered = [...rows]
      ..sort((a, b) => _entryDate(a).compareTo(_entryDate(b)));
    return [
      for (final e in ordered)
        ExpenseReportEntry(
          date: _entryDate(e),
          number: e.expenceNumber ?? '',
          details: e.expenceDetails ?? '',
          type: _entryType(e),
          mode: e.transactionType ?? '',
          amount: e.expenceAmount ?? 0,
          paid: _paidOf(e),
        ),
    ];
  }

  // ── PDF ───────────────────────────────────────────────────────────────────

  Future<void> _generatePdf(List<Expense> rows, String fy) async {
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

    final entries = _exportEntries(rows);

    if (!mounted) return;
    await openExpenseReportPdf(
      context: context,
      entries: entries,
      financialYear: fy == _allYears ? 'All Years' : fy,
      monthLabel: _monthLabel(fy),
      typeLabel: _selectedType == 'All' ? 'All Types' : _selectedType,
      firmDetails: firmRecord,
    );
  }
}

// ---------------------------------------------------------------------------
// Summary Metric Card
// ---------------------------------------------------------------------------

class _SummaryMetricCard extends StatelessWidget {
  final String label;
  final double? amount;
  final int? count;
  final IconData icon;
  final Color color;

  const _SummaryMetricCard({
    required this.label,
    this.amount,
    this.count,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurface.withValues(alpha: 0.6),
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  count != null
                      ? '$count'
                      : '₹${NumberFormat('#,##,##0.##').format(amount ?? 0)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Expense Row
// ---------------------------------------------------------------------------

class _ExpenseRow extends StatelessWidget {
  final DateTime date;
  final String? number;
  final String? details;
  final String type;
  final String? mode;
  final double amount;
  final double paid;
  final bool isLast;

  const _ExpenseRow({
    required this.date,
    required this.number,
    required this.details,
    required this.type,
    required this.mode,
    required this.amount,
    required this.paid,
    required this.isLast,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final currency = NumberFormat('#,##,##0.##');

    final isRecurring = type == 'Recurring';
    final (statusLabel, statusColor) = paid <= 0
        ? ('Unpaid', Colors.red)
        : paid >= amount
        ? ('Paid', Colors.green)
        : ('Partial', Colors.orange);
    final title = (details?.trim().isNotEmpty == true)
        ? details!.trim()
        : 'Expense';

    Widget badge(String text, Color color) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        style: textTheme.bodySmall?.copyWith(
          color: color,
          fontWeight: FontWeight.w500,
          fontSize: 10,
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.red.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    isRecurring
                        ? Icons.repeat_rounded
                        : Icons.money_off_rounded,
                    color: Colors.red,
                    size: 18,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      DateFormat('dd MMM yyyy').format(date),
                      style: textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onSurface.withValues(alpha: 0.7),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (number?.isNotEmpty == true)
                      Text(
                        number!,
                        style: textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurface.withValues(alpha: 0.5),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          badge(type, colorScheme.primary),
                          if (mode?.isNotEmpty == true)
                            badge(mode!, Colors.green),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '₹${currency.format(amount)}',
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: Colors.red,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: statusColor.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Text(
                      statusLabel,
                      style: textTheme.bodySmall?.copyWith(
                        color: statusColor,
                        fontWeight: FontWeight.w600,
                        fontSize: 11,
                      ),
                    ),
                  ),
                  if (paid > 0 && paid < amount)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        'Paid: ₹${currency.format(paid)}',
                        style: textTheme.bodySmall?.copyWith(
                          color: Colors.green,
                        ),
                      ),
                    ),
                  if (paid < amount)
                    Text(
                      'Pending: ₹${currency.format(amount - paid)}',
                      style: textTheme.bodySmall?.copyWith(
                        color: Colors.orange,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        if (!isLast)
          Divider(color: colorScheme.outline.withValues(alpha: 0.4), height: 1),
      ],
    );
  }
}
