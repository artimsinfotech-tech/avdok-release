import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../People/Attendance/Common/attendance_calendar_card.dart'
    show kHolidayColor;

export '../../People/Attendance/Common/attendance_calendar_card.dart'
    show kHolidayColor;

/// Small purple dot + "Holiday" label shown next to the Hearing / Appointment
/// indicators in the calendar legend.
class HolidayLegendItem extends StatelessWidget {
  final double dotSize;
  const HolidayLegendItem({super.key, this.dotSize = 8});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: dotSize,
          height: dotSize,
          decoration: const BoxDecoration(
            color: kHolidayColor,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          'Holiday',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: cs.onSurface.withValues(alpha: 0.7),
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

/// Purple card naming the holiday on [date]; shown inside the calendar card
/// when a holiday date is selected.
class HolidayDetailsStrip extends StatelessWidget {
  final DateTime date;
  final String name;
  const HolidayDetailsStrip({
    super.key,
    required this.date,
    required this.name,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: kHolidayColor.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: kHolidayColor.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          const Icon(Icons.celebration_rounded, color: kHolidayColor, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Holiday · ${DateFormat('EEE, d MMM yyyy').format(date)}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: kHolidayColor,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  name,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.onSurface,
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
