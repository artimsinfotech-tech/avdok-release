import 'package:material_ui/material_ui.dart';

/// Purple used for holidays, matching the Holiday stat card.
const Color kHolidayColor = Color(0xFF8B5CF6);

class AttendanceCalendarCard extends StatelessWidget {
  final DateTime date;
  final bool isSelected;
  final bool isToday;
  final bool isWorkingDay;
  final int presentCount;
  final int absentCount;
  final int notSubmittedCount;
  final bool isHoliday;
  final bool isLeave;
  final VoidCallback? onTap;

  const AttendanceCalendarCard({
    super.key,
    required this.date,
    this.isSelected = false,
    this.isToday = false,
    this.isWorkingDay = true,
    this.presentCount = 0,
    this.absentCount = 0,
    this.notSubmittedCount = 0,
    this.isHoliday = false,
    this.isLeave = false,
    this.onTap,
  });

  String get _dayName {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return days[date.weekday - 1];
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isPast = date.isBefore(DateUtils.dateOnly(DateTime.now()));

    return Opacity(
      opacity: isWorkingDay ? 1.0 : 0.45,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onTap,
            child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: 64,
            decoration: BoxDecoration(
              color: isSelected
                  ? colorScheme.primary
                  : isHoliday
                      ? kHolidayColor.withValues(alpha: 0.1)
                      : isToday
                          ? colorScheme.tertiary.withValues(alpha: 0.1)
                          : colorScheme.outline.withValues(alpha: 0.3),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isSelected
                    ? colorScheme.primary
                    : isHoliday
                        ? kHolidayColor
                        : isToday
                            ? colorScheme.tertiary
                            : colorScheme.outline,
                width: isSelected || isToday || isHoliday ? 1.5 : 1,
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  _dayName,
                  style: textTheme.labelSmall?.copyWith(
                    color: isSelected
                        ? colorScheme.onPrimary
                        : isHoliday
                            ? kHolidayColor
                            : isToday
                                ? colorScheme.tertiary
                                : isPast
                                    ? colorScheme.onSurface.withValues(alpha: 0.5)
                                    : colorScheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${date.day}'.padLeft(2, '0'),
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: isSelected
                        ? colorScheme.onPrimary
                        : isHoliday
                            ? kHolidayColor
                            : isToday
                                ? colorScheme.tertiary
                                : isPast
                                    ? colorScheme.onSurface.withValues(alpha: 0.5)
                                    : colorScheme.onSurface,
                  ),
                ),
                if (notSubmittedCount > 0 || presentCount > 0 || absentCount > 0 || isHoliday || isLeave) ...[
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    spacing: 3,
                    children: [
                      if (notSubmittedCount > 0) _Dot(color: isSelected ? Colors.orange.shade200 : Colors.orange),
                      if (presentCount > 0) _Dot(color: isSelected ? Colors.green.shade200 : Colors.green),
                      if (absentCount > 0) _Dot(color: isSelected ? Colors.red.shade200 : Colors.red),
                      if (isHoliday) _Dot(color: isSelected ? const Color(0xFFC4B5FD) : kHolidayColor),
                      if (isLeave) _Dot(color: isSelected ? const Color(0xFF93C5FD) : const Color(0xFF3B82F6)),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  final Color color;
  const _Dot({required this.color});

  @override
  Widget build(BuildContext context) => Container(
    width: 5,
    height: 5,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}
