import '../../../../Global/functions/ist_time.dart';
import 'dart:async';
import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:rxdart/rxdart.dart';
import '../../../../services/globals.dart';
import '../../../../services/attendance_service.dart';
import '../../../../services/user_service.dart';
import '../../../../services/designation_service.dart';
import '../../../../services/holiday_service.dart';
import '../../../../database/database.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../People/Attendance/Common/attendance_calendar_card.dart';

class MyHrAttendanceWeb extends StatefulWidget {
  const MyHrAttendanceWeb({super.key});

  @override
  State<MyHrAttendanceWeb> createState() => _MyHrAttendanceWebState();
}

class _MyHrAttendanceWebState extends State<MyHrAttendanceWeb> {
  late int _selectedYear;
  late int _selectedMonth;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _selectedYear = now.year;
    _selectedMonth = now.month;
  }

  void _onYearMonthChanged(int? year, int? month) {
    if (year == null && month == null) return;
    setState(() {
      if (year != null) _selectedYear = year;
      if (month != null) _selectedMonth = month;
    });
  }

  String _monthName(int month) {
    const months = [
      'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December',
    ];
    return months[month - 1];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final now = DateTime.now();
    final userDetails = Globals.userDetails;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.calendar_month_rounded,
                size: 28,
                color: colorScheme.primary,
              ),
              const SizedBox(width: 12),
              Text(
                'Attendance',
                style: textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  letterSpacing: -0.5,
                ),
              ),
              const Spacer(),
              if (userDetails != null) ...[
                SizedBox(
                  width: 110,
                  child: CustomDropdown<int>(
                    value: _selectedYear,
                    hintText: 'Year',
                    items: () {
                      final joinYear = userDetails.joiningDate?.year.toInt() ?? now.year;
                      return List<DropdownMenuItem<int>>.generate(
                        now.year - joinYear + 1,
                        (i) => DropdownMenuItem<int>(
                          value: joinYear + i,
                          child: Text('${joinYear + i}'),
                        ),
                      );
                    }(),
                    onChanged: (v) => _onYearMonthChanged(v, null),
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 130,
                  child: CustomDropdown<int>(
                    value: _selectedMonth,
                    hintText: 'Month',
                    items: () {
                      final joinMonth = userDetails.joiningDate?.month.toInt() ?? 1;
                      final isJoinYear = _selectedYear == userDetails.joiningDate?.year.toInt();
                      final startMonth = isJoinYear ? joinMonth : 1;
                      final endMonth = _selectedYear == now.year ? now.month : 12;
                      return List<DropdownMenuItem<int>>.generate(
                        endMonth - startMonth + 1,
                        (i) => DropdownMenuItem<int>(
                          value: startMonth + i,
                          child: Text(_monthName(startMonth + i)),
                        ),
                      );
                    }(),
                    onChanged: (v) => _onYearMonthChanged(null, v),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 22),
          Expanded(
            child: _MyAttendanceBody(
              selectedYear: _selectedYear,
              selectedMonth: _selectedMonth,
            ),
          ),
        ],
      ),
    );
  }
}


class _MyAttendanceBody extends StatefulWidget {
  final int selectedYear;
  final int selectedMonth;

  const _MyAttendanceBody({
    required this.selectedYear,
    required this.selectedMonth,
  });

  @override
  State<_MyAttendanceBody> createState() => _MyAttendanceBodyState();
}

class _MyAttendanceBodyState extends State<_MyAttendanceBody> {
  late int _selectedYear;
  late int _selectedMonth;
  late DateTime _selectedDate;
  late Stream<_MyAttendanceData> _attendanceStream;
  List<AppUser> _allUsers = [];
  List<DesignationData> _designations = [];
  List<Leave> _myLeaves = [];
  StreamSubscription? _leavesSub;
  Map<String, String> _leaveNameById = {};
  StreamSubscription? _leaveTypeSub;
  Map<String, String> _holidayNameByDate = {};
  StreamSubscription? _holidaySub;
  final ScrollController _dateStripController = ScrollController();

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _selectedYear = widget.selectedYear;
    _selectedMonth = widget.selectedMonth;
    final isCurrentMonth = widget.selectedYear == now.year && widget.selectedMonth == now.month;
    _selectedDate = isCurrentMonth
        ? DateTime(now.year, now.month, now.day)
        : DateTime(widget.selectedYear, widget.selectedMonth, 1);
    _rebuildStream();
    _initLeavesStream();
    _initLeaveConfigStream();
    _initHolidayStream();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _scrollToSelectedDate(animate: false),
    );
  }

  void _initLeavesStream() {
    final userId = Globals.userDetails?.id;
    if (userId == null) return;
    final db = AppDatabase.instance;
    _leavesSub = (db.select(db.leaves)
          ..where((t) => t.appliedById.equals(userId))
          ..where((t) => t.rowDeleted.equals(false)))
        .watch()
        .listen((leaves) {
      if (mounted) setState(() => _myLeaves = leaves);
    });
  }

  void _initLeaveConfigStream() {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;
    final db = AppDatabase.instance;
    _leaveTypeSub = (db.select(db.leaveTypes)
          ..where((t) => t.firmId.equals(firmId))
          ..where((t) => t.rowDeleted.equals(false)))
        .watch()
        .listen((rows) {
      if (!mounted) return;
      final map = <String, String>{};
      for (final lt in rows) {
        if (lt.leaveName != null) map[lt.id] = lt.leaveName!;
      }
      setState(() => _leaveNameById = map);
    });
  }

  void _initHolidayStream() {
    _holidaySub?.cancel();
    _holidaySub = HolidayService.streamHolidayNamesByDate().listen((map) {
      if (mounted) setState(() => _holidayNameByDate = map);
    });
  }

  /// Holiday name for [date], or null when it is an ordinary day.
  String? _holidayFor(DateTime date) =>
      _holidayNameByDate[HolidayService.dateKey(date)];

  /// Returns approved leaves that overlap [date].
  Leave? _leaveForDate(DateTime date) {
    final d = DateTime(date.year, date.month, date.day);
    for (final l in _myLeaves) {
      if (l.status != 'Approved') continue;
      if (l.fromDate == null || l.uptoDate == null) continue;
      final from = DateTime(l.fromDate!.year, l.fromDate!.month, l.fromDate!.day);
      final upto = DateTime(l.uptoDate!.year, l.uptoDate!.month, l.uptoDate!.day);
      if (!d.isBefore(from) && !d.isAfter(upto)) return l;
    }
    return null;
  }

  void _rebuildStream() {
    final userId = Globals.userDetails?.id;
    if (userId != null && userId.isNotEmpty) {
      _attendanceStream = CombineLatestStream.combine3(
        AttendanceService.streamEmployeeAttendance(userId),
        UserService.streamAllUsers(),
        DesignationService.streamDesignations(),
        (records, users, designations) => _MyAttendanceData(
          records: records,
          allUsers: users,
          designations: designations,
        ),
      );
    } else {
      _attendanceStream = const Stream.empty();
    }
  }

  @override
  void didUpdateWidget(covariant _MyAttendanceBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedYear != widget.selectedYear ||
        oldWidget.selectedMonth != widget.selectedMonth) {
      final now = DateTime.now();
      _selectedYear = widget.selectedYear;
      _selectedMonth = widget.selectedMonth;
      if (_selectedYear == now.year && _selectedMonth == now.month) {
        _selectedDate = DateTime(now.year, now.month, now.day);
      } else {
        final joinDate = Globals.userDetails?.joiningDate;
        final isJoinMonth = joinDate != null &&
            joinDate.year == _selectedYear &&
            joinDate.month == _selectedMonth;
        final startDay = isJoinMonth ? joinDate.day : 1;
        _selectedDate = DateTime(_selectedYear, _selectedMonth, startDay);
      }
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _scrollToSelectedDate(animate: false),
      );
    }
    _rebuildStream();
  }

  String _monthName(int month) {
    const months = [
      'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December',
    ];
    return months[month - 1];
  }

  void _onDateSelected(DateTime date) {
    setState(() {
      _selectedDate = date;
    });
    _scrollToSelectedDate();
  }

  void _scrollToSelectedDate({bool animate = true}) {
    if (!_dateStripController.hasClients) return;
    final joinDate = Globals.userDetails?.joiningDate;
    final isJoinMonth = joinDate != null &&
        joinDate.year == _selectedYear &&
        joinDate.month == _selectedMonth;
    final startDay = isJoinMonth ? joinDate.day : 1;
    final maxDay = DateTime(_selectedYear, _selectedMonth + 1, 0).day;
    if (_selectedDate.day > maxDay) return;
    const itemWidth = 64.0;
    const separatorWidth = 8.0;
    const stripPadding = 4.0;
    final index = _selectedDate.day - startDay;
    final viewWidth = _dateStripController.position.viewportDimension;
    final offset = index * (itemWidth + separatorWidth);
    final target = (offset - (viewWidth / 2) + (itemWidth / 2) + stripPadding)
        .clamp(0.0, _dateStripController.position.maxScrollExtent);
    if (animate) {
      _dateStripController.animateTo(
        target,
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeInOut,
      );
    } else {
      _dateStripController.jumpTo(target);
    }
  }

  @override
  void dispose() {
    _leavesSub?.cancel();
    _leaveTypeSub?.cancel();
    _holidaySub?.cancel();
    _dateStripController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final now = DateTime.now();
    final today = DateUtils.dateOnly(now);
    final monthStart = DateTime(_selectedYear, _selectedMonth, 1);
    final monthEnd = DateTime(_selectedYear, _selectedMonth + 1, 1);
    final userDetails = Globals.userDetails;

    if (userDetails == null) {
      return Center(
        child: Text(
          'User details not available',
          style: textTheme.bodyLarge?.copyWith(
            color: colorScheme.onSurface.withValues(alpha: 0.4),
          ),
        ),
      );
    }

    return StreamBuilder<_MyAttendanceData>(
      stream: _attendanceStream,
      builder: (context, snapshot) {
        final data = snapshot.data;
        final records = data?.records ?? [];
        _allUsers = data?.allUsers ?? [];
        _designations = data?.designations ?? [];
        final monthRecords = records
            .where(
              (r) =>
                  r.date != null &&
                  !r.date!.isBefore(monthStart) &&
                  r.date!.isBefore(monthEnd),
            )
            .toList();
        final presentDays = monthRecords.length;

        final workingDaysConfig = DashboardCache.attendanceConfig?.workingDays;
        List<Map<String, dynamic>> workingDaysList = [];
        if (workingDaysConfig != null && workingDaysConfig.isNotEmpty && workingDaysConfig != '[]') {
          try {
            workingDaysList = List<Map<String, dynamic>>.from(
              (jsonDecode(workingDaysConfig) as List).map((e) => Map<String, dynamic>.from(e as Map)),
            );
          } catch (_) {}
        }
        const dayNames = [
          'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday',
        ];
        bool isWorkingDay(DateTime date) {
          if (workingDaysList.isEmpty) return true;
          final dayData = workingDaysList.firstWhere(
            (d) => d['day_name'] == dayNames[date.weekday - 1],
            orElse: () => {'selected': true},
          );
          return dayData['selected'] == true;
        }

        // "Working Days" covers the whole month (not just the days elapsed
        // so far): total days in the month − weekly off days (from
        // attendance_configuration.working_days) − holidays.
        // Approved leaves do not reduce working days; they are shown
        // separately in the Leave stat card.
        final monthLastDay = monthEnd.subtract(const Duration(days: 1));
        final isCurrentMonth =
            !today.isBefore(monthStart) && today.isBefore(monthEnd);
        int scheduledDays = 0;
        int holidayDays = 0;
        int leaveDays = 0;
        int elapsedWork = 0;
        int elapsedHolidays = 0;
        for (var d = monthStart;
            !d.isAfter(monthLastDay);
            d = d.add(const Duration(days: 1))) {
          if (!isWorkingDay(d)) continue;
          scheduledDays++;
          final isHoliday = _holidayFor(d) != null;
          if (isHoliday) holidayDays++;
          // Future days of the current month only count towards the month's
          // total working days; Present/Absent/Leave use the elapsed days.
          if (isCurrentMonth && d.isAfter(today)) continue;
          elapsedWork++;
          if (isHoliday) {
            elapsedHolidays++;
          } else if (_leaveForDate(d) != null) {
            leaveDays++;
          }
        }
        final totalWorkingDays =
            (scheduledDays - holidayDays).clamp(0, scheduledDays);
        final absentDays = (elapsedWork - elapsedHolidays - leaveDays - presentDays)
            .clamp(0, elapsedWork);

        final recordByDate = {
          for (final r in monthRecords)
            if (r.date != null)
              DateUtils.dateOnly(r.date!).toIso8601String(): r,
        };

        final config = DashboardCache.attendanceConfig;
        final checkinEnabled = config?.setCheckinTimeGlobal == true;
        final checkoutEnabled = config?.setCheckoutTimeGlobal == true;

        return LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 1000;
            final joinDate = userDetails.joiningDate;
            final isJoinMonth = joinDate != null &&
                joinDate.year == _selectedYear &&
                joinDate.month == _selectedMonth;
            final startDay = isJoinMonth ? joinDate.day : 1;
            final maxDay = DateTime(_selectedYear, _selectedMonth + 1, 0).day;
            final dayCount = maxDay - startDay + 1;
            final dateKey = DateUtils.dateOnly(_selectedDate).toIso8601String();
            final selectedRecord = recordByDate[dateKey];
            final dateIsWorkDay = isWorkingDay(_selectedDate);
            final dateIsPastOrToday = !_selectedDate.isAfter(today);

            final selectedLeave = _leaveForDate(_selectedDate);
            final selectedHoliday = _holidayFor(_selectedDate);

            final content = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildStatsRow(context, presentDays, absentDays, leaveDays,
                    holidayDays, totalWorkingDays),
                const SizedBox(height: 24),
                _buildCalendarHeader(context, presentDays, totalWorkingDays),
                const SizedBox(height: 12),
                SizedBox(
                  height: 80,
                  child: ListView.separated(
                    controller: _dateStripController,
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    itemCount: dayCount,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                      final day = startDay + index;
                      final date = DateTime(_selectedYear, _selectedMonth, day);
                      final dk = DateUtils.dateOnly(date).toIso8601String();
                      final rec = recordByDate[dk];
                      final isWorkDay = isWorkingDay(date);
                      final isPast = !date.isAfter(today);
                      final leaveOnDate = _leaveForDate(date);
                      final holidayOnDate = _holidayFor(date);
                      return AttendanceCalendarCard(
                        date: date,
                        isSelected: DateUtils.isSameDay(_selectedDate, date),
                        isToday: DateUtils.isSameDay(date, today),
                        isWorkingDay: isWorkDay,
                        presentCount: rec != null ? 1 : 0,
                        absentCount: isWorkDay &&
                                isPast &&
                                rec == null &&
                                leaveOnDate == null &&
                                holidayOnDate == null
                            ? 1
                            : 0,
                        notSubmittedCount: 0,
                        isHoliday: holidayOnDate != null,
                        isLeave: leaveOnDate != null,
                        onTap: () => _onDateSelected(date),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 16),
                _buildSelectedDateDetail(
                  context, selectedRecord, selectedLeave, selectedHoliday,
                  dateIsWorkDay, dateIsPastOrToday,
                  config, checkinEnabled, checkoutEnabled,
                ),
              ],
            );

            final attendanceCard = Card(
              elevation: 0,
              color: colorScheme.surface.withValues(alpha: 0.4),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: BorderSide(color: colorScheme.outline.withValues(alpha: 0.4)),
              ),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: content,
              ),
            );

            if (isWide) {
              return attendanceCard;
            } else {
              return SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                child: attendanceCard,
              );
            }
          },
        );
      },
    );
  }

  Widget _buildStatsRow(BuildContext context, int present, int absent,
      int leaveDays, int holidayDays, int workingDays) {
    final colorScheme = Theme.of(context).colorScheme;
    final cards = [
      (label: 'Present', value: '$present', color: const Color(0xFF10B981), icon: Icons.check_circle_rounded),
      (label: 'Absent', value: '$absent', color: const Color(0xFFEF4444), icon: Icons.cancel_rounded),
      (label: 'Leave', value: '$leaveDays', color: const Color(0xFF3B82F6), icon: Icons.event_outlined),
      (label: 'Holiday', value: '$holidayDays', color: kHolidayColor, icon: Icons.celebration_outlined),
      (label: 'Working Days', value: '$workingDays', color: colorScheme.primary, icon: Icons.calendar_today_rounded),
    ];

    return Row(
      spacing: 12,
      children: cards.map((c) => Expanded(
        child: _StatCard(
          label: c.label,
          value: c.value,
          color: c.color,
          icon: c.icon,
        ),
      )).toList(),
    );
  }

  Widget _buildCalendarHeader(BuildContext context, int presentDays, int totalWorkingDays) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Row(
      children: [
        Icon(Icons.calendar_month_rounded, size: 18, color: colorScheme.primary),
        const SizedBox(width: 8),
        Text(
          '${_monthName(_selectedMonth)} $_selectedYear',
          style: textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        const Spacer(),
        Text(
          '$presentDays / $totalWorkingDays days',
          style: textTheme.labelSmall?.copyWith(
            color: colorScheme.onSurface.withValues(alpha: 0.5),
          ),
        ),
      ],
    );
  }

  Widget _buildSelectedDateDetail(
    BuildContext context,
    AttendanceData? record,
    Leave? selectedLeave,
    String? holidayName,
    bool isWorkDay,
    bool isPastOrToday,
    dynamic config,
    bool checkinEnabled,
    bool checkoutEnabled,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    // A holiday overrides absent/leave: no attendance was expected that day.
    if (holidayName != null && record == null) {
      return _holidayCard(context, holidayName);
    }

    // Show leave card if the selected date is covered by an approved leave
    if (selectedLeave != null) {
      final fmt = DateFormat('dd MMM yyyy');
      final from = selectedLeave.fromDate != null ? fmt.format(selectedLeave.fromDate!) : '';
      final upto = selectedLeave.uptoDate != null ? fmt.format(selectedLeave.uptoDate!) : '';
      final range = from == upto ? from : '$from – $upto';
      final leaveName = _leaveNameById[selectedLeave.leaveTypeId] ?? selectedLeave.leaveTypeId ?? 'Leave';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Absent card first
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: colorScheme.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: colorScheme.outline.withValues(alpha: 0.6), width: 1.5),
            ),
            child: Row(
              children: [
                Icon(Icons.cancel_rounded, color: Colors.red, size: 22),
                const SizedBox(width: 12),
                Text('Absent',
                  style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold, color: Colors.red),
                ),
                const SizedBox(width: 8),
                Text('${_selectedDate.day} ${_monthName(_selectedDate.month)} ${_selectedDate.year}',
                  style: textTheme.bodySmall?.copyWith(color: Colors.red.shade300),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          // Leave card below
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: const Color(0xFF3B82F6).withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFF3B82F6).withValues(alpha: 0.3), width: 1.5),
            ),
            child: Row(
              children: [
                Icon(Icons.event_outlined, color: const Color(0xFF3B82F6), size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        leaveName,
                        style: textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: const Color(0xFF3B82F6),
                        ),
                      ),
                      if (range.isNotEmpty)
                        Text(
                          range,
                          style: textTheme.bodySmall?.copyWith(
                            color: const Color(0xFF3B82F6).withValues(alpha: 0.7),
                          ),
                        ),
                      if (selectedLeave.leaveDetails != null && selectedLeave.leaveDetails!.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            selectedLeave.leaveDetails!,
                            style: textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurface.withValues(alpha: 0.55),
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    if (!isWorkDay) {
      return Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: colorScheme.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: colorScheme.outline.withValues(alpha: 0.6), width: 1.5),
        ),
        child: Row(
          children: [
            Icon(Icons.weekend_rounded, color: const Color(0xFF6B7280), size: 22),
            const SizedBox(width: 12),
            Text('Weekly Off',
              style: textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold, color: const Color(0xFF6B7280),
              ),
            ),
            const SizedBox(width: 8),
            Text('${_selectedDate.day} ${_monthName(_selectedDate.month)} ${_selectedDate.year}',
              style: textTheme.bodySmall?.copyWith(color: const Color(0xFF6B7280).withValues(alpha: 0.7)),
            ),
          ],
        ),
      );
    }

    if (record == null) {
      if (isPastOrToday) {
        return Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: colorScheme.outline.withValues(alpha: 0.6), width: 1.5),
          ),
          child: Row(
            children: [
              Icon(Icons.cancel_rounded, color: Colors.red, size: 22),
              const SizedBox(width: 12),
              Text('Absent',
                style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold, color: Colors.red),
              ),
              const SizedBox(width: 8),
              Text('${_selectedDate.day} ${_monthName(_selectedDate.month)} ${_selectedDate.year}',
                style: textTheme.bodySmall?.copyWith(color: Colors.red.shade300),
              ),
            ],
          ),
        );
      }
      return const SizedBox.shrink();
    }

    final checkInTime = record.startsAt != null
        ? TimeOfDay.fromDateTime(IstTime.toIst(record.startsAt!)).format(context)
        : null;
    final checkOutTime = checkoutEnabled && record.endsAt != null
        ? TimeOfDay.fromDateTime(IstTime.toIst(record.endsAt!)).format(context)
        : null;

    // Scheduled times from working days config
    final scheduledCheckIn = (checkinEnabled && config != null)
        ? _workingDayTime(config.workingDays, record.startsAt ?? _selectedDate, isFrom: true)
        : null;
    final scheduledCheckOut = (checkoutEnabled && config != null)
        ? _workingDayTime(config.workingDays, record.endsAt ?? _selectedDate, isFrom: false)
        : null;

    String? checkInStatus;
    String? checkInStatusLabel;
    if (record.startsAt != null && config != null && config.setCheckinTimeGlobal) {
      final configuredTime = _workingDayTime(config.workingDays, IstTime.toIst(record.startsAt!), isFrom: true);
      if (configuredTime != null) {
        final parts = configuredTime.split(':');
        if (parts.length >= 2) {
          final configured = int.parse(parts[0]) * 60 + int.parse(parts[1]);
          final actual = IstTime.toIst(record.startsAt!).hour * 60 + IstTime.toIst(record.startsAt!).minute;
          final diff = actual - configured;
          if (diff > 0) {
            checkInStatus = 'late';
            checkInStatusLabel = _formatDuration(diff, 'Late');
          } else {
            checkInStatus = 'on_time';
            checkInStatusLabel = 'On Time';
          }
        }
      }
    }

    String? checkOutStatus;
    String? checkOutStatusLabel;
    if (record.endsAt != null && config != null && config.setCheckoutTimeGlobal) {
      final configuredTime = _workingDayTime(config.workingDays, IstTime.toIst(record.endsAt!), isFrom: false);
      if (configuredTime != null) {
        final parts = configuredTime.split(':');
        if (parts.length >= 2) {
          final configured = int.parse(parts[0]) * 60 + int.parse(parts[1]);
          final actual = IstTime.toIst(record.endsAt!).hour * 60 + IstTime.toIst(record.endsAt!).minute;
          final diff = configured - actual;
          if (diff > 0) {
            checkOutStatus = 'early';
            checkOutStatusLabel = _formatDuration(diff, 'Early out');
          }
        }
      }
    }

    final markedByUser = record.markedById != null
        ? _allUsers.where((u) => u.id == record.markedById).firstOrNull
        : null;
    final markedByName = markedByUser?.name;
    final markedByDesignation = markedByUser?.designationId != null
        ? _designations.where((d) => d.id == markedByUser!.designationId).map((d) => d.designationName).firstOrNull
        : null;

    final presentCard = Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.6), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.check_circle_rounded, size: 18, color: Colors.green),
              const SizedBox(width: 8),
              Text('Present',
                style: textTheme.titleSmall?.copyWith(
                  color: Colors.green.shade700, fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(width: 8),
              Text('${_selectedDate.day} ${_monthName(_selectedDate.month)} ${_selectedDate.year}',
                style: textTheme.bodySmall?.copyWith(color: Colors.green.shade300),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // Check-in card
          if (checkinEnabled)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.green.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.green.withValues(alpha: 0.2)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Icon(Icons.login_rounded, size: 16, color: Colors.green),
                    const SizedBox(width: 6),
                    Text('Check-In',
                      style: textTheme.labelMedium?.copyWith(
                        color: Colors.green, fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (record.checkInQrOrCodeOrNone == 'qr' || record.checkInQrOrCodeOrNone == 'code')
                      Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: _MyQrCodeBadge(type: record.checkInQrOrCodeOrNone),
                      ),
                    const Spacer(),
                    if (checkInStatusLabel != null)
                      _MyStatusBadge(
                        label: checkInStatusLabel,
                        color: checkInStatus == 'late' ? Colors.red : Colors.green,
                      ),
                  ]),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      if (scheduledCheckIn != null) ...[
                        Icon(Icons.schedule_rounded, size: 13, color: colorScheme.onSurface.withValues(alpha: 0.4)),
                        const SizedBox(width: 4),
                        Text(
                          _fmt24to12(scheduledCheckIn),
                          style: textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurface.withValues(alpha: 0.5), fontSize: 11,
                          ),
                        ),
                        const SizedBox(width: 12),
                      ],
                      Icon(Icons.access_time_rounded, size: 13, color: Colors.green.withValues(alpha: 0.8)),
                      const SizedBox(width: 4),
                      Text(
                        checkInTime ?? '—',
                        style: textTheme.bodySmall?.copyWith(
                          color: Colors.green.shade700, fontWeight: FontWeight.w600, fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                  if (record.checkInLocationAddress != null && record.checkInLocationAddress!.isNotEmpty)
                    _SimpleDetailRow(icon: Icons.location_on_outlined, text: record.checkInLocationAddress!),
                  if (record.checkinDistanceFromOffice != null)
                    _SimpleDetailRow(
                      icon: Icons.straighten_rounded,
                      text: '${record.checkinDistanceFromOffice!.toStringAsFixed(0)} m away from office',
                    ),
                ],
              ),
            ),
          // Check-out card
          if (checkoutEnabled) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.orange.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.orange.withValues(alpha: 0.2)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Icon(Icons.logout_rounded, size: 16, color: Colors.orange),
                    const SizedBox(width: 6),
                    Text('Check-Out',
                      style: textTheme.labelMedium?.copyWith(
                        color: Colors.orange, fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (record.checkOutQrOrCodeOrNone == 'qr' || record.checkOutQrOrCodeOrNone == 'code')
                      Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: _MyQrCodeBadge(type: record.checkOutQrOrCodeOrNone!),
                      ),
                    const Spacer(),
                    if (checkOutStatusLabel != null)
                      _MyStatusBadge(
                        label: checkOutStatusLabel,
                        color: checkOutStatus == 'early' ? Colors.red : Colors.green,
                      ),
                  ]),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      if (scheduledCheckOut != null) ...[
                        Icon(Icons.schedule_rounded, size: 13, color: colorScheme.onSurface.withValues(alpha: 0.4)),
                        const SizedBox(width: 4),
                        Text(
                          _fmt24to12(scheduledCheckOut),
                          style: textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurface.withValues(alpha: 0.5), fontSize: 11,
                          ),
                        ),
                        const SizedBox(width: 12),
                      ],
                      Icon(Icons.access_time_rounded, size: 13, color: Colors.orange.withValues(alpha: 0.8)),
                      const SizedBox(width: 4),
                      Text(
                        checkOutTime ?? '—',
                        style: textTheme.bodySmall?.copyWith(
                          color: Colors.orange.shade700, fontWeight: FontWeight.w600, fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                  if (record.checkOutLocationAddress != null && record.checkOutLocationAddress!.isNotEmpty)
                    _SimpleDetailRow(icon: Icons.location_on_outlined, text: record.checkOutLocationAddress!),
                  if (record.checkoutDistanceFromOffice != null)
                    _SimpleDetailRow(
                      icon: Icons.straighten_rounded,
                      text: '${record.checkoutDistanceFromOffice!.toStringAsFixed(0)} m away from office',
                    ),
                ],
              ),
            ),
          ],
          // Show basic location when checkin time is not enabled
          if (!checkinEnabled && record.checkInLocationAddress != null && record.checkInLocationAddress!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _SimpleDetailRow(icon: Icons.location_on_outlined, text: record.checkInLocationAddress!),
            ),
          // Marked by
          if (markedByName != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  Icon(Icons.admin_panel_settings_outlined, size: 14, color: Colors.green),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      'Marked by $markedByName',
                      style: textTheme.bodySmall?.copyWith(
                        color: Colors.green.shade700, fontWeight: FontWeight.w600,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (markedByDesignation != null) ...[
                    const SizedBox(width: 4),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                      decoration: BoxDecoration(
                        color: Colors.purple.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: Colors.purple.withValues(alpha: 0.3)),
                      ),
                      child: Text(
                        markedByDesignation,
                        style: textTheme.labelSmall?.copyWith(
                          fontSize: 9, color: Colors.purple, fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );

    // Present on a holiday: show the holiday first, then the attendance.
    if (holidayName != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _holidayCard(context, holidayName),
          const SizedBox(height: 10),
          presentCard,
        ],
      );
    }
    return presentCard;
  }

  /// Purple card naming the holiday falling on the selected date.
  Widget _holidayCard(BuildContext context, String name) {
    final textTheme = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: kHolidayColor.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: kHolidayColor.withValues(alpha: 0.3),
          width: 1.5,
        ),
      ),
      child: Row(
        children: [
          const Icon(Icons.celebration_outlined, color: kHolidayColor, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Holiday',
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: kHolidayColor,
                  ),
                ),
                Text(
                  '$name · ${_selectedDate.day} ${_monthName(_selectedDate.month)} ${_selectedDate.year}',
                  style: textTheme.bodySmall?.copyWith(
                    color: kHolidayColor.withValues(alpha: 0.75),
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

class _StatCard extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  final IconData icon;

  const _StatCard({
    required this.label,
    required this.value,
    required this.color,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: colorScheme.outline.withValues(alpha: 0.4),
          width: 1.5,
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.08),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: color, size: 22),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value,
                  style: textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onSurface,
                    letterSpacing: -0.5,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: textTheme.labelMedium?.copyWith(
                    color: colorScheme.onSurface.withValues(alpha: 0.5),
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SimpleDetailRow extends StatelessWidget {
  final IconData icon;
  final String text;
  const _SimpleDetailRow({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        children: [
          Icon(icon, size: 13, color: colorScheme.onSurface.withValues(alpha: 0.5)),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              text,
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.5),
                fontSize: 11,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class _MyQrCodeBadge extends StatelessWidget {
  final String type;
  const _MyQrCodeBadge({required this.type});

  @override
  Widget build(BuildContext context) {
    final (icon, label, color) = type == 'qr'
        ? (Icons.qr_code_rounded, 'QR', Colors.indigo)
        : (Icons.security_rounded, 'OTP', Colors.teal);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  fontSize: 10,
                  color: color,
                  fontWeight: FontWeight.bold,
                ),
          ),
        ],
      ),
    );
  }
}

class _MyStatusBadge extends StatelessWidget {
  final String label;
  final Color color;
  const _MyStatusBadge({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.bold,
          color: color,
        ),
      ),
    );
  }
}

class _MyAttendanceData {
  final List<AttendanceData> records;
  final List<AppUser> allUsers;
  final List<DesignationData> designations;

  const _MyAttendanceData({
    required this.records,
    required this.allUsers,
    required this.designations,
  });
}

String _fmt24to12(String hhmm) {
  final parts = hhmm.split(':');
  if (parts.length < 2) return hhmm;
  var h = int.tryParse(parts[0]) ?? 0;
  final m = int.tryParse(parts[1]) ?? 0;
  final suffix = h >= 12 ? 'PM' : 'AM';
  h = h == 0 ? 12 : (h > 12 ? h - 12 : h);
  return m == 0 ? '$h $suffix' : '$h:${m.toString().padLeft(2, '0')} $suffix';
}

String? _workingDayTime(String workingDaysJson, DateTime date, {required bool isFrom}) {
  try {
    final raw = jsonDecode(workingDaysJson);
    if (raw is! List) return null;
    const dayNames = ['monday','tuesday','wednesday','thursday','friday','saturday','sunday'];
    final dayName = dayNames[date.weekday - 1];
    for (final e in raw) {
      if (e is! Map) continue;
      if ((e['day_name'] as String?)?.toLowerCase() == dayName && e['selected'] == true) {
        return e[isFrom ? 'from' : 'to'] as String?;
      }
    }
  } catch (_) {}
  return null;
}

String _formatDuration(int diffMinutes, String prefix) {
  if (diffMinutes < 60) return '$prefix by $diffMinutes min';
  final hours = diffMinutes ~/ 60;
  final mins = diffMinutes % 60;
  if (mins == 0) return '$prefix by $hours hr';
  return '$prefix by $hours hr $mins min';
}
