import 'package:avdok/Global/functions/financial_year.dart';
import 'package:material_ui/material_ui.dart';

/// Shared model, layout and financial-year helpers for the Holiday List
/// screens. The web and phone pages keep their own data/permission logic but
/// render through the widgets in this file so both stay visually identical.

/// A single holiday, mapped from a `holiday_list` row.
@immutable
class HolidayEntry {
  final String id;
  final String name;
  final DateTime date;
  final String? type;

  const HolidayEntry({
    required this.id,
    required this.name,
    required this.date,
    this.type,
  });
}

const List<String> holidayMonthNames = [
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

const List<String> holidayWeekdayNames = [
  'Mon',
  'Tue',
  'Wed',
  'Thu',
  'Fri',
  'Sat',
  'Sun',
];

// ── Financial year helpers (organization FY) ──────────────────────────────────────

/// Strips the time component so two dates can be compared by calendar day.
/// Stored holiday timestamps are not guaranteed to sit exactly at midnight, so
/// `==` on the raw `DateTime` would never match "today".
DateTime holidayDayOf(DateTime date) =>
    DateTime(date.year, date.month, date.day);

/// The financial year containing today, e.g. `2025-26`.
String currentFinancialYear() {
  final now = DateTime.now();
  final startYear = FinancialYear.current.startYearOf(now);
  return FinancialYear.current.label(startYear);
}

/// Every financial year from the firm's creation up to the current one.
List<String> buildFinancialYears(DateTime? firmCreatedAt) {
  final now = DateTime.now();
  final int firstYear;
  if (firmCreatedAt != null) {
    firstYear = FinancialYear.current.startYearOf(firmCreatedAt);
  } else {
    firstYear = FinancialYear.current.startYearOf(now);
  }
  final currentYear = FinancialYear.current.startYearOf(now);
  return [
    for (var y = firstYear; y <= currentYear; y++)
      FinancialYear.current.label(y),
  ];
}

int financialYearStart(String fy) => int.parse(fy.split('-').first);

/// The 12 months of [fyStartYear]'s financial year, in order.
List<DateTime> financialYearMonths(int fyStartYear) =>
    List.generate(12, (i) => FinancialYear.current.monthStart(fyStartYear, i));

// ── Seasons ────────────────────────────────────────────────────────────────

/// The season a month falls in, used for the icon on each month card.
enum HolidaySeason {
  summer(Icons.wb_sunny_rounded, 'Summer'),
  monsoon(Icons.umbrella_rounded, 'Monsoon'),
  autumn(Icons.filter_vintage_rounded, 'Autumn'),
  winter(Icons.ac_unit_rounded, 'Winter');

  const HolidaySeason(this.icon, this.label);

  final IconData icon;
  final String label;

  /// Indian seasonal calendar: Mar–May summer, Jun–Sep monsoon,
  /// Oct–Nov autumn, Dec–Feb winter.
  static HolidaySeason of(int month) {
    if (month >= 3 && month <= 5) return HolidaySeason.summer;
    if (month >= 6 && month <= 9) return HolidaySeason.monsoon;
    if (month >= 10 && month <= 11) return HolidaySeason.autumn;
    return HolidaySeason.winter;
  }

  Color get color => switch (this) {
    HolidaySeason.summer => const Color(0xFFE8A33D),
    HolidaySeason.monsoon => const Color(0xFF4A90D9),
    HolidaySeason.autumn => const Color(0xFFC96A3B),
    HolidaySeason.winter => const Color(0xFF6C8EBF),
  };
}

/// The app's standard card surface: a divider-tinted fill with a solid outline,
/// matching the grouped containers used across the phone and web pages.
BoxDecoration holidayCardDecoration(
  ColorScheme cs, {
  bool highlighted = false,
  double radius = 16,
}) {
  return BoxDecoration(
    color: cs.outline.withValues(alpha: 0.4),
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(
      color: highlighted
          ? cs.tertiary.withValues(alpha: 0.6)
          : cs.outline.withValues(alpha: 1),
      width: highlighted ? 1.5 : 1,
    ),
  );
}

// ── Stat card ──────────────────────────────────────────────────────────────

/// One standalone summary tile. Three of these sit side by side above the
/// month list instead of being grouped inside a single strip.
class HolidayStatCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Color color;

  /// Stacks the icon above the value so three cards fit across a phone.
  final bool compact;

  const HolidayStatCard({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    required this.color,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final textTheme = theme.textTheme;

    final valueText = Text(
      value,
      style: (compact ? textTheme.titleLarge : textTheme.headlineSmall)
          ?.copyWith(
            fontWeight: FontWeight.bold,
            color: cs.onSurface,
            height: 1.1,
          ),
    );

    final labelText = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: compact ? TextAlign.center : TextAlign.start,
      style: textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
    );

    final iconBox = Container(
      padding: EdgeInsets.all(compact ? 8 : 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(icon, size: compact ? 18 : 20, color: color),
    );

    return Container(
      padding: EdgeInsets.all(compact ? 12 : 16),
      decoration: holidayCardDecoration(cs),
      child: compact
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                iconBox,
                const SizedBox(height: 8),
                valueText,
                const SizedBox(height: 2),
                labelText,
              ],
            )
          : Row(
              children: [
                iconBox,
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [valueText, const SizedBox(height: 2), labelText],
                  ),
                ),
              ],
            ),
    );
  }
}

// ── Month card ─────────────────────────────────────────────────────────────

/// One month of the financial year, rendered full width as a list section with
/// its holidays inside. Months with no holidays still appear, showing an empty
/// hint, so the whole year reads as a single continuous list.
class HolidayMonthCard extends StatelessWidget {
  final DateTime month;
  final List<HolidayEntry> holidays;

  /// Today, normalised to midnight — used for the "Current"/"Today" markers
  /// and for dimming holidays that have already passed.
  final DateTime today;

  final bool showEdit;
  final bool showDelete;
  final Set<String> pendingApprovalIds;
  final ValueChanged<HolidayEntry> onEdit;
  final ValueChanged<HolidayEntry> onDelete;

  const HolidayMonthCard({
    super.key,
    required this.month,
    required this.holidays,
    required this.today,
    required this.showEdit,
    required this.showDelete,
    required this.pendingApprovalIds,
    required this.onEdit,
    required this.onDelete,
  });

  bool get _isCurrentMonth =>
      month.year == today.year && month.month == today.month;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final textTheme = theme.textTheme;

    final season = HolidaySeason.of(month.month);

    return Container(
      decoration: holidayCardDecoration(cs, highlighted: _isCurrentMonth),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Row(
              children: [
                Tooltip(
                  message: '${season.label} season',
                  child: Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: season.color.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(season.icon, size: 15, color: season.color),
                  ),
                ),
                const SizedBox(width: 10),
                // Month, year and the "Current" marker share the free space so
                // the count below stays pinned to the right edge of the card.
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          holidayMonthNames[month.month - 1],
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: cs.onSurface,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${month.year}',
                        style: textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      if (_isCurrentMonth) ...[
                        const SizedBox(width: 8),
                        _Badge(label: 'Current', color: cs.tertiary),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: holidays.isEmpty
                        ? cs.onSurfaceVariant.withValues(alpha: 0.1)
                        : cs.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '${holidays.length}',
                    style: textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: holidays.isEmpty
                          ? cs.onSurfaceVariant
                          : cs.primary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, thickness: 1, color: cs.outline),
          if (holidays.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.event_busy_rounded,
                    size: 16,
                    color: cs.onSurfaceVariant.withValues(alpha: 0.5),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'No holidays',
                    style: textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                    ),
                  ),
                ],
              ),
            )
          else
            for (int i = 0; i < holidays.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 1,
                  thickness: 1,
                  indent: 68,
                  color: cs.outline.withValues(alpha: 0.7),
                ),
              _HolidayRow(
                holiday: holidays[i],
                today: today,
                isPendingApproval: pendingApprovalIds.contains(holidays[i].id),
                showEdit: showEdit,
                showDelete: showDelete,
                onEdit: () => onEdit(holidays[i]),
                onDelete: () => onDelete(holidays[i]),
              ),
            ],
        ],
      ),
    );
  }
}

class _HolidayRow extends StatelessWidget {
  final HolidayEntry holiday;
  final DateTime today;
  final bool isPendingApproval;
  final bool showEdit;
  final bool showDelete;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _HolidayRow({
    required this.holiday,
    required this.today,
    required this.isPendingApproval,
    required this.showEdit,
    required this.showDelete,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final textTheme = theme.textTheme;

    final day = holidayDayOf(holiday.date);
    final isPast = day.isBefore(today);
    final isToday = day == today;

    final accent = isPast ? cs.onSurfaceVariant : cs.primary;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        // Kept tappable while pending so the handler can explain why nothing
        // happened via a toast, rather than the row silently doing nothing.
        onTap: showEdit ? onEdit : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              Container(
                width: 44,
                padding: const EdgeInsets.symmetric(vertical: 6),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      holiday.date.day.toString().padLeft(2, '0'),
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: accent,
                        height: 1.1,
                      ),
                    ),
                    Text(
                      holidayWeekdayNames[holiday.date.weekday - 1],
                      style: textTheme.labelSmall?.copyWith(
                        color: accent.withValues(alpha: 0.8),
                        height: 1.2,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      holiday.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: isPast ? cs.onSurfaceVariant : cs.onSurface,
                      ),
                    ),
                    if (holiday.type != null && holiday.type!.isNotEmpty)
                      Text(
                        holiday.type!,
                        style: textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    if (isToday) ...[
                      const SizedBox(height: 4),
                      _Badge(label: 'Today', color: cs.primary),
                    ],
                  ],
                ),
              ),
              // Edit/delete sit directly on the row. While an approval is
              // pending they read as disabled but stay pressable, so the
              // page's handler can surface the "pending approval" toast.
              if (showEdit || showDelete) ...[
                const SizedBox(width: 8),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (showEdit)
                      _RowIconButton(
                        icon: Icons.edit_outlined,
                        tooltip: isPendingApproval
                            ? 'Pending Approval'
                            : 'Edit holiday',
                        color: isPendingApproval ? cs.outline : cs.primary,
                        onPressed: onEdit,
                      ),
                    if (showDelete) ...[
                      const SizedBox(width: 2),
                      _RowIconButton(
                        icon: Icons.delete_outline_rounded,
                        tooltip: isPendingApproval
                            ? 'Pending Approval'
                            : 'Delete holiday',
                        color: isPendingApproval ? cs.outline : cs.error,
                        onPressed: onDelete,
                      ),
                    ],
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Compact icon button sized to sit inside a holiday row without stretching
/// the row height.
class _RowIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final Color color;
  final VoidCallback? onPressed;

  const _RowIconButton({
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onPressed,
      icon: Icon(icon, size: 18),
      color: color,
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
    );
  }
}

class _Badge extends StatelessWidget {
  final String label;
  final Color color;

  const _Badge({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Shown when the selected financial year has no holidays at all.
class HolidayEmptyNotice extends StatelessWidget {
  final bool canCreate;
  final String financialYear;

  /// Phone shows "Tap", web shows "Use" for the create action.
  final String actionVerb;

  const HolidayEmptyNotice({
    super.key,
    required this.canCreate,
    required this.financialYear,
    this.actionVerb = 'Use',
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: cs.tertiary.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.tertiary.withValues(alpha: 0.2)),
      ),
      child: Row(
        children: [
          Icon(
            Icons.info_outline_rounded,
            size: 20,
            color: cs.tertiary.withValues(alpha: 0.8),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              canCreate
                  ? 'No holidays added for FY $financialYear yet. '
                        '$actionVerb “New Holiday” to add the first one.'
                  : 'No holidays have been added for FY $financialYear yet.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
