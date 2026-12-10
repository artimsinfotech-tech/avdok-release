import 'package:avdok/Global/widgets/app_back_button.dart';
import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../services/globals.dart';
import '../Common/attendance_reports.dart';
import '../Common/cash_flow_report.dart';
import '../Common/expense_report.dart';
import '../Common/general_ledger.dart';
import '../Common/gst_report_heads.dart';
import '../Common/gst_reports.dart';
import '../Common/leave_report.dart';
import '../Common/profit_loss_report.dart';
import '../Common/sale_analysis.dart';

class ReportItem {
  final String id;
  final String title;
  final String subtitle;
  final IconData icon;
  final String? badge;

  const ReportItem({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
    this.badge,
  });
}

class ReportsPhone extends StatefulWidget {
  const ReportsPhone({super.key});

  @override
  State<ReportsPhone> createState() => _ReportsPhoneState();
}

typedef ReportPhone = ReportsPhone;

class _ReportsPhoneState extends State<ReportsPhone> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  static const List<ReportItem> _coreReports = [
    ReportItem(
      id: 'general_ledger',
      title: 'General Ledger',
      subtitle: 'All financial transactions',
      icon: Icons.book_rounded,
    ),
    ReportItem(
      id: 'sales_analysis',
      title: 'Sales Analysis',
      subtitle: 'Revenue & invoice trends',
      icon: Icons.trending_up_rounded,
    ),
    ReportItem(
      id: 'expense_report',
      title: 'Expense Report',
      subtitle: 'Expenses by category',
      icon: Icons.money_off_rounded,
    ),
    ReportItem(
      id: 'cash_flow',
      title: 'Cash Flow Statement',
      subtitle: 'Inflows & outflows',
      icon: Icons.water_drop_rounded,
    ),
    ReportItem(
      id: 'profit_loss',
      title: 'Profit & Loss',
      subtitle: 'Income vs expenses',
      icon: Icons.account_balance_wallet_rounded,
    ),
    ReportItem(
      id: 'attendance',
      title: 'Attendance',
      subtitle: 'Employee attendance records',
      icon: Icons.calendar_month_rounded,
    ),
    ReportItem(
      id: 'leave',
      title: 'Leave',
      subtitle: 'Leave balances & history',
      icon: Icons.beach_access_rounded,
    ),
  ];

  @override
  void initState() {
    super.initState();
    Globals.firmDetailsListenable.addListener(_onFirmChanged);
  }

  @override
  void dispose() {
    _searchController.dispose();
    Globals.firmDetailsListenable.removeListener(_onFirmChanged);
    super.dispose();
  }

  void _onFirmChanged() {
    if (mounted) setState(() {});
  }

  List<ReportItem> get _filteredCoreReports {
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return _coreReports;
    return _coreReports
        .where(
          (r) =>
              r.title.toLowerCase().contains(q) ||
              r.subtitle.toLowerCase().contains(q),
        )
        .toList();
  }

  List<ReportItem> get _filteredGstReports {
    if (!firmHasGst()) return const [];
    final q = _searchQuery.trim().toLowerCase();
    final allGst = kGstSections.map(
      (s) => ReportItem(
        id: s.id,
        title: s.title,
        subtitle: s.subtitle,
        icon: s.icon,
        badge: 'GST',
      ),
    );

    if (q.isEmpty || 'gst reports gstr-1, 3b, 9 and more'.contains(q)) {
      return allGst.toList();
    }

    return allGst
        .where(
          (r) =>
              r.title.toLowerCase().contains(q) ||
              r.subtitle.toLowerCase().contains(q),
        )
        .toList();
  }

  void _openReportBottomSheet(ReportItem report) {
    FocusManager.instance.primaryFocus?.unfocus();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => ReportDetailBottomSheet(report: report),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    final coreList = _filteredCoreReports;
    final gstList = _filteredGstReports;
    final hasNoResults = coreList.isEmpty && gstList.isEmpty;

    return PhoneScaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        leading: const AppBackButton(),
        backgroundColor: colorScheme.surface,
        elevation: 0,
        title: Align(
          alignment: Alignment.centerRight,
          child: Text(
            'Reports',
            style: textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurface,
            ),
          ),
        ),
      ),
      body: GestureDetector(
        onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 80),
          children: [
            // Search Bar
            CustomTextField(
              controller: _searchController,
              hintText: 'Search reports...',
              showLeadingIcon: true,
              leadingIcon: CupertinoIcons.search,
              fillColor: colorScheme.primary.withValues(alpha: 0.05),
              onChanged: (value) {
                setState(() {
                  _searchQuery = value.toLowerCase();
                });
              },
            ),
            const SizedBox(height: 24),

            if (hasNoResults)
              Center(
                child: Padding(
                  padding: const EdgeInsets.only(top: 40),
                  child: Text(
                    _searchQuery.isEmpty
                        ? 'No reports found'
                        : 'No results for "$_searchQuery"',
                    style: textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              )
            else ...[
              // Core Reports
              for (final report in coreList)
                ReportCard(
                  report: report,
                  onTap: () => _openReportBottomSheet(report),
                ),

              // GST Reports
              if (gstList.isNotEmpty) ...[
                const SizedBox(height: 12),
                Padding(
                  padding: const EdgeInsets.only(bottom: 12, left: 4),
                  child: Text(
                    'GST REPORTS',
                    style: textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.2,
                      color: colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                ),
                for (final report in gstList)
                  ReportCard(
                    report: report,
                    onTap: () => _openReportBottomSheet(report),
                  ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class ReportCard extends StatelessWidget {
  final ReportItem report;
  final VoidCallback onTap;

  const ReportCard({super.key, required this.report, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: colorScheme.outline.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.8)),
      ),
      child: InkWell(
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: colorScheme.primary.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      report.icon,
                      color: colorScheme.primary,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                report.title,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            if (report.badge != null) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: colorScheme.primary.withValues(
                                    alpha: 0.15,
                                  ),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  report.badge!,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: colorScheme.primary,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 10,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          report.subtitle,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: colorScheme.onSurface.withValues(alpha: 0.4),
                    size: 22,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ReportDetailBottomSheet extends StatefulWidget {
  final ReportItem report;

  const ReportDetailBottomSheet({super.key, required this.report});

  @override
  State<ReportDetailBottomSheet> createState() =>
      _ReportDetailBottomSheetState();
}

class _ReportDetailBottomSheetState extends State<ReportDetailBottomSheet> {
  late String _currentReportId;

  @override
  void initState() {
    super.initState();
    _currentReportId = widget.report.id;
  }

  Widget _buildReportBody() {
    final id = _currentReportId;
    if (id == 'general_ledger') return const GeneralLedgerReport();
    if (id == 'sales_analysis') return const SaleAnalysisReport();
    if (id == 'expense_report') return const ExpenseReport();
    if (id == 'cash_flow') return const CashFlowReport();
    if (id == 'profit_loss') return const ProfitLossReport();
    if (id == 'attendance') return const AttendanceReport();
    if (id == 'leave') return const LeaveReport();

    if (gstSectionById(id) != null) {
      return GstReportsPanel(
        sectionId: id,
        onOpenSection: (newSectionId) {
          setState(() {
            _currentReportId = newSectionId;
          });
        },
      );
    }

    return Center(child: Text('Report details for ${widget.report.title}'));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    final gstSection = gstSectionById(_currentReportId);
    final displayTitle = gstSection != null
        ? 'GST · ${gstSection.title}'
        : widget.report.title;
    final displayIcon = gstSection?.icon ?? widget.report.icon;

    return SafeArea(
      child: Container(
        height: MediaQuery.of(context).size.height * 0.9,
        width: double.infinity,
        decoration: BoxDecoration(
          color: colorScheme.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Drag handle
            Center(
              child: Container(
                margin: const EdgeInsets.only(top: 10, bottom: 6),
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: colorScheme.onSurface.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),

            // Header
            Container(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: colorScheme.outline.withValues(alpha: 0.8),
                  ),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: colorScheme.primary.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      displayIcon,
                      color: colorScheme.primary,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      displayTitle,
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                    style: IconButton.styleFrom(
                      hoverColor: colorScheme.error.withValues(alpha: 0.1),
                    ),
                  ),
                ],
              ),
            ),

            // Report body
            Expanded(child: _buildReportBody()),
          ],
        ),
      ),
    );
  }
}
