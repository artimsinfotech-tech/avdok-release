import 'package:avdok/Global/layout/responsive_layout.dart';

import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../../../database/database.dart';
import '../../../../services/globals.dart';
import 'add_or_edit_pf.dart';

/// Right-side slide-over drawer displaying the employee's Provident Fund
/// wage history in a timeline UI format matching the salary history design:
/// the currently active PF snapshot from
/// `per_employee_pf_config.active_pf`, followed by every archived wage
/// configuration from `pf_history` (newest first). Each snapshot carries its
/// own wage, wage type and statutory percentages, so every entry shows the
/// amounts as they were calculated at the time.
class PfHistoryView extends StatefulWidget {
  final String employeeId;
  final String employeeName;
  final VoidCallback? onClose;

  const PfHistoryView({
    super.key,
    required this.employeeId,
    required this.employeeName,
    this.onClose,
  });

  @override
  State<PfHistoryView> createState() => _PfHistoryViewState();
}

class _PfHistoryViewState extends State<PfHistoryView> {
  final NumberFormat _currency = NumberFormat('#,##0.00');

  bool _isLoading = true;

  /// Active wage configuration from per_employee_pf_config.active_pf
  PfSnapshot? _activeSnapshot;

  /// Archived wage configurations from per_employee_pf_config.pf_history,
  /// newest first.
  List<PfSnapshot> _archivedSnapshots = [];

  @override
  void initState() {
    super.initState();
    _loadPfHistory();
  }

  Future<void> _loadPfHistory() async {
    try {
      final firmId = Globals.firmDetails?.id ?? Globals.userDetails?.firmId;
      if (firmId == null) {
        if (mounted) setState(() => _isLoading = false);
        return;
      }

      final db = AppDatabase.instance;
      final pfRow =
          await (db.select(db.perEmployeePfConfigs)..where(
                (t) =>
                    t.firmId.equals(firmId) &
                    t.employeeId.equals(widget.employeeId) &
                    t.rowDeleted.equals(false),
              ))
              .getSingleOrNull();

      if (pfRow != null) {
        _activeSnapshot = PfSnapshot.decode(pfRow.activePf);
        // Newest archived configurations first
        _archivedSnapshots = PfSnapshot.decodeHistory(
          pfRow.pfHistory,
        ).reversed.toList(growable: false);
      }

      if (mounted) {
        setState(() => _isLoading = false);
      }
    } catch (e) {
      debugPrint('Error loading PF history: $e');
      if (mounted) setState(() => _isLoading = false);
    }
  }

  String _fmt(double amount) => '₹${_currency.format(amount)}';

  bool get _hasAnyRecord =>
      _activeSnapshot != null || _archivedSnapshots.isNotEmpty;

  /// '12%' for whole numbers, '8.33%' otherwise.
  String _formatPct(double pct) => pct == pct.roundToDouble()
      ? '${pct.toStringAsFixed(0)}%'
      : '${pct.toStringAsFixed(2)}%';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDesktop = !AppBreakpoints.isCompact(context);

    // Compile timeline items
    final items = <_PfTimelineItem>[];

    if (_activeSnapshot != null) {
      items.add(
        _PfTimelineItem(
          badgeTitle: 'Current Active',
          badgeColor: Colors.green,
          icon: Icons.check,
          fallbackDateLabel: 'Current',
          snapshot: _activeSnapshot!,
        ),
      );
    }

    for (final snapshot in _archivedSnapshots) {
      items.add(
        _PfTimelineItem(
          badgeTitle: 'Archived',
          badgeColor: Colors.blueGrey,
          icon: Icons.history_rounded,
          fallbackDateLabel: 'Archived',
          snapshot: snapshot,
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
                            'PF History',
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
                            'No PF configuration found',
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'PF wage changes will be shown here.',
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
                                      'Timeline of the active PF wage and previous archived PF configurations.',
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
                              // Left Column: Label
                              Container(
                                width: 75,
                                padding: const EdgeInsets.only(
                                  top: 4.0,
                                  right: 12.0,
                                ),
                                child: Text(
                                  item.fallbackDateLabel,
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    fontWeight: FontWeight.bold,
                                    color: theme.colorScheme.onSurface,
                                  ),
                                  textAlign: TextAlign.right,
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

                              // Right Column: Snapshot Card
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.only(
                                    left: 14.0,
                                    right: 4.0,
                                    bottom: 20.0,
                                  ),
                                  child: _buildSnapshotCard(
                                    context,
                                    badgeTitle: item.badgeTitle,
                                    badgeColor: item.badgeColor,
                                    snapshot: item.snapshot,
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

  Widget _buildSnapshotCard(
    BuildContext context, {
    required String badgeTitle,
    required MaterialColor badgeColor,
    required PfSnapshot snapshot,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    final wage = snapshot.pfWageForCalculation;
    final employeeAmount =
        (wage * snapshot.employeePfPercentage / 100).roundToDouble() / 100;
    final epsAmount =
        (wage * snapshot.employerEpsPercentage / 100).roundToDouble() / 100;
    final epfAmount =
        (wage * snapshot.employerEpfPercentage / 100).roundToDouble() / 100;
    final totalDeposit =
        (employeeAmount + epsAmount + epfAmount).roundToDouble() / 100;
    final wageTypeLabel = snapshot.pfWageType == kWageTypeCustom
        ? 'Custom'
        : 'Basic Salary';

    Widget contributionRow(String label, double pct, double amount) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            Text(
              _formatPct(pct),
              style: textTheme.labelSmall?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.55),
              ),
            ),
            const SizedBox(width: 12),
            Text(
              _fmt(amount),
              style: textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
            ),
          ],
        ),
      );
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
                      wageTypeLabel,
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.65),
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
                Text(
                  _fmt(wage),
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: badgeColor.shade800,
                  ),
                ),
              ],
            ),
          ),

          // Card Content: contribution breakdown
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Monthly PF Wage: ${_fmt(wage)}',
                      style: textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onSurface.withValues(alpha: 0.7),
                      ),
                    ),
                    Text(
                      wageTypeLabel,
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
                contributionRow(
                  'Employee EPF',
                  snapshot.employeePfPercentage,
                  employeeAmount,
                ),
                contributionRow(
                  'Employer EPS (Pension)',
                  snapshot.employerEpsPercentage,
                  epsAmount,
                ),
                contributionRow(
                  'Employer EPF (Provident)',
                  snapshot.employerEpfPercentage,
                  epfAmount,
                ),
                Divider(
                  height: 14,
                  color: theme.dividerColor.withValues(alpha: 0.5),
                ),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Total Monthly EPFO Deposit',
                        style: textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: Colors.green.shade700,
                        ),
                      ),
                    ),
                    Text(
                      _fmt(totalDeposit),
                      style: textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: Colors.green.shade700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(
                      Icons.fingerprint_rounded,
                      size: 12,
                      color: colorScheme.onSurface.withValues(alpha: 0.4),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        'ID: ${snapshot.id}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelSmall?.copyWith(
                          fontSize: 10,
                          fontFamily: 'monospace',
                          color: colorScheme.onSurface.withValues(alpha: 0.45),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PfTimelineItem {
  final String badgeTitle;
  final MaterialColor badgeColor;
  final IconData icon;
  final String fallbackDateLabel;
  final PfSnapshot snapshot;

  const _PfTimelineItem({
    required this.badgeTitle,
    required this.badgeColor,
    required this.icon,
    required this.fallbackDateLabel,
    required this.snapshot,
  });
}

/// Opens the PF History panel: a full-height modal bottom sheet with
/// safe area on phone, the right-side slide-in drawer on web/desktop.
void showPfHistoryView(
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
        child: PfHistoryView(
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
    barrierLabel: 'PF History',
    barrierColor: Colors.black.withValues(alpha: 0.5),
    transitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (context, animation, secondaryAnimation) {
      return Align(
        alignment: Alignment.centerRight,
        child: Material(
          color: Colors.transparent,
          child: PfHistoryView(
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
