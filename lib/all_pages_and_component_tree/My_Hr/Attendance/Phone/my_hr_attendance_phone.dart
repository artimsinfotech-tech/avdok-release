import '../../../../Global/functions/ist_time.dart';
import 'package:avdok/Global/widgets/app_back_button.dart';
import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:rxdart/rxdart.dart';

import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../database/database.dart';
import '../../../../models/user_model.dart';
import '../../../../services/attendance_service.dart';
import '../../../../services/designation_service.dart';
import '../../../../services/globals.dart';
import '../../../../services/holiday_service.dart';
import '../../../../services/user_service.dart';
import '../../../People/Attendance/Common/attendance_calendar_card.dart';

/// Phone layout for My HR ▸ Attendance.
///
/// Read-only view of the signed-in employee's own attendance for one month:
/// the same data as `MyHrAttendanceWeb`, re-laid-out for a single narrow
/// column — month/year pickers on their own row, stat cards in a two-per-row
/// grid, then the day strip and the detail card for the selected date.
class MyHrAttendancePhone extends StatefulWidget {
  const MyHrAttendancePhone({super.key});

  @override
  State<MyHrAttendancePhone> createState() => _MyHrAttendancePhoneState();
}

class _MyHrAttendancePhoneState extends State<MyHrAttendancePhone> {
  static const double _itemWidth = 64;
  static const double _separatorWidth = 8;
  static const double _stripPadding = 16;

  late int _selectedYear;
  late int _selectedMonth;
  late DateTime _selectedDate;
  late Stream<_MyAttendanceData> _attendanceStream;

  List<AppUser> _allUsers = const <AppUser>[];
  List<DesignationData> _designations = const <DesignationData>[];
  List<Leave> _myLeaves = const <Leave>[];
  Map<String, String> _leaveNameById = const <String, String>{};
  Map<String, String> _holidayNameByDate = const <String, String>{};

  StreamSubscription<List<Leave>>? _leavesSub;
  StreamSubscription<List<LeaveType>>? _leaveTypeSub;
  StreamSubscription<Map<String, String>>? _holidaySub;

  final ScrollController _dateStripController = ScrollController();

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _selectedYear = now.year;
    _selectedMonth = now.month;
    _selectedDate = DateUtils.dateOnly(now);
    _rebuildStream();
    _initLeavesStream();
    _initLeaveTypeStream();
    _initHolidayStream();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _scrollToSelectedDate(animate: false),
    );
  }

  @override
  void dispose() {
    _leavesSub?.cancel();
    _leaveTypeSub?.cancel();
    _holidaySub?.cancel();
    _dateStripController.dispose();
    super.dispose();
  }

  // ── Streams ────────────────────────────────────────────────────────────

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
      _attendanceStream = const Stream<_MyAttendanceData>.empty();
    }
  }

  void _initLeavesStream() {
    final userId = Globals.userDetails?.id;
    if (userId == null) return;
    final db = AppDatabase.instance;
    _leavesSub =
        (db.select(db.leaves)
              ..where((t) => t.appliedById.equals(userId))
              ..where((t) => t.rowDeleted.equals(false)))
            .watch()
            .listen((leaves) {
              if (mounted) setState(() => _myLeaves = leaves);
            });
  }

  void _initLeaveTypeStream() {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;
    final db = AppDatabase.instance;
    _leaveTypeSub =
        (db.select(db.leaveTypes)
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

  // ── Helpers ────────────────────────────────────────────────────────────

  /// Holiday name for [date], or null when it is an ordinary day.
  String? _holidayFor(DateTime date) =>
      _holidayNameByDate[HolidayService.dateKey(date)];

  /// The approved leave covering [date], if any.
  Leave? _leaveForDate(DateTime date) {
    final d = DateUtils.dateOnly(date);
    for (final l in _myLeaves) {
      if (l.status != 'Approved') continue;
      if (l.fromDate == null || l.uptoDate == null) continue;
      final from = DateUtils.dateOnly(l.fromDate!);
      final upto = DateUtils.dateOnly(l.uptoDate!);
      if (!d.isBefore(from) && !d.isAfter(upto)) return l;
    }
    return null;
  }

  /// First day shown for the selected month — clamped to the joining date so
  /// days before the employee joined are never offered.
  int get _startDay {
    final joinDate = Globals.userDetails?.joiningDate;
    if (joinDate != null &&
        joinDate.year == _selectedYear &&
        joinDate.month == _selectedMonth) {
      return joinDate.day;
    }
    return 1;
  }

  int get _lastDayOfMonth => DateTime(_selectedYear, _selectedMonth + 1, 0).day;

  List<Map<String, dynamic>> _parseWorkingDays(String? raw) {
    if (raw == null || raw.isEmpty || raw == '[]') {
      return const <Map<String, dynamic>>[];
    }
    try {
      return List<Map<String, dynamic>>.from(
        (jsonDecode(raw) as List).map(
          (e) => Map<String, dynamic>.from(e as Map),
        ),
      );
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
  }

  bool _isWorkingDay(DateTime date, List<Map<String, dynamic>> workingDays) {
    if (workingDays.isEmpty) return true;
    final dayData = workingDays.firstWhere(
      (d) => d['day_name'] == _dayKeys[date.weekday - 1],
      orElse: () => const <String, dynamic>{'selected': true},
    );
    return dayData['selected'] == true;
  }

  String _monthName(int month) => _monthNames[month - 1];

  String _prettyDate(DateTime date) =>
      '${date.day} ${_monthName(date.month)} ${date.year}';

  // ── Selection ──────────────────────────────────────────────────────────

  void _onYearChanged(int year) {
    if (year == _selectedYear) return;
    final now = DateTime.now();
    final joinDate = Globals.userDetails?.joiningDate;
    final startMonth = (joinDate != null && joinDate.year == year)
        ? joinDate.month
        : 1;
    final endMonth = year == now.year ? now.month : 12;
    setState(() {
      _selectedYear = year;
      // Keep the month inside the range that is valid for the new year.
      _selectedMonth = _selectedMonth.clamp(startMonth, endMonth);
      _selectedDate = _defaultDateForMonth();
    });
    _rebuildStream();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _scrollToSelectedDate(animate: false),
    );
  }

  void _onMonthChanged(int month) {
    if (month == _selectedMonth) return;
    setState(() {
      _selectedMonth = month;
      _selectedDate = _defaultDateForMonth();
    });
    _rebuildStream();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _scrollToSelectedDate(animate: false),
    );
  }

  /// Today when the selected month is the current one, otherwise its first
  /// selectable day.
  DateTime _defaultDateForMonth() {
    final now = DateTime.now();
    if (_selectedYear == now.year && _selectedMonth == now.month) {
      return DateUtils.dateOnly(now);
    }
    return DateTime(_selectedYear, _selectedMonth, _startDay);
  }

  void _onDateSelected(DateTime date) {
    setState(() => _selectedDate = DateUtils.dateOnly(date));
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _scrollToSelectedDate(),
    );
  }

  void _scrollToSelectedDate({bool animate = true}) {
    if (!_dateStripController.hasClients) return;
    if (_selectedDate.day > _lastDayOfMonth) return;
    final index = _selectedDate.day - _startDay;
    if (index < 0) return;
    final viewWidth = _dateStripController.position.viewportDimension;
    final offset = _stripPadding + index * (_itemWidth + _separatorWidth);
    final target = (offset - (viewWidth / 2) + (_itemWidth / 2)).clamp(
      0.0,
      _dateStripController.position.maxScrollExtent,
    );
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

  // ── Build ──────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final userDetails = Globals.userDetails;

    return PhoneScaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        backgroundColor: colorScheme.surface,
        elevation: 0,
        leading: const AppBackButton(iconSize: 20),
        // Same header treatment as Attendance / Holiday List.
        title: Align(
          alignment: Alignment.centerRight,
          child: Text(
            'My Attendance',
            style: textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurface,
            ),
          ),
        ),
      ),
      body: userDetails == null
          ? _buildNoUserState(context)
          : ValueListenableBuilder<AttendanceConfiguration?>(
              valueListenable: DashboardCache.attendanceConfigNotifier,
              builder: (context, config, _) {
                return StreamBuilder<_MyAttendanceData>(
                  stream: _attendanceStream,
                  builder: (context, snapshot) {
                    final data = snapshot.data;
                    _allUsers = data?.allUsers ?? const <AppUser>[];
                    _designations =
                        data?.designations ?? const <DesignationData>[];
                    return _buildBody(
                      context,
                      userDetails: userDetails,
                      records: data?.records ?? const <AttendanceData>[],
                      config: config,
                    );
                  },
                );
              },
            ),
    );
  }

  Widget _buildNoUserState(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.person_off_outlined,
              size: 44,
              color: colorScheme.onSurface.withValues(alpha: 0.25),
            ),
            const SizedBox(height: 12),
            Text(
              'User details not available',
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.5),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Sign in again to see your attendance.',
              textAlign: TextAlign.center,
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.4),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context, {
    required UserModel userDetails,
    required List<AttendanceData> records,
    required AttendanceConfiguration? config,
  }) {
    final today = DateUtils.dateOnly(DateTime.now());
    final monthStart = DateTime(_selectedYear, _selectedMonth, 1);
    final monthEnd = DateTime(_selectedYear, _selectedMonth + 1, 1);

    final monthRecords = records
        .where(
          (r) =>
              r.date != null &&
              !r.date!.isBefore(monthStart) &&
              r.date!.isBefore(monthEnd),
        )
        .toList();
    final presentDays = monthRecords.length;

    final workingDays = _parseWorkingDays(config?.workingDays);

    // "Working Days" covers the whole month (not just the days elapsed
    // so far): total days in the month − weekly off days (from
    // attendance_configuration.working_days) − holidays.
    // Approved leaves do not reduce working days; they are shown
    // separately in the Leave stat card.
    final monthLastDay = monthEnd.subtract(const Duration(days: 1));
    final isCurrentMonth =
        !today.isBefore(monthStart) && today.isBefore(monthEnd);
    var scheduledDays = 0;
    var holidayDays = 0;
    var leaveDays = 0;
    var elapsedWork = 0;
    var elapsedHolidays = 0;
    for (var d = monthStart;
        !d.isAfter(monthLastDay);
        d = d.add(const Duration(days: 1))) {
      if (!_isWorkingDay(d, workingDays)) continue;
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
    final totalWorkingDays = (scheduledDays - holidayDays).clamp(
      0,
      scheduledDays,
    );
    final absentDays = (elapsedWork - elapsedHolidays - leaveDays - presentDays)
        .clamp(
      0,
      elapsedWork,
    );

    final recordByDate = <String, AttendanceData>{
      for (final r in monthRecords)
        if (r.date != null) DateUtils.dateOnly(r.date!).toIso8601String(): r,
    };

    final selectedKey = DateUtils.dateOnly(_selectedDate).toIso8601String();

    return ListView(
      padding: const EdgeInsets.only(top: 4, bottom: 32),
      children: [
        _padded(_buildPeriodSelector(context, userDetails)),
        const SizedBox(height: 16),
        _padded(
          _buildStats(
            context,
            present: presentDays,
            absent: absentDays,
            leaveDays: leaveDays,
            holidayDays: holidayDays,
            workingDays: totalWorkingDays,
          ),
        ),
        const SizedBox(height: 20),
        _padded(_buildStripHeader(context, presentDays, totalWorkingDays)),
        const SizedBox(height: 10),
        _buildDateStrip(
          context,
          recordByDate: recordByDate,
          workingDays: workingDays,
          today: today,
        ),
        const SizedBox(height: 16),
        _padded(
          _buildSelectedDateDetail(
            context,
            record: recordByDate[selectedKey],
            leave: _leaveForDate(_selectedDate),
            holidayName: _holidayFor(_selectedDate),
            isWorkDay: _isWorkingDay(_selectedDate, workingDays),
            isPastOrToday: !_selectedDate.isAfter(today),
            config: config,
          ),
        ),
      ],
    );
  }

  Widget _padded(Widget child) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: child,
  );

  // ── Period selector ────────────────────────────────────────────────────

  Widget _buildPeriodSelector(BuildContext context, UserModel userDetails) {
    final now = DateTime.now();
    final joinDate = userDetails.joiningDate;
    final joinYear = joinDate?.year ?? now.year;
    final startMonth = (joinDate != null && joinDate.year == _selectedYear)
        ? joinDate.month
        : 1;
    final endMonth = _selectedYear == now.year ? now.month : 12;

    // Year first, then month; both share the row equally.
    return Row(
      children: [
        Expanded(
          child: CustomDropdown<int>(
            value: _selectedYear,
            hintText: 'Year',
            validate: false,
            isRequired: false,
            items: List<DropdownMenuItem<int>>.generate(
              (now.year - joinYear + 1).clamp(1, 100),
              (i) => DropdownMenuItem<int>(
                value: joinYear + i,
                child: Text('${joinYear + i}'),
              ),
            ),
            onChanged: (v) {
              if (v != null) _onYearChanged(v);
            },
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: CustomDropdown<int>(
            value: _selectedMonth,
            hintText: 'Month',
            validate: false,
            isRequired: false,
            items: List<DropdownMenuItem<int>>.generate(
              (endMonth - startMonth + 1).clamp(1, 12),
              (i) => DropdownMenuItem<int>(
                value: startMonth + i,
                child: Text(_monthName(startMonth + i)),
              ),
            ),
            onChanged: (v) {
              if (v != null) _onMonthChanged(v);
            },
          ),
        ),
      ],
    );
  }

  // ── Stats ──────────────────────────────────────────────────────────────

  Widget _buildStats(
    BuildContext context, {
    required int present,
    required int absent,
    required int leaveDays,
    required int holidayDays,
    required int workingDays,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final cards = <({String label, String value, Color color, IconData icon})>[
      (
        label: 'Present',
        value: '$present',
        color: const Color(0xFF10B981),
        icon: Icons.check_circle_rounded,
      ),
      (
        label: 'Absent',
        value: '$absent',
        color: const Color(0xFFEF4444),
        icon: Icons.cancel_rounded,
      ),
      (
        label: 'Leave',
        value: '$leaveDays',
        color: const Color(0xFF3B82F6),
        icon: Icons.event_outlined,
      ),
      (
        label: 'Holiday',
        value: '$holidayDays',
        color: kHolidayColor,
        icon: Icons.celebration_outlined,
      ),
      (
        label: 'Working Days',
        value: '$workingDays',
        color: colorScheme.primary,
        icon: Icons.calendar_today_rounded,
      ),
    ];

    // Two per row, with the last card taking the full width so nothing has to
    // squeeze at 360 px.
    return LayoutBuilder(
      builder: (context, constraints) {
        final halfWidth = (constraints.maxWidth - 10) / 2;
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (var i = 0; i < cards.length; i++)
              SizedBox(
                width: i == cards.length - 1
                    ? constraints.maxWidth
                    : halfWidth,
                child: _StatCard(
                  label: cards[i].label,
                  value: cards[i].value,
                  color: cards[i].color,
                  icon: cards[i].icon,
                ),
              ),
          ],
        );
      },
    );
  }

  // ── Day strip ──────────────────────────────────────────────────────────

  Widget _buildStripHeader(
    BuildContext context,
    int presentDays,
    int totalWorkingDays,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Row(
      children: [
        Icon(
          Icons.calendar_month_rounded,
          size: 18,
          color: colorScheme.primary,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            '${_monthName(_selectedMonth)} $_selectedYear',
            style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        Text(
          '$presentDays / $totalWorkingDays days',
          style: textTheme.labelSmall?.copyWith(
            color: colorScheme.onSurface.withValues(alpha: 0.5),
          ),
        ),
      ],
    );
  }

  Widget _buildDateStrip(
    BuildContext context, {
    required Map<String, AttendanceData> recordByDate,
    required List<Map<String, dynamic>> workingDays,
    required DateTime today,
  }) {
    final startDay = _startDay;
    final dayCount = (_lastDayOfMonth - startDay + 1).clamp(0, 31);

    if (dayCount == 0) return const SizedBox.shrink();

    return SizedBox(
      height: 80,
      child: ListView.separated(
        controller: _dateStripController,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: _stripPadding),
        itemCount: dayCount,
        separatorBuilder: (_, _) => const SizedBox(width: _separatorWidth),
        itemBuilder: (context, index) {
          final date = DateTime(_selectedYear, _selectedMonth, startDay + index);
          final key = DateUtils.dateOnly(date).toIso8601String();
          final record = recordByDate[key];
          final isWorkDay = _isWorkingDay(date, workingDays);
          final isPast = !date.isAfter(today);
          final leaveOnDate = _leaveForDate(date);
          final holidayOnDate = _holidayFor(date);

          return AttendanceCalendarCard(
            date: date,
            isSelected: DateUtils.isSameDay(_selectedDate, date),
            isToday: DateUtils.isSameDay(date, today),
            isWorkingDay: isWorkDay,
            presentCount: record != null ? 1 : 0,
            absentCount:
                isWorkDay &&
                    isPast &&
                    record == null &&
                    leaveOnDate == null &&
                    holidayOnDate == null
                ? 1
                : 0,
            isHoliday: holidayOnDate != null,
            isLeave: leaveOnDate != null,
            onTap: () => _onDateSelected(date),
          );
        },
      ),
    );
  }

  // ── Selected date detail ───────────────────────────────────────────────

  Widget _buildSelectedDateDetail(
    BuildContext context, {
    required AttendanceData? record,
    required Leave? leave,
    required String? holidayName,
    required bool isWorkDay,
    required bool isPastOrToday,
    required AttendanceConfiguration? config,
  }) {
    // A holiday overrides absent/leave: no attendance was expected that day.
    if (holidayName != null && record == null) {
      return _holidayCard(context, holidayName);
    }

    if (leave != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _absentCard(context),
          const SizedBox(height: 10),
          _leaveCard(context, leave),
        ],
      );
    }

    if (!isWorkDay) return _weeklyOffCard(context);

    if (record == null) {
      return isPastOrToday ? _absentCard(context) : const SizedBox.shrink();
    }

    final presentCard = _presentCard(context, record, config);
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

  /// Neutral, outlined shell shared by the absent / weekly-off cards.
  Widget _outlinedCard(BuildContext context, {required Widget child}) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: colorScheme.outline.withValues(alpha: 0.6),
          width: 1.5,
        ),
      ),
      child: child,
    );
  }

  Widget _absentCard(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return _outlinedCard(
      context,
      child: Row(
        children: [
          const Icon(Icons.cancel_rounded, color: Colors.red, size: 22),
          const SizedBox(width: 12),
          Text(
            'Absent',
            style: textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: Colors.red,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _prettyDate(_selectedDate),
              style: textTheme.bodySmall?.copyWith(color: Colors.red.shade300),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _weeklyOffCard(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    const grey = Color(0xFF6B7280);
    return _outlinedCard(
      context,
      child: Row(
        children: [
          const Icon(Icons.weekend_rounded, color: grey, size: 22),
          const SizedBox(width: 12),
          Text(
            'Weekly Off',
            style: textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: grey,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _prettyDate(_selectedDate),
              style: textTheme.bodySmall?.copyWith(
                color: grey.withValues(alpha: 0.7),
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _leaveCard(BuildContext context, Leave leave) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    const leaveColor = Color(0xFF3B82F6);

    final fmt = DateFormat('dd MMM yyyy');
    final from = leave.fromDate != null ? fmt.format(leave.fromDate!) : '';
    final upto = leave.uptoDate != null ? fmt.format(leave.uptoDate!) : '';
    final range = from == upto ? from : '$from – $upto';
    final leaveName =
        _leaveNameById[leave.leaveTypeId] ?? leave.leaveTypeId ?? 'Leave';

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: leaveColor.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: leaveColor.withValues(alpha: 0.3),
          width: 1.5,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.event_outlined, color: leaveColor, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  leaveName,
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: leaveColor,
                  ),
                ),
                if (range.isNotEmpty)
                  Text(
                    range,
                    style: textTheme.bodySmall?.copyWith(
                      color: leaveColor.withValues(alpha: 0.7),
                    ),
                  ),
                if (leave.leaveDetails != null &&
                    leave.leaveDetails!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      leave.leaveDetails!,
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.55),
                      ),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Purple card naming the holiday falling on the selected date.
  Widget _holidayCard(BuildContext context, String name) {
    final textTheme = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: kHolidayColor.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: kHolidayColor.withValues(alpha: 0.3),
          width: 1.5,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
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
                  '$name · ${_prettyDate(_selectedDate)}',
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

  Widget _presentCard(
    BuildContext context,
    AttendanceData record,
    AttendanceConfiguration? config,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final checkinEnabled = config?.setCheckinTimeGlobal == true;
    final checkoutEnabled = config?.setCheckoutTimeGlobal == true;

    final checkInTime = record.startsAt != null
        ? TimeOfDay.fromDateTime(IstTime.toIst(record.startsAt!)).format(context)
        : null;
    final checkOutTime = checkoutEnabled && record.endsAt != null
        ? TimeOfDay.fromDateTime(IstTime.toIst(record.endsAt!)).format(context)
        : null;

    final scheduledCheckIn = (checkinEnabled && config != null)
        ? _workingDayTime(
            config.workingDays,
            record.startsAt ?? _selectedDate,
            isFrom: true,
          )
        : null;
    final scheduledCheckOut = (checkoutEnabled && config != null)
        ? _workingDayTime(
            config.workingDays,
            record.endsAt ?? _selectedDate,
            isFrom: false,
          )
        : null;

    String? checkInStatusLabel;
    var checkInLate = false;
    if (record.startsAt != null && checkinEnabled && config != null) {
      final diff = _minutesDiff(
        config.workingDays,
        IstTime.toIst(record.startsAt!),
        isFrom: true,
      );
      if (diff != null) {
        checkInLate = diff > 0;
        checkInStatusLabel = diff > 0
            ? _formatDuration(diff, 'Late')
            : 'On Time';
      }
    }

    String? checkOutStatusLabel;
    if (record.endsAt != null && checkoutEnabled && config != null) {
      final diff = _minutesDiff(
        config.workingDays,
        IstTime.toIst(record.endsAt!),
        isFrom: false,
      );
      if (diff != null && diff < 0) {
        checkOutStatusLabel = _formatDuration(-diff, 'Early out');
      }
    }

    final markedByUser = record.markedById != null
        ? _allUsers.where((u) => u.id == record.markedById).firstOrNull
        : null;
    final markedByName = markedByUser?.name;
    final markedByDesignation = markedByUser?.designationId != null
        ? _designations
              .where((d) => d.id == markedByUser!.designationId)
              .map((d) => d.designationName)
              .firstOrNull
        : null;

    return _outlinedCard(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.check_circle_rounded,
                size: 18,
                color: Colors.green.shade600,
              ),
              const SizedBox(width: 8),
              Text(
                'Present',
                style: textTheme.titleSmall?.copyWith(
                  color: Colors.green.shade700,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _prettyDate(_selectedDate),
                  style: textTheme.bodySmall?.copyWith(
                    color: Colors.green.shade300,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          if (checkinEnabled) ...[
            const SizedBox(height: 12),
            _TimeBlock(
              icon: Icons.login_rounded,
              title: 'Check-In',
              color: Colors.green,
              qrOrCode: record.checkInQrOrCodeOrNone,
              statusLabel: checkInStatusLabel,
              statusColor: checkInLate ? Colors.red : Colors.green,
              scheduledTime: scheduledCheckIn,
              actualTime: checkInTime,
              actualColor: Colors.green.shade700,
              location: record.checkInLocationAddress,
              distance: record.checkinDistanceFromOffice,
            ),
          ],
          if (checkoutEnabled) ...[
            const SizedBox(height: 10),
            _TimeBlock(
              icon: Icons.logout_rounded,
              title: 'Check-Out',
              color: Colors.orange,
              qrOrCode: record.checkOutQrOrCodeOrNone,
              statusLabel: checkOutStatusLabel,
              statusColor: Colors.red,
              scheduledTime: scheduledCheckOut,
              actualTime: checkOutTime,
              actualColor: Colors.orange.shade700,
              location: record.checkOutLocationAddress,
              distance: record.checkoutDistanceFromOffice,
            ),
          ],
          if (!checkinEnabled &&
              record.checkInLocationAddress != null &&
              record.checkInLocationAddress!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _DetailRow(
                icon: Icons.location_on_outlined,
                text: record.checkInLocationAddress!,
              ),
            ),
          if (markedByName != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Icon(
                    Icons.admin_panel_settings_outlined,
                    size: 14,
                    color: Colors.green.shade600,
                  ),
                  Text(
                    'Marked by $markedByName',
                    style: textTheme.bodySmall?.copyWith(
                      color: Colors.green.shade700,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (markedByDesignation != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.purple.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: Colors.purple.withValues(alpha: 0.3),
                        ),
                      ),
                      child: Text(
                        markedByDesignation,
                        style: textTheme.labelSmall?.copyWith(
                          fontSize: 9,
                          color: Colors.purple,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          if (record.officeOrField != null && record.officeOrField!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                record.officeOrField!,
                style: textTheme.labelSmall?.copyWith(
                  color: colorScheme.onSurface.withValues(alpha: 0.5),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Combined snapshot of everything the screen renders from.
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

/// Compact stat tile — icon bubble on the left, value and label stacked.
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
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: colorScheme.outline.withValues(alpha: 0.4),
          width: 1.5,
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.08),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: color, size: 18),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  value,
                  style: textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onSurface,
                    letterSpacing: -0.5,
                  ),
                ),
                Text(
                  label,
                  style: textTheme.labelSmall?.copyWith(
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

/// Check-in / check-out block: header line wraps so long status labels never
/// overflow on a narrow screen.
class _TimeBlock extends StatelessWidget {
  final IconData icon;
  final String title;
  final Color color;
  final String? qrOrCode;
  final String? statusLabel;
  final Color statusColor;
  final String? scheduledTime;
  final String? actualTime;
  final Color actualColor;
  final String? location;
  final double? distance;

  const _TimeBlock({
    required this.icon,
    required this.title,
    required this.color,
    required this.qrOrCode,
    required this.statusLabel,
    required this.statusColor,
    required this.scheduledTime,
    required this.actualTime,
    required this.actualColor,
    required this.location,
    required this.distance,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Icon(icon, size: 16, color: color),
              Text(
                title,
                style: textTheme.labelMedium?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (qrOrCode == 'qr' || qrOrCode == 'code')
                _QrCodeBadge(type: qrOrCode!),
              if (statusLabel != null)
                _StatusBadge(label: statusLabel!, color: statusColor),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (scheduledTime != null)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.schedule_rounded,
                      size: 13,
                      color: colorScheme.onSurface.withValues(alpha: 0.4),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      _fmt24to12(scheduledTime!),
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.5),
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.access_time_rounded,
                    size: 13,
                    color: color.withValues(alpha: 0.8),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    actualTime ?? '—',
                    style: textTheme.bodySmall?.copyWith(
                      color: actualColor,
                      fontWeight: FontWeight.w600,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ],
          ),
          if (location != null && location!.isNotEmpty)
            _DetailRow(icon: Icons.location_on_outlined, text: location!),
          if (distance != null)
            _DetailRow(
              icon: Icons.straighten_rounded,
              text: '${distance!.toStringAsFixed(0)} m away from office',
            ),
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  final IconData icon;
  final String text;

  const _DetailRow({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            icon,
            size: 13,
            color: colorScheme.onSurface.withValues(alpha: 0.5),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              text,
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.5),
                fontSize: 11,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class _QrCodeBadge extends StatelessWidget {
  final String type;

  const _QrCodeBadge({required this.type});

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

class _StatusBadge extends StatelessWidget {
  final String label;
  final Color color;

  const _StatusBadge({required this.label, required this.color});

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

// ── Shared constants & helpers ───────────────────────────────────────────

const List<String> _dayKeys = [
  'monday',
  'tuesday',
  'wednesday',
  'thursday',
  'friday',
  'saturday',
  'sunday',
];

const List<String> _monthNames = [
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

/// Returns the "from" or "to" time string ("HH:mm") configured for the weekday
/// of [date] in the attendance config's working_days JSON.
String? _workingDayTime(
  String workingDaysJson,
  DateTime date, {
  required bool isFrom,
}) {
  try {
    final raw = jsonDecode(workingDaysJson);
    if (raw is! List) return null;
    final dayName = _dayKeys[date.weekday - 1];
    for (final e in raw) {
      if (e is! Map) continue;
      if ((e['day_name'] as String?)?.toLowerCase() == dayName &&
          e['selected'] == true) {
        return e[isFrom ? 'from' : 'to'] as String?;
      }
    }
  } catch (_) {}
  return null;
}

/// Minutes between the actual [time] and the configured from/to time for that
/// weekday. Positive means later than configured, negative means earlier.
int? _minutesDiff(
  String workingDaysJson,
  DateTime time, {
  required bool isFrom,
}) {
  final configured = _workingDayTime(workingDaysJson, time, isFrom: isFrom);
  if (configured == null) return null;
  final parts = configured.split(':');
  if (parts.length < 2) return null;
  final configuredMinutes =
      (int.tryParse(parts[0]) ?? 0) * 60 + (int.tryParse(parts[1]) ?? 0);
  return (time.hour * 60 + time.minute) - configuredMinutes;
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

String _formatDuration(int diffMinutes, String prefix) {
  if (diffMinutes < 60) return '$prefix by $diffMinutes min';
  final hours = diffMinutes ~/ 60;
  final mins = diffMinutes % 60;
  if (mins == 0) return '$prefix by $hours hr';
  return '$prefix by $hours hr $mins min';
}
