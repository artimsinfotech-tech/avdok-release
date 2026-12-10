import 'package:material_ui/material_ui.dart';

/// Shows a month-and-year picker dialog.
///
/// Returns the first day of the picked month (day is always 1), or null when
/// the dialog is dismissed. Months before [firstSelectableMonth] (month
/// granularity) are rendered disabled — used by end-month fields so the end
/// month cannot precede the start month.
Future<DateTime?> showMonthYearPicker(
  BuildContext context, {
  required DateTime initialMonth,
  DateTime? firstSelectableMonth,
}) {
  return showDialog<DateTime>(
    context: context,
    builder: (dialogCtx) {
      return _MonthYearPickerDialog(
        initialMonth: DateTime(initialMonth.year, initialMonth.month),
        firstSelectableMonth: firstSelectableMonth == null
            ? null
            : DateTime(firstSelectableMonth.year, firstSelectableMonth.month),
      );
    },
  );
}

class _MonthYearPickerDialog extends StatefulWidget {
  final DateTime initialMonth;
  final DateTime? firstSelectableMonth;

  const _MonthYearPickerDialog({
    required this.initialMonth,
    this.firstSelectableMonth,
  });

  @override
  State<_MonthYearPickerDialog> createState() => _MonthYearPickerDialogState();
}

class _MonthYearPickerDialogState extends State<_MonthYearPickerDialog> {
  static const int _minYear = 2000;
  static const int _maxYear = 2100;
  static const List<String> _monthLabels = [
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

  /// Year currently being browsed in the grid.
  late int _year = () {
    final firstYear = widget.firstSelectableMonth?.year ?? _minYear;
    return widget.initialMonth.year < firstYear
        ? firstYear
        : widget.initialMonth.year;
  }();

  /// The month the dialog was opened with — highlighted while its year is
  /// being browsed.
  late final DateTime _selected = widget.initialMonth;

  int _monthIndex(DateTime m) => m.year * 12 + m.month;

  bool _isMonthDisabled(int month) {
    final first = widget.firstSelectableMonth;
    if (first == null) return false;
    return _monthIndex(DateTime(_year, month)) < _monthIndex(first);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    final firstYear = widget.firstSelectableMonth?.year ?? _minYear;
    final minYear = firstYear > _minYear ? firstYear : _minYear;

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      contentPadding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // ── Year navigation row ──
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  onPressed: _year > minYear
                      ? () => setState(() => _year--)
                      : null,
                  icon: const Icon(Icons.chevron_left_rounded),
                  tooltip: 'Previous year',
                ),
                Text(
                  '$_year',
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onSurface,
                  ),
                ),
                IconButton(
                  onPressed: _year < _maxYear
                      ? () => setState(() => _year++)
                      : null,
                  icon: const Icon(Icons.chevron_right_rounded),
                  tooltip: 'Next year',
                ),
              ],
            ),
            const SizedBox(height: 4),

            // ── Month grid ──
            GridView.count(
              crossAxisCount: 3,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              padding: EdgeInsets.zero,
              childAspectRatio: 1.9,
              children: [
                for (var month = 1; month <= 12; month++)
                  _monthTile(month, colorScheme, textTheme),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }

  Widget _monthTile(int month, ColorScheme colorScheme, TextTheme textTheme) {
    final disabled = _isMonthDisabled(month);
    final selected = _selected.year == _year && _selected.month == month;

    return Padding(
      padding: const EdgeInsets.all(3),
      child: InkWell(
        onTap: disabled
            ? null
            : () => Navigator.of(context).pop(DateTime(_year, month)),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected
                ? colorScheme.primary
                : disabled
                ? Colors.transparent
                : colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: selected
                  ? colorScheme.primary
                  : colorScheme.outline.withValues(alpha: 0.25),
            ),
          ),
          child: Text(
            _monthLabels[month - 1],
            style: textTheme.bodyMedium?.copyWith(
              fontWeight: selected ? FontWeight.bold : FontWeight.w500,
              color: selected
                  ? colorScheme.onPrimary
                  : disabled
                  ? colorScheme.onSurface.withValues(alpha: 0.3)
                  : colorScheme.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}
