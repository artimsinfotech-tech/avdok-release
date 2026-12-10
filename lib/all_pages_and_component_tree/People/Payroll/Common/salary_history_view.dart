import 'dart:convert';
import 'package:avdok/Global/layout/responsive_layout.dart';

import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../../../database/database.dart';
import '../../../../services/globals.dart';
import 'add_or_edit_salary_and_payout.dart';

/// Right-side slide-over drawer displaying the employee's salary history
/// in a timeline UI format matching the application's activity logs design.
class SalaryHistoryView extends StatefulWidget {
  final String employeeId;
  final String employeeName;
  final VoidCallback? onClose;

  const SalaryHistoryView({
    super.key,
    required this.employeeId,
    required this.employeeName,
    this.onClose,
  });

  @override
  State<SalaryHistoryView> createState() => _SalaryHistoryViewState();
}

class _SalaryHistoryViewState extends State<SalaryHistoryView> {
  final NumberFormat _currency = NumberFormat('#,##0.00');

  bool _isLoading = true;

  List<SalaryStructureComponent>? _activeComponents;
  double _activeTotal = 0.0;

  /// Past revisions parsed from per_emp_salary.salary_breakup_history
  List<_SalaryHistoryRecord> _historyRecords = [];

  @override
  void initState() {
    super.initState();
    _loadSalaryHistory();
  }

  Future<void> _loadSalaryHistory() async {
    try {
      final firmId = Globals.firmDetails?.id ?? Globals.userDetails?.firmId;
      if (firmId == null) {
        if (mounted) setState(() => _isLoading = false);
        return;
      }

      final db = AppDatabase.instance;
      final salaryRow =
          await (db.select(db.perEmpSalary)..where(
                (t) =>
                    t.firmId.equals(firmId) &
                    t.employeeId.equals(widget.employeeId) &
                    t.rowDeleted.equals(false),
              ))
              .getSingleOrNull();

      if (salaryRow != null) {
        // 1. Active structure
        if (salaryRow.activeSalaryBreakup != null &&
            salaryRow.activeSalaryBreakup!.isNotEmpty) {
          try {
            final decoded = jsonDecode(salaryRow.activeSalaryBreakup!);
            if (decoded is List) {
              _activeComponents = _parseComponents(decoded);
              _activeTotal =
                  salaryRow.totalSalary ??
                  _activeComponents!.fold(0, (sum, c) => sum + c.amount);
            }
          } catch (e) {
            debugPrint('Error decoding active salary breakup: $e');
          }
        }

        // 2. Historical revisions
        if (salaryRow.salaryBreakupHistory != null &&
            salaryRow.salaryBreakupHistory!.isNotEmpty) {
          try {
            final decoded = jsonDecode(salaryRow.salaryBreakupHistory!);
            if (decoded is List) {
              final records = <_SalaryHistoryRecord>[];
              for (final item in decoded) {
                if (item is Map) {
                  final breakupRaw = item['salary_breakup'] ?? item['breakup'];
                  final totalSalary = (item['total_salary'] as num?)
                      ?.toDouble();
                  DateTime? updatedAt;
                  if (item['updated_at'] != null) {
                    updatedAt = DateTime.tryParse(
                      item['updated_at'].toString(),
                    );
                  }

                  List<SalaryStructureComponent> comps = [];
                  if (breakupRaw is List) {
                    comps = _parseComponents(breakupRaw);
                  }
                  final total =
                      totalSalary ??
                      comps.fold<double>(0, (sum, c) => sum + c.amount);
                  records.add(
                    _SalaryHistoryRecord(
                      components: comps,
                      totalSalary: total,
                      archivedAt: updatedAt,
                    ),
                  );
                } else if (item is List) {
                  final comps = _parseComponents(item);
                  final total = comps.fold<double>(
                    0,
                    (sum, c) => sum + c.amount,
                  );
                  records.add(
                    _SalaryHistoryRecord(components: comps, totalSalary: total),
                  );
                }
              }
              // Newest archived revisions first
              _historyRecords = records.reversed.toList();
            }
          } catch (e) {
            debugPrint('Error decoding salary history: $e');
          }
        }
      }

      if (mounted) {
        setState(() => _isLoading = false);
      }
    } catch (e) {
      debugPrint('Error loading salary history: $e');
      if (mounted) setState(() => _isLoading = false);
    }
  }

  List<SalaryStructureComponent> _parseComponents(List<dynamic> list) {
    return [
      for (final item in list)
        if (item is Map<String, dynamic>)
          SalaryStructureComponent.fromJson(item)
        else if (item is Map)
          SalaryStructureComponent.fromJson(Map<String, dynamic>.from(item)),
    ];
  }

  String _fmt(double amount) => '₹${_currency.format(amount)}';

  bool get _hasAnyRecord =>
      (_activeComponents != null && _activeComponents!.isNotEmpty) ||
      _historyRecords.isNotEmpty;

  Widget _buildTimeWidget(DateTime? date, String fallback, ThemeData theme) {
    if (date == null) {
      return Text(
        fallback,
        style: theme.textTheme.labelMedium?.copyWith(
          fontWeight: FontWeight.bold,
          color: theme.colorScheme.onSurface,
        ),
        textAlign: TextAlign.right,
      );
    }

    final dt = date.isUtc ? date.toLocal() : date;
    final months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final month = months[dt.month - 1];
    final day = dt.day.toString().padLeft(2, '0');
    final hasTime = dt.hour != 0 || dt.minute != 0;

    final hour = dt.hour == 0 ? 12 : (dt.hour > 12 ? dt.hour - 12 : dt.hour);
    final min = dt.minute.toString().padLeft(2, '0');
    final period = dt.hour >= 12 ? 'PM' : 'AM';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          hasTime ? '$hour:$min $period' : '$day $month',
          style: theme.textTheme.labelMedium?.copyWith(
            fontWeight: FontWeight.bold,
            color: theme.colorScheme.onSurface,
          ),
        ),
        Text(
          hasTime ? '$day $month' : '${dt.year}',
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDesktop = !AppBreakpoints.isCompact(context);

    // Compile timeline items
    final items = <_SalaryTimelineItem>[];

    if (_activeComponents != null && _activeComponents!.isNotEmpty) {
      items.add(
        _SalaryTimelineItem(
          badgeTitle: 'Current Active',
          badgeColor: Colors.green,
          icon: Icons.check,
          fallbackDateLabel: 'Current',
          totalMonthly: _activeTotal,
          components: _activeComponents!,
        ),
      );
    }

    for (final record in _historyRecords) {
      items.add(
        _SalaryTimelineItem(
          badgeTitle: 'Archived',
          badgeColor: Colors.blueGrey,
          icon: Icons.history_rounded,
          date: record.archivedAt,
          fallbackDateLabel: 'Archived',
          totalMonthly: record.totalSalary,
          components: record.components,
        ),
      );
    }

    return SafeArea(
      child: Container(
        width: isDesktop ? 500 : double.infinity,
        constraints: BoxConstraints(
          maxWidth: isDesktop ? 500 : double.infinity,
        ),
        decoration: BoxDecoration(
          color: colorScheme.surface,
          borderRadius: isDesktop
              ? const BorderRadius.only(
                  topLeft: Radius.circular(12),
                  bottomLeft: Radius.circular(12),
                )
              : const BorderRadius.only(
                  topLeft: Radius.circular(12),
                  topRight: Radius.circular(12),
                ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── Header ──
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: colorScheme.outline.withValues(alpha: 0.6),
                  ),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: colorScheme.primary.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(
                          Icons.timeline_rounded,
                          color: colorScheme.primary,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Salary History',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            widget.employeeName,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  IconButton(
                    onPressed: () {
                      if (widget.onClose != null) {
                        widget.onClose!();
                      } else {
                        Navigator.pop(context);
                      }
                    },
                    icon: const Icon(Icons.close_rounded),
                    tooltip: 'Close',
                  ),
                ],
              ),
            ),

            // ── Timeline List ──
            Expanded(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator())
                  : !_hasAnyRecord
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.history_rounded,
                            size: 48,
                            color: colorScheme.onSurfaceVariant.withValues(
                              alpha: 0.5,
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'No salary history found',
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Salary revisions will be shown here.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant.withValues(
                                alpha: 0.7,
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.all(16.0),
                      itemCount: items.length + 1,
                      itemBuilder: (context, index) {
                        // Notice card at the top
                        if (index == 0) {
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 16.0),
                            child: Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: colorScheme.primary.withValues(
                                  alpha: 0.05,
                                ),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: colorScheme.primary.withValues(
                                    alpha: 0.2,
                                  ),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.info_outline_rounded,
                                    size: 18,
                                    color: colorScheme.primary,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Timeline of the active salary and previous archived salary revisions.',
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: colorScheme.onSurfaceVariant,
                                            fontStyle: FontStyle.italic,
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }

                        final item = items[index - 1];
                        final isLast = index == items.length;
                        final badgeColor = item.badgeColor;

                        return IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // Left Column: Time & Date
                              Container(
                                width: 75,
                                padding: const EdgeInsets.only(
                                  top: 4.0,
                                  right: 12.0,
                                ),
                                child: _buildTimeWidget(
                                  item.date,
                                  item.fallbackDateLabel,
                                  theme,
                                ),
                              ),

                              // Middle Column: Timeline Graphic (Line & Dot)
                              Column(
                                children: [
                                  Container(
                                    width: 24,
                                    height: 24,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: badgeColor.withValues(alpha: 0.15),
                                      border: Border.all(
                                        color: badgeColor,
                                        width: 2,
                                      ),
                                    ),
                                    child: Center(
                                      child: Icon(
                                        item.icon,
                                        size: 13,
                                        color: badgeColor.shade800,
                                      ),
                                    ),
                                  ),
                                  if (!isLast)
                                    Expanded(
                                      child: Container(
                                        width: 2,
                                        color: colorScheme.outline.withValues(
                                          alpha: 0.5,
                                        ),
                                      ),
                                    ),
                                ],
                              ),

                              // Right Column: Revision Card
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.only(
                                    left: 14.0,
                                    right: 4.0,
                                    bottom: 20.0,
                                  ),
                                  child: _buildRevisionCard(
                                    context,
                                    badgeTitle: item.badgeTitle,
                                    badgeColor: item.badgeColor,
                                    date: item.date,
                                    fallbackDate: item.fallbackDateLabel,
                                    totalMonthly: item.totalMonthly,
                                    components: item.components,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRevisionCard(
    BuildContext context, {
    required String badgeTitle,
    required MaterialColor badgeColor,
    required DateTime? date,
    required String fallbackDate,
    required double totalMonthly,
    required List<SalaryStructureComponent> components,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final totalAnnual = totalMonthly * 12;

    String dateSubtitle = fallbackDate;
    if (date != null) {
      dateSubtitle = DateFormat('dd MMM yyyy').format(date.toLocal());
    }

    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: theme.dividerColor.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Card Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: badgeColor.withValues(alpha: 0.08),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(9),
              ),
              border: Border(
                bottom: BorderSide(
                  color: theme.dividerColor.withValues(alpha: 0.5),
                ),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2.5,
                      ),
                      decoration: BoxDecoration(
                        color: badgeColor.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(
                          color: badgeColor.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Text(
                        badgeTitle,
                        style: textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          fontSize: 10,
                          letterSpacing: 0.4,
                          color: badgeColor.shade800,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      dateSubtitle,
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.65),
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
                Text(
                  _fmt(totalMonthly),
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: badgeColor.shade800,
                  ),
                ),
              ],
            ),
          ),

          // Card Content: Total CTC info + Breakdown
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Annual CTC: ${_fmt(totalAnnual)}',
                      style: textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onSurface.withValues(alpha: 0.7),
                      ),
                    ),
                    Text(
                      '${components.length} components',
                      style: textTheme.labelSmall?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.5),
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
                Divider(
                  height: 14,
                  color: theme.dividerColor.withValues(alpha: 0.5),
                ),
                ...components.map((item) {
                  final pct = totalMonthly > 0
                      ? ((item.amount / totalMonthly) * 100).toStringAsFixed(1)
                      : '0.0';
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            item.name,
                            style: textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        Text(
                          '$pct%',
                          style: textTheme.labelSmall?.copyWith(
                            color: colorScheme.onSurface.withValues(
                              alpha: 0.55,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          _fmt(item.amount),
                          style: textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SalaryTimelineItem {
  final String badgeTitle;
  final MaterialColor badgeColor;
  final IconData icon;
  final DateTime? date;
  final String fallbackDateLabel;
  final double totalMonthly;
  final List<SalaryStructureComponent> components;

  const _SalaryTimelineItem({
    required this.badgeTitle,
    required this.badgeColor,
    required this.icon,
    this.date,
    required this.fallbackDateLabel,
    required this.totalMonthly,
    required this.components,
  });
}

class _SalaryHistoryRecord {
  final List<SalaryStructureComponent> components;
  final double totalSalary;
  final DateTime? archivedAt;

  const _SalaryHistoryRecord({
    required this.components,
    required this.totalSalary,
    this.archivedAt,
  });
}

/// Opens the Salary History panel: a full-height modal bottom sheet with
/// safe area on phone, the right-side slide-in drawer on web/desktop.
void showSalaryHistoryView(
  BuildContext context, {
  required String employeeId,
  required String employeeName,
}) {
  final isDesktop = !AppBreakpoints.isCompact(context);
  if (!isDesktop) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => FractionallySizedBox(
        heightFactor: 1,
        child: SalaryHistoryView(
          employeeId: employeeId,
          employeeName: employeeName,
        ),
      ),
    );
    return;
  }

  showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Salary History',
    barrierColor: Colors.black.withValues(alpha: 0.5),
    transitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (context, animation, secondaryAnimation) {
      return Align(
        alignment: Alignment.centerRight,
        child: Material(
          color: Colors.transparent,
          child: SalaryHistoryView(
            employeeId: employeeId,
            employeeName: employeeName,
          ),
        ),
      );
    },
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      return SlideTransition(
        position: Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero)
            .animate(
              CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
            ),
        child: child,
      );
    },
  );
}
