import 'package:avdok/Global/layout/responsive_layout.dart';
import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import '../../../../database/database.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../services/holiday_service.dart';
import 'calendar_holiday_widgets.dart';

/// Custom time picker that shows monthly calendar view with time slots
/// Opens in drawer mode on wider windows and a bottom sheet on compact windows
class CustomTimePicker extends StatefulWidget {
  final DateTime? initialDate;
  final DateTime? initialFromTime;
  final DateTime? initialToTime;
  final ValueChanged<DateTime> onDateSelected;
  final ValueChanged<DateTime> onFromTimeSelected;
  final ValueChanged<DateTime> onToTimeSelected;
  final VoidCallback onDone;

  /// User ID to check reserved appointments for
  final String? appointmentForUserId;

  /// List of existing appointments to check against
  final List<Appointment> existingAppointments;

  const CustomTimePicker({
    super.key,
    this.initialDate,
    this.initialFromTime,
    this.initialToTime,
    required this.onDateSelected,
    required this.onFromTimeSelected,
    required this.onToTimeSelected,
    required this.onDone,
    this.appointmentForUserId,
    this.existingAppointments = const [],
  });

  @override
  State<CustomTimePicker> createState() => _CustomTimePickerState();
}

class _CustomTimePickerState extends State<CustomTimePicker> {
  late DateTime _selectedDate;
  late DateTime? _selectedFromTime;
  late DateTime? _selectedToTime;

  // Calendar state
  late DateTime _currentMonth;
  final List<String> _weekDays = [
    'Sun',
    'Mon',
    'Tue',
    'Wed',
    'Thu',
    'Fri',
    'Sat',
  ];

  // Firm holidays (dateKey -> name), shown in purple on the month grid so
  // appointments aren't booked on a holiday by accident.
  Map<String, String> _holidayNameByDate = {};
  StreamSubscription<Map<String, String>>? _holidaySub;

  String? _holidayFor(DateTime date) =>
      _holidayNameByDate[HolidayService.dateKey(date)];

  @override
  void dispose() {
    _holidaySub?.cancel();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _holidaySub = HolidayService.streamHolidayNamesByDate().listen((map) {
      if (mounted) setState(() => _holidayNameByDate = map);
    });
    final now = DateTime.now();
    // Ensure initial date is not in the past
    _selectedDate =
        widget.initialDate != null && !_isPastDate(widget.initialDate!)
        ? widget.initialDate!
        : now;
    _selectedFromTime = widget.initialFromTime;
    _selectedToTime = widget.initialToTime;
    _currentMonth = DateTime(_selectedDate.year, _selectedDate.month, 1);
  }

  /// Get all days in the current month view (including padding days)
  List<DateTime> _getDaysInMonth() {
    final firstDayOfMonth = DateTime(
      _currentMonth.year,
      _currentMonth.month,
      1,
    );
    final lastDayOfMonth = DateTime(
      _currentMonth.year,
      _currentMonth.month + 1,
      0,
    );

    final days = <DateTime>[];

    // Add padding days from previous month
    for (int i = 0; i < firstDayOfMonth.weekday; i++) {
      days.add(
        firstDayOfMonth.subtract(Duration(days: firstDayOfMonth.weekday - i)),
      );
    }

    // Add days of current month
    for (int i = 1; i <= lastDayOfMonth.day; i++) {
      days.add(DateTime(_currentMonth.year, _currentMonth.month, i));
    }

    // Add padding days from next month to complete the grid
    final remainingDays = 42 - days.length; // 6 rows * 7 days = 42
    for (int i = 1; i <= remainingDays; i++) {
      days.add(DateTime(_currentMonth.year, _currentMonth.month + 1, i));
    }

    return days;
  }

  /// Generate time slots from 10 AM to 10 PM in 30-minute intervals
  List<DateTime> _generateTimeSlots() {
    final slots = <DateTime>[];
    final today = DateTime.now();

    // Full 24 hours (hour 0 to 23)
    for (int hour = 0; hour < 24; hour++) {
      for (int minute = 0; minute < 60; minute += 30) {
        slots.add(DateTime(today.year, today.month, today.day, hour, minute));
      }
    }

    return slots;
  }

  /// Format time for display (e.g., "1:00 AM", "2:30 PM")
  String _formatTime(DateTime time) {
    final format = DateFormat('h:mm a');
    return format.format(time);
  }

  /// Check if a time is on the hour (00 minutes)
  bool _isOnHour(DateTime time) {
    return time.minute == 0;
  }

  /// Get reserved time ranges for a specific date
  /// Returns list of reserved (fromTime, toTime) pairs
  List<({DateTime from, DateTime to})> _getReservedRangesForDate(
    DateTime date,
  ) {
    if (widget.appointmentForUserId == null) return [];

    final ranges = <({DateTime from, DateTime to})>[];
    for (final appointment in widget.existingAppointments) {
      if (appointment.appointmentFor != widget.appointmentForUserId) continue;
      if (appointment.appointmentDate == null) continue;
      if (appointment.fromTime == null || appointment.toTime == null) continue;

      // Convert UTC times to local time
      final fromTimeLocal = appointment.fromTime!.toLocal();
      final toTimeLocal = appointment.toTime!.toLocal();

      final apptDate = DateTime(
        fromTimeLocal.year,
        fromTimeLocal.month,
        fromTimeLocal.day,
      );
      final checkDate = DateTime(date.year, date.month, date.day);

      if (apptDate.isAtSameMomentAs(checkDate)) {
        ranges.add((from: fromTimeLocal, to: toTimeLocal));
      }
    }
    return ranges;
  }

  /// Determine the reserved status of a time slot
  /// Returns: 'none', 'start', 'end', 'middle', 'startAndEnd'
  String _getSlotReservedStatus(
    DateTime time,
    List<({DateTime from, DateTime to})> reservedRanges,
  ) {
    bool isStart = false;
    bool isEnd = false;
    bool isMiddle = false;

    for (final range in reservedRanges) {
      final isSlotStart =
          time.hour == range.from.hour && time.minute == range.from.minute;
      final isSlotEnd =
          time.hour == range.to.hour && time.minute == range.to.minute;

      if (isSlotStart) isStart = true;
      if (isSlotEnd) isEnd = true;

      // Check if time is strictly between range.from and range.to
      // Compare hour and minute only since dates may differ
      if (!isSlotStart && !isSlotEnd) {
        final timeMinutes = time.hour * 60 + time.minute;
        final fromMinutes = range.from.hour * 60 + range.from.minute;
        final toMinutes = range.to.hour * 60 + range.to.minute;
        if (timeMinutes > fromMinutes && timeMinutes < toMinutes) {
          isMiddle = true;
        }
      }
    }

    if (isStart && isEnd) return 'startAndEnd';
    if (isMiddle) return 'middle';
    if (isStart) return 'start';
    if (isEnd) return 'end';
    return 'none';
  }

  /// Check if a time range overlaps with any reserved range
  /// Uses half-open interval logic: [fromTime, toTime) overlaps [resFrom, resTo)
  /// if fromTime < resTo && toTime > resFrom
  bool _hasOverlapWithReserved(
    DateTime fromTime,
    DateTime toTime,
    List<({DateTime from, DateTime to})> reservedRanges,
  ) {
    for (final range in reservedRanges) {
      // Compare time-of-day only (hour + minute) since dates may differ
      final fromMinutes = fromTime.hour * 60 + fromTime.minute;
      final toMinutes = toTime.hour * 60 + toTime.minute;
      final rangeFromMinutes = range.from.hour * 60 + range.from.minute;
      final rangeToMinutes = range.to.hour * 60 + range.to.minute;

      // Two ranges [a, b) and [c, d) overlap if a < d && b > c
      if (fromMinutes < rangeToMinutes && toMinutes > rangeFromMinutes) {
        return true;
      }
    }
    return false;
  }

  /// Check if a date is in the past
  bool _isPastDate(DateTime date) {
    final today = DateTime.now();
    final checkDate = DateTime(date.year, date.month, date.day);
    final todayDate = DateTime(today.year, today.month, today.day);
    return checkDate.isBefore(todayDate);
  }

  /// Check if a time is in the past for today
  bool _isPastTime(DateTime time) {
    final now = DateTime.now();
    final timeMinutes = time.hour * 60 + time.minute;
    final nowMinutes = now.hour * 60 + now.minute;

    // Only check time if the selected date is today
    if (_isSameDate(_selectedDate, now)) {
      return timeMinutes < nowMinutes;
    }
    return false;
  }

  /// Check if a date has any reserved appointments
  bool _hasReservedAppointments(DateTime date) {
    if (widget.appointmentForUserId == null) return false;

    for (final appointment in widget.existingAppointments) {
      if (appointment.appointmentFor != widget.appointmentForUserId) continue;
      if (appointment.appointmentDate == null) continue;

      final apptDate = DateTime(
        appointment.appointmentDate!.year,
        appointment.appointmentDate!.month,
        appointment.appointmentDate!.day,
      );
      final checkDate = DateTime(date.year, date.month, date.day);

      if (apptDate.isAtSameMomentAs(checkDate)) {
        return true;
      }
    }
    return false;
  }

  /// Navigate to previous month
  void _previousMonth() {
    setState(() {
      _currentMonth = DateTime(_currentMonth.year, _currentMonth.month - 1, 1);
    });
  }

  /// Navigate to next month
  void _nextMonth() {
    setState(() {
      _currentMonth = DateTime(_currentMonth.year, _currentMonth.month + 1, 1);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isCompact = AppBreakpoints.isCompact(context);

    return SafeArea(
      bottom: isCompact,
      child: Container(
        width: isCompact ? double.infinity : 500,
        constraints: BoxConstraints(
          maxWidth: isCompact ? double.infinity : 500,
        ),
        decoration: BoxDecoration(
          color: colorScheme.surface,
          borderRadius: !isCompact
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
          mainAxisSize: isCompact ? MainAxisSize.min : MainAxisSize.max,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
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
                          Icons.schedule_rounded,
                          color: colorScheme.primary,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        'Select Date & Time',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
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

            // Body
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Calendar Card
                    _buildCalendarCard(theme, colorScheme),
                    const SizedBox(height: 0),

                    // Time Selection Card
                    _buildTimeSelectionCard(theme, colorScheme),
                  ],
                ),
              ),
            ),

            // Footer
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(
                    color: colorScheme.outline.withValues(alpha: 0.6),
                  ),
                ),
              ),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed:
                      (_selectedFromTime != null && _selectedToTime != null)
                      ? _onDone
                      : null,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: colorScheme.primary,
                    foregroundColor: colorScheme.onPrimary,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    elevation: 0,
                  ),
                  child: const Text(
                    'Done',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCalendarCard(ThemeData theme, ColorScheme colorScheme) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.2)),
      ),
      child: Column(
        children: [
          // Month navigation
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                onPressed: _previousMonth,
                icon: const Icon(Icons.chevron_left),
                style: IconButton.styleFrom(
                  backgroundColor: colorScheme.primary.withValues(alpha: 0.1),
                ),
              ),
              Text(
                DateFormat('MMMM yyyy').format(_currentMonth),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              IconButton(
                onPressed: _nextMonth,
                icon: const Icon(Icons.chevron_right),
                style: IconButton.styleFrom(
                  backgroundColor: colorScheme.primary.withValues(alpha: 0.1),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Weekday headers
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: _weekDays.map((day) {
              return SizedBox(
                width: 40,
                child: Text(
                  day,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 8),

          // Calendar grid
          ..._buildCalendarWeeks(theme, colorScheme),
          const SizedBox(height: 4),
          const Align(
            alignment: Alignment.centerRight,
            child: HolidayLegendItem(dotSize: 6),
          ),
          if (_holidayFor(_selectedDate) case final holidayName?) ...[
            const SizedBox(height: 10),
            HolidayDetailsStrip(date: _selectedDate, name: holidayName),
          ],
        ],
      ),
    );
  }

  List<Widget> _buildCalendarWeeks(ThemeData theme, ColorScheme colorScheme) {
    final days = _getDaysInMonth();
    final weeks = <Widget>[];

    for (int i = 0; i < days.length; i += 7) {
      final weekDays = days.skip(i).take(7).toList();
      weeks.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: weekDays.map((day) {
              final isCurrentMonth = day.month == _currentMonth.month;
              final isSelected = _isSameDate(day, _selectedDate);
              final isToday = _isSameDate(day, DateTime.now());
              final isReserved = _hasReservedAppointments(day);
              final isPast = _isPastDate(day);
              final isHoliday = _holidayFor(day) != null;

              return SizedBox(
                width: 40,
                height: 40,
                child: Material(
                  color: isSelected
                      ? colorScheme.primary
                      : isReserved
                      ? colorScheme.tertiary.withValues(alpha: 0.2)
                      : isHoliday
                      ? kHolidayColor.withValues(alpha: 0.12)
                      : isToday
                      ? colorScheme.primary.withValues(alpha: 0.1)
                      : isPast
                      ? colorScheme.onSurface.withValues(alpha: 0.1)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                  child: InkWell(
                    onTap: (isCurrentMonth && !isPast)
                        ? () => _selectDate(day)
                        : null,
                    borderRadius: BorderRadius.circular(8),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        if (isHoliday)
                          Positioned(
                            bottom: 4,
                            child: Container(
                              width: 5,
                              height: 5,
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? const Color(0xFFC4B5FD)
                                    : kHolidayColor,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                        Text(
                          '${day.day}',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: isSelected
                                ? colorScheme.onPrimary
                                : isReserved
                                ? colorScheme.tertiary
                                : isHoliday && !isPast
                                ? kHolidayColor
                                : isPast
                                ? colorScheme.onSurface.withValues(alpha: 0.3)
                                : isCurrentMonth
                                ? colorScheme.onSurface
                                : colorScheme.onSurface.withValues(alpha: 0.3),
                            fontWeight: isToday || isSelected || isReserved
                                ? FontWeight.bold
                                : FontWeight.normal,
                            decoration: isPast
                                ? TextDecoration.lineThrough
                                : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
      );
    }

    return weeks;
  }

  Widget _buildTimeSelectionCard(ThemeData theme, ColorScheme colorScheme) {
    final timeSlots = _generateTimeSlots();
    final reservedRanges = _getReservedRangesForDate(_selectedDate);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Select Time Slot',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 16),

          // Selected time display - with date and time
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: (_selectedFromTime != null && _selectedToTime != null)
                  ? colorScheme.primaryContainer
                  : colorScheme.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: (_selectedFromTime != null && _selectedToTime != null)
                    ? Colors.transparent
                    : colorScheme.outline.withValues(alpha: 0.3),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.calendar_today_rounded,
                      color:
                          (_selectedFromTime != null && _selectedToTime != null)
                          ? colorScheme.onPrimaryContainer
                          : colorScheme.onSurface.withValues(alpha: 0.5),
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      DateFormat('EEEE, MMM d, yyyy').format(_selectedDate),
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight:
                            (_selectedFromTime != null &&
                                _selectedToTime != null)
                            ? FontWeight.w600
                            : FontWeight.normal,
                        color:
                            (_selectedFromTime != null &&
                                _selectedToTime != null)
                            ? colorScheme.onPrimaryContainer.withValues(
                                alpha: 0.8,
                              )
                            : colorScheme.onSurface.withValues(alpha: 0.5),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(
                      Icons.access_time_rounded,
                      color:
                          (_selectedFromTime != null && _selectedToTime != null)
                          ? colorScheme.onPrimaryContainer
                          : colorScheme.onSurface.withValues(alpha: 0.5),
                      size: 20,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        _selectedFromTime != null && _selectedToTime != null
                            ? 'From ${_formatTime(_selectedFromTime!)} to ${_formatTime(_selectedToTime!)}'
                            : _selectedFromTime != null
                            ? 'From ${_formatTime(_selectedFromTime!)}'
                            : _selectedToTime != null
                            ? 'To ${_formatTime(_selectedToTime!)}'
                            : 'Select time',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight:
                              (_selectedFromTime != null &&
                                  _selectedToTime != null)
                              ? FontWeight.w600
                              : FontWeight.normal,
                          color:
                              (_selectedFromTime != null &&
                                  _selectedToTime != null)
                              ? colorScheme.onPrimaryContainer
                              : colorScheme.onSurface.withValues(alpha: 0.5),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // Time slots grid - no separate scroll, part of main scroll
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 2.5,
            ),
            itemCount: timeSlots.length,
            itemBuilder: (context, index) {
              final time = timeSlots[index];
              final isOnHour = _isOnHour(time);
              final isFromTime =
                  _selectedFromTime != null &&
                  _selectedFromTime!.hour == time.hour &&
                  _selectedFromTime!.minute == time.minute;
              final isToTime =
                  _selectedToTime != null &&
                  _selectedToTime!.hour == time.hour &&
                  _selectedToTime!.minute == time.minute;
              final isSelected = isFromTime || isToTime;

              // Get reserved status for this slot
              final slotStatus = _getSlotReservedStatus(time, reservedRanges);
              final isReservedSlot = slotStatus != 'none';

              // Check if time is in the past
              final isPastTime = _isPastTime(time);

              // Check if this time is in the selected range (bridge effect)
              final isInRange =
                  _selectedFromTime != null &&
                  _selectedToTime != null &&
                  (time.isAfter(_selectedFromTime!) ||
                      (time.hour == _selectedFromTime!.hour &&
                          time.minute == _selectedFromTime!.minute)) &&
                  (time.isBefore(_selectedToTime!) ||
                      (time.hour == _selectedToTime!.hour &&
                          time.minute == _selectedToTime!.minute));

              // Determine if this is first or last selected time
              final isOnlyFromSelected = isFromTime && _selectedToTime == null;
              final isFirstSelected = isFromTime;
              final isLastSelected = isToTime;

              return Material(
                color: Colors.transparent,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final halfWidth = constraints.maxWidth / 2;

                    // Build time card with ClipRRect and Stack for half-color effect
                    // Reserved and selected indicators are composable:
                    // each half is determined independently, with selected taking priority
                    Widget buildTimeCard() {
                      // Start with default colors
                      Color leftColor = colorScheme.outline.withValues(
                        alpha: 0.5,
                      );
                      Color rightColor = colorScheme.outline.withValues(
                        alpha: 0.5,
                      );

                      // Apply reserved indicators
                      if (slotStatus == 'startAndEnd' ||
                          slotStatus == 'middle') {
                        leftColor = colorScheme.tertiary.withValues(alpha: 0.3);
                        rightColor = colorScheme.tertiary.withValues(
                          alpha: 0.3,
                        );
                      } else if (slotStatus == 'start') {
                        // Reservation starts here → right half tertiary
                        rightColor = colorScheme.tertiary.withValues(
                          alpha: 0.3,
                        );
                      } else if (slotStatus == 'end') {
                        // Reservation ends here → left half tertiary
                        leftColor = colorScheme.tertiary.withValues(alpha: 0.3);
                      }

                      // Apply selected indicators (override reserved for relevant halves)
                      if (isOnlyFromSelected) {
                        // Only start time selected - show full primary
                        leftColor = colorScheme.primary;
                        rightColor = colorScheme.primary;
                      } else if (isFirstSelected && isLastSelected) {
                        leftColor = colorScheme.primary;
                        rightColor = colorScheme.primary;
                      } else if (isFirstSelected) {
                        // Selection starts here → right half primary
                        rightColor = colorScheme.primary;
                      } else if (isLastSelected) {
                        // Selection ends here → left half primary
                        leftColor = colorScheme.primary;
                      } else if (isInRange) {
                        leftColor = colorScheme.primary.withValues(alpha: 0.3);
                        rightColor = colorScheme.primary.withValues(alpha: 0.3);
                      }

                      return ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Stack(
                          children: [
                            Positioned(
                              left: 0,
                              top: 0,
                              bottom: 0,
                              width: halfWidth,
                              child: Container(color: leftColor),
                            ),
                            Positioned(
                              right: 0,
                              top: 0,
                              bottom: 0,
                              width: halfWidth,
                              child: Container(color: rightColor),
                            ),
                          ],
                        ),
                      );
                    }

                    // Only middle and startAndEnd slots are not clickable;
                    // boundary slots (start/end) are clickable so users can
                    // select ranges that end at a reservation start or begin
                    // at a reservation end without overlapping
                    // Also disable past times
                    final isClickable =
                        (slotStatus == 'none' ||
                            slotStatus == 'start' ||
                            slotStatus == 'end') &&
                        !isPastTime;

                    return Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: InkWell(
                        onTap: isClickable
                            ? () => _selectTime(time)
                            : isPastTime
                            ? () {
                                ToastService.show(
                                  'Cannot select past date/time',
                                  type: ToastType.error,
                                );
                              }
                            : () {
                                ToastService.show(
                                  'This time is already reserved',
                                  type: ToastType.error,
                                );
                              },
                        borderRadius: BorderRadius.circular(8),
                        child: Stack(
                          children: [
                            buildTimeCard(),
                            Center(
                              child: Text(
                                _formatTime(time),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: isSelected
                                      ? colorScheme.onPrimary
                                      : isInRange
                                      ? colorScheme.primary.withValues(
                                          alpha: 0.8,
                                        )
                                      : isPastTime
                                      ? colorScheme.onSurface.withValues(
                                          alpha: 0.3,
                                        )
                                      : isReservedSlot
                                      ? colorScheme.tertiary
                                      : isOnHour
                                      ? colorScheme.onSurface
                                      : colorScheme.onSurface.withValues(
                                          alpha: 0.5,
                                        ),
                                  fontWeight: isSelected || isReservedSlot
                                      ? FontWeight.bold
                                      : isInRange
                                      ? FontWeight.w600
                                      : isOnHour
                                      ? FontWeight.w600
                                      : FontWeight.normal,
                                  shadows: isSelected
                                      ? [
                                          Shadow(
                                            offset: const Offset(0, 1),
                                            blurRadius: 2,
                                            color: Colors.black.withValues(
                                              alpha: 0.5,
                                            ),
                                          ),
                                        ]
                                      : null,
                                  decoration: isPastTime
                                      ? TextDecoration.lineThrough
                                      : null,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  bool _isSameDate(DateTime date1, DateTime date2) {
    return date1.year == date2.year &&
        date1.month == date2.month &&
        date1.day == date2.day;
  }

  void _selectDate(DateTime date) {
    if (_isPastDate(date)) return; // Prevent selecting past dates

    setState(() {
      _selectedDate = date;
      // Reset time selection when date changes
      _selectedFromTime = null;
      _selectedToTime = null;
    });
    // Don't call widget.onDateSelected here - only pass data when Done is tapped
  }

  void _selectTime(DateTime time) {
    if (_isPastTime(time)) return; // Prevent selecting past times

    final reservedRanges = _getReservedRangesForDate(_selectedDate);

    setState(() {
      if (_selectedFromTime == null ||
          (_selectedFromTime != null && _selectedToTime != null)) {
        // Start new selection
        _selectedFromTime = time;
        _selectedToTime = null;
      } else if (time.isAfter(_selectedFromTime!)) {
        final toMinutes = time.hour * 60 + time.minute;

        // Step 1: Check if end time falls strictly inside any reserved range
        // (true overlap that cannot be auto-resolved — block and show toast)
        for (final range in reservedRanges) {
          final resFromMinutes = range.from.hour * 60 + range.from.minute;
          final resToMinutes = range.to.hour * 60 + range.to.minute;

          if (toMinutes > resFromMinutes && toMinutes < resToMinutes) {
            ToastService.show(
              'Time range overlaps with reserved time',
              type: ToastType.error,
            );
            return;
          }
        }

        // Step 2: Auto-snap start time past any straddled reserved ranges
        // A straddle occurs when: fromTime < resTo AND toTime >= resTo
        // (the selection starts before a reserved range ends and extends
        // to or past it — auto-snap start to the reserved end, no toast)
        var fromTime = _selectedFromTime!;
        bool didSnap;
        do {
          didSnap = false;
          final fromMinutes = fromTime.hour * 60 + fromTime.minute;

          for (final range in reservedRanges) {
            final resToMinutes = range.to.hour * 60 + range.to.minute;

            if (fromMinutes < resToMinutes && toMinutes >= resToMinutes) {
              // Snap start to the end of this reserved range
              fromTime = DateTime(
                fromTime.year,
                fromTime.month,
                fromTime.day,
                range.to.hour,
                range.to.minute,
              );
              didSnap = true;
              break; // Re-check with new fromTime
            }
          }
        } while (didSnap);

        // Step 3: Final overlap check after all snapping
        if (_hasOverlapWithReserved(fromTime, time, reservedRanges)) {
          ToastService.show(
            'Time range overlaps with reserved time',
            type: ToastType.error,
          );
          return;
        }

        _selectedFromTime = fromTime;
        // If snapped from >= to, clear end time for re-selection
        if (!fromTime.isBefore(time)) {
          _selectedToTime = null;
        } else {
          _selectedToTime = time;
        }
      } else {
        // If selecting before from time, reset
        _selectedFromTime = time;
        _selectedToTime = null;
      }
    });
    // Don't call widget callbacks here - only pass data when Done is tapped
  }

  void _onDone() {
    // Pass all selected data only when Done is tapped
    widget.onDateSelected(_selectedDate);
    if (_selectedFromTime != null) {
      widget.onFromTimeSelected(_selectedFromTime!);
    }
    if (_selectedToTime != null) {
      widget.onToTimeSelected(_selectedToTime!);
    }
    widget.onDone();
    Navigator.pop(context);
  }
}

/// Helper function to show the custom time picker
/// Opens in drawer mode on wider windows and a bottom sheet on compact windows
Future<void> showCustomTimePicker({
  required BuildContext context,
  DateTime? initialDate,
  DateTime? initialFromTime,
  DateTime? initialToTime,
  required ValueChanged<DateTime> onDateSelected,
  required ValueChanged<DateTime> onFromTimeSelected,
  required ValueChanged<DateTime> onToTimeSelected,
  VoidCallback? onDone,
  String? appointmentForUserId,
  List<Appointment> existingAppointments = const [],
}) async {
  if (AppBreakpoints.isCompact(context)) {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      enableDrag: false,
      builder: (ctx) => SizedBox(
        height: MediaQuery.of(ctx).size.height * 0.9,
        child: CustomTimePicker(
          initialDate: initialDate,
          initialFromTime: initialFromTime,
          initialToTime: initialToTime,
          onDateSelected: onDateSelected,
          onFromTimeSelected: onFromTimeSelected,
          onToTimeSelected: onToTimeSelected,
          onDone: onDone ?? () {},
          appointmentForUserId: appointmentForUserId,
          existingAppointments: existingAppointments,
        ),
      ),
    );
  } else {
    await showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: 0.5),
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (ctx, animation, secondaryAnimation) => Align(
        alignment: Alignment.centerRight,
        child: Material(
          color: Colors.transparent,
          child: SizedBox(
            width: 500,
            height: double.infinity,
            child: CustomTimePicker(
              initialDate: initialDate,
              initialFromTime: initialFromTime,
              initialToTime: initialToTime,
              onDateSelected: onDateSelected,
              onFromTimeSelected: onFromTimeSelected,
              onToTimeSelected: onToTimeSelected,
              onDone: onDone ?? () {},
              appointmentForUserId: appointmentForUserId,
              existingAppointments: existingAppointments,
            ),
          ),
        ),
      ),
      transitionBuilder: (ctx, animation, secondaryAnimation, child) =>
          SlideTransition(
            position: Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero)
                .animate(
                  CurvedAnimation(
                    parent: animation,
                    curve: Curves.easeInOutCubic,
                  ),
                ),
            child: child,
          ),
    );
  }
}
