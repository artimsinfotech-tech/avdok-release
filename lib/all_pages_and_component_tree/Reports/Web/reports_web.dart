import 'package:material_ui/material_ui.dart';
import 'package:cupertino_ui/cupertino_ui.dart';

import '../../../../Global/functions/home_tab_request.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../services/globals.dart';
import '../Common/cash_flow_report.dart';
import '../Common/expense_report.dart';
import '../Common/general_ledger.dart';
import '../Common/gst_report_heads.dart';
import '../Common/gst_reports.dart';
import '../Common/leave_report.dart';
import '../Common/profit_loss_report.dart';
import '../Common/report_heads.dart';
import '../Common/sale_analysis.dart';
import '../Common/attendance_reports.dart';

class ReportsWeb extends StatefulWidget {
  const ReportsWeb({super.key});

  @override
  State<ReportsWeb> createState() => _ReportsWebState();
}

class _ReportsWebState extends State<ReportsWeb> {
  final TextEditingController _searchController = TextEditingController();
  late FocusNode _searchFocusNode;
  String _selectedReportId = 'general_ledger';

  @override
  void initState() {
    super.initState();
    _searchFocusNode = FocusNode();

    selectedTabId.addListener(_handleTabChange);
    // The GST card depends on the firm's GST number, which can change at any
    // moment (realtime update, edit on another device).
    Globals.firmDetailsListenable.addListener(_onFirmChanged);
    SectionFocusRequest.pending.addListener(_onFocusRequest);
    // Global search may have asked for a report before this page was built.
    _onFocusRequest();
    if (selectedTabId.value == 'accounts_reports') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _searchFocusNode.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocusNode.dispose();
    selectedTabId.removeListener(_handleTabChange);
    Globals.firmDetailsListenable.removeListener(_onFirmChanged);
    SectionFocusRequest.pending.removeListener(_onFocusRequest);
    super.dispose();
  }

  /// Global search picked a report: select it and clear the list filter so
  /// its tile is visible.
  void _onFocusRequest() {
    if (!mounted) return;
    final request = SectionFocusRequest.take('accounts_reports');
    if (request == null) return;
    final id = request.targetId;
    final known =
        kReportHeads.any((r) => r.id == id) ||
        (firmHasGst() && gstSectionById(id) != null);
    if (!known) return;
    _searchController.clear();
    setState(() => _selectedReportId = id);
  }

  void _onFirmChanged() {
    if (!mounted) return;
    setState(() {
      // The firm lost its GST number while a GST report was open.
      if (_isGstSelected && !firmHasGst()) {
        _selectedReportId = kReportHeads.first.id;
      }
    });
  }

  void _handleTabChange() {
    if (selectedTabId.value == 'accounts_reports' && mounted) {
      setState(() => _selectedReportId = kReportHeads.first.id);
      Future.delayed(const Duration(milliseconds: 100), () {
        if (mounted && selectedTabId.value == 'accounts_reports') {
          _searchFocusNode.requestFocus();
        }
      });
    }
  }

  List<ReportHead> get _filteredHeads {
    final q = _searchController.text.toLowerCase();
    if (q.isEmpty) return kReportHeads;
    return kReportHeads
        .where(
          (r) =>
              r.title.toLowerCase().contains(q) ||
              r.subtitle.toLowerCase().contains(q),
        )
        .toList();
  }

  ReportHead? get _selectedReport {
    // GST reports live in their own list (only for firms with a GST number).
    if (firmHasGst()) {
      final gst = gstSectionById(
        _selectedReportId == kGstGroupId ? 'gstr1' : _selectedReportId,
      );
      if (gst != null) {
        return ReportHead(
          id: gst.id,
          title: 'GST · ${gst.title}',
          subtitle: gst.subtitle,
          icon: gst.icon,
        );
      }
    }
    try {
      return kReportHeads.firstWhere((r) => r.id == _selectedReportId);
    } catch (_) {
      return null;
    }
  }

  bool get _isGstSelected =>
      _selectedReportId == kGstGroupId ||
      gstSectionById(_selectedReportId) != null;

  List<Widget> _gstTiles() {
    if (!firmHasGst()) return const [];
    final q = _searchController.text.trim().toLowerCase();

    final groupMatches =
        q.isEmpty || 'gst reports gstr-1, 3b, 9 and more'.contains(q);
    final children = [
      for (final s in kGstSections)
        if (groupMatches ||
            s.title.toLowerCase().contains(q) ||
            s.subtitle.toLowerCase().contains(q))
          s,
    ];
    if (children.isEmpty) return const [];

    return [
      GstGroupTile(
        sections: children,
        selectedId: _selectedReportId,
        onSelected: (id) => setState(() => _selectedReportId = id),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    final filtered = _filteredHeads;
    final gstTiles = _gstTiles();
    final selected = _selectedReport;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.description_rounded,
                size: 28,
                color: colorScheme.primary,
              ),
              const SizedBox(width: 12),
              Text(
                'Reports',
                style: textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: colorScheme.onSurface,
                  letterSpacing: -0.5,
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),

          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Left Column — Report Heads List
                Expanded(
                  flex: 1,
                  child: Container(
                    decoration: BoxDecoration(
                      color: colorScheme.outline.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: colorScheme.outline.withValues(alpha: 0.8),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(16),
                          child: CustomTextField(
                            controller: _searchController,
                            focusNode: _searchFocusNode,
                            hintText: 'Search reports...',
                            showLeadingIcon: true,
                            leadingIcon: CupertinoIcons.search,
                            fillColor: colorScheme.primary.withValues(
                              alpha: 0.05,
                            ),
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                        const SizedBox(height: 4),

                        Expanded(
                          child: (filtered.isEmpty && gstTiles.isEmpty)
                              ? Center(
                                  child: Padding(
                                    padding: const EdgeInsets.only(top: 40),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          CupertinoIcons.doc_text_search,
                                          size: 48,
                                          color: colorScheme.primary.withValues(
                                            alpha: 0.3,
                                          ),
                                        ),
                                        const SizedBox(height: 16),
                                        Text(
                                          'No reports found',
                                          style: textTheme.bodyMedium?.copyWith(
                                            color: colorScheme.primary
                                                .withValues(alpha: 0.3),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                )
                              : ListView(
                                  padding: const EdgeInsets.only(
                                    left: 16,
                                    right: 16,
                                    bottom: 16,
                                  ),
                                  children: [
                                    for (final item in filtered)
                                      _ReportHeadTile(
                                        item: item,
                                        isSelected:
                                            _selectedReportId == item.id,
                                        onTap: () => setState(
                                          () => _selectedReportId = item.id,
                                        ),
                                      ),
                                    ...gstTiles,
                                  ],
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 24),

                // Right Column — Report Details
                Expanded(
                  flex: 2,
                  child: Container(
                    decoration: BoxDecoration(
                      color: colorScheme.outline.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: colorScheme.outline.withValues(alpha: 0.8),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(
                                color: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                              ),
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                selected?.icon ?? Icons.analytics_rounded,
                                color: colorScheme.primary,
                                size: 20,
                              ),
                              const SizedBox(width: 12),
                              Text(
                                selected?.title ?? 'Report',
                                style: textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),

                        Expanded(
                          child: selected == null
                              ? Center(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        Icons.ads_click_outlined,
                                        size: 48,
                                        color: colorScheme.primary.withValues(
                                          alpha: 0.3,
                                        ),
                                      ),
                                      const SizedBox(height: 16),
                                      Text(
                                        'Select a report',
                                        style: textTheme.bodyLarge?.copyWith(
                                          color: colorScheme.primary.withValues(
                                            alpha: 0.3,
                                          ),
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              : selected.id == 'general_ledger'
                              ? const GeneralLedgerReport()
                              : selected.id == 'sales_analysis'
                              ? const SaleAnalysisReport()
                              : selected.id == 'expense_report'
                              ? const ExpenseReport()
                              : selected.id == 'attendance'
                              ? const AttendanceReport()
                              : selected.id == 'leave'
                              ? const LeaveReport()
                              : selected.id == 'profit_loss'
                              ? const ProfitLossReport()
                              : selected.id == 'cash_flow'
                              ? const CashFlowReport()
                              : gstSectionById(selected.id) != null
                              ? GstReportsPanel(
                                  sectionId: selected.id,
                                  onOpenSection: (id) =>
                                      setState(() => _selectedReportId = id),
                                )
                              : SingleChildScrollView(
                                  padding: const EdgeInsets.all(24),
                                  child: _DemoReportDetail(report: selected),
                                ),
                        ),
                      ],
                    ),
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

// ─── Left-list tile ──────────────────────────────────────────────────────────

class _ReportHeadTile extends StatelessWidget {
  final ReportHead item;
  final bool isSelected;
  final VoidCallback onTap;

  const _ReportHeadTile({
    required this.item,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        onTap: onTap,
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isSelected
                  ? colorScheme.tertiary
                  : colorScheme.outline.withValues(alpha: 0.5),
              width: isSelected ? 2 : 1,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: colorScheme.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(item.icon, color: colorScheme.primary, size: 20),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      item.subtitle,
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.5),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              if (isSelected)
                Icon(
                  Icons.chevron_right_rounded,
                  color: colorScheme.primary,
                  size: 20,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─── Right-side demo detail ──────────────────────────────────────────────────

class _DemoReportDetail extends StatelessWidget {
  final ReportHead report;

  const _DemoReportDetail({required this.report});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Summary cards row
        Row(
          children: [
            _SummaryCard(
              label: 'Total Income',
              value: '\u20B9 4,25,000',
              icon: Icons.arrow_upward_rounded,
              color: Colors.green,
            ),
            const SizedBox(width: 12),
            _SummaryCard(
              label: 'Total Expenses',
              value: '\u20B9 1,82,500',
              icon: Icons.arrow_downward_rounded,
              color: Colors.red,
            ),
            const SizedBox(width: 12),
            _SummaryCard(
              label: 'Net Profit',
              value: '\u20B9 2,42,500',
              icon: Icons.trending_up_rounded,
              color: colorScheme.primary,
            ),
          ],
        ),
        const SizedBox(height: 24),

        // Section title
        Text(
          'Monthly Breakdown',
          style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 12),

        // Demo table
        _DemoTable(report: report),
        const SizedBox(height: 24),

        // Note
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: colorScheme.primary.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: colorScheme.primary.withValues(alpha: 0.2),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.info_outline_rounded,
                size: 18,
                color: colorScheme.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'This is demo data. Connect to your database to display actual report figures.',
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SummaryCard extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color color;

  const _SummaryCard({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: colorScheme.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colorScheme.outline.withValues(alpha: 0.5)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 16, color: color),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              value,
              style: textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
                color: colorScheme.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DemoTable extends StatelessWidget {
  final ReportHead report;

  const _DemoTable({required this.report});

  static const _rows = [
    ('April 2025', '\u20B9 85,000', '\u20B9 36,500', '\u20B9 48,500'),
    ('May 2025', '\u20B9 92,000', '\u20B9 41,000', '\u20B9 51,000'),
    ('June 2025', '\u20B9 78,000', '\u20B9 32,500', '\u20B9 45,500'),
    ('July 2025', '\u20B9 1,05,000', '\u20B9 45,000', '\u20B9 60,000'),
    ('August 2025', '\u20B9 65,000', '\u20B9 27,500', '\u20B9 37,500'),
  ];

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.5)),
      ),
      clipBehavior: Clip.hardEdge,
      child: Table(
        columnWidths: const {
          0: FlexColumnWidth(2),
          1: FlexColumnWidth(1.5),
          2: FlexColumnWidth(1.5),
          3: FlexColumnWidth(1.5),
        },
        children: [
          TableRow(
            decoration: BoxDecoration(
              color: colorScheme.primary.withValues(alpha: 0.08),
            ),
            children: [
              _HeaderCell('Period'),
              _HeaderCell('Income'),
              _HeaderCell('Expenses'),
              _HeaderCell('Profit'),
            ],
          ),
          ..._rows.map(
            (row) => TableRow(
              children: [
                _DataCell(row.$1, textTheme, colorScheme, isBold: true),
                _DataCell(row.$2, textTheme, colorScheme, color: Colors.green),
                _DataCell(row.$3, textTheme, colorScheme, color: Colors.red),
                _DataCell(
                  row.$4,
                  textTheme,
                  colorScheme,
                  color: colorScheme.primary,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HeaderCell extends StatelessWidget {
  final String text;
  const _HeaderCell(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Text(
        text,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          fontWeight: FontWeight.w600,
          color: Theme.of(context).colorScheme.onSurface,
        ),
      ),
    );
  }
}

class _DataCell extends StatelessWidget {
  final String text;
  final TextTheme textTheme;
  final ColorScheme colorScheme;
  final bool isBold;
  final Color? color;

  const _DataCell(
    this.text,
    this.textTheme,
    this.colorScheme, {
    this.isBold = false,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Text(
        text,
        style: textTheme.bodySmall?.copyWith(
          fontWeight: isBold ? FontWeight.w600 : FontWeight.w400,
          color: color ?? colorScheme.onSurface.withValues(alpha: 0.8),
        ),
      ),
    );
  }
}
