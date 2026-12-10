import '../../../../Global/functions/ist_time.dart';
import 'dart:async';
import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:rxdart/rxdart.dart';
import '../../../../services/globals.dart';
import '../../../../services/user_service.dart';
import '../../../../services/designation_service.dart';
import '../../../../services/attendance_service.dart';
import '../../../../services/holiday_service.dart';
import '../../../../database/database.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/toast/toast_service.dart';
import '../Common/attendance_calendar_card.dart';
import '../Common/attendance_configuration.dart' show showAttendanceConfiguration;
import '../Common/employee_list_tile.dart';
import '../../../../Global/Components/current_address_pointer.dart' show showLocationViewer;
import '../../../../Global/functions/user_permission.dart';

class AttendanceWeb extends StatefulWidget {
  const AttendanceWeb({super.key});

  @override
  State<AttendanceWeb> createState() => _AttendanceWebState();
}

class _AttendanceWebState extends State<AttendanceWeb> {
  late DateTime _selectedDate;
  late DateTime _displayedMonth;
  late List<DateTime> _days;
  final ScrollController _scrollController = ScrollController();
  late Stream<_CalendarData> _calendarStream;
  Timer? _dayChangeTimer;
  List<Leave> _firmLeaves = [];
  StreamSubscription? _leavesSub;
  Map<String, String> _leaveNameById = {};
  StreamSubscription? _leaveTypeSub;
  Map<String, String> _holidayNameByDate = {};
  StreamSubscription? _holidaySub;

  static const double _itemWidth = 64;
  static const double _separatorWidth = 10;
  static const double _listPadding = 24;
  static const double _monthLabelWidth = 56;

  // Mixed list: String = month label, DateTime = day card
  late List<Object> _calendarItems;

  @override
  void initState() {
    super.initState();
    final now = DateUtils.dateOnly(DateTime.now());
    _selectedDate = now;
    _displayedMonth = now;
    _generateDays();
    _rebuildCalendarStream();
    _initLeavesStream();
    _initLeaveConfigStream();
    _initHolidayStream();
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _scrollToSelected(animate: false),
    );
    _scheduleNextMidnight();
  }

  void _scheduleNextMidnight() {
    _dayChangeTimer?.cancel();
    final now = DateTime.now();
    final nextMidnight = DateTime(now.year, now.month, now.day + 1);
    final duration = nextMidnight.difference(now);
    _dayChangeTimer = Timer(duration, _onDayChanged);
  }

  void _onDayChanged() {
    final now = DateUtils.dateOnly(DateTime.now());
    setState(() {
      _selectedDate = now;
      _displayedMonth = now;
    });
    _generateDays();
    _rebuildCalendarStream();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _scrollToSelected(animate: false),
    );
    _scheduleNextMidnight();
  }

  void _initLeavesStream() {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;
    final db = AppDatabase.instance;
    _leavesSub = (db.select(db.leaves)
          ..where((t) => t.firmId.equals(firmId))
          ..where((t) => t.rowDeleted.equals(false)))
        .watch()
        .listen((leaves) {
      if (mounted) setState(() => _firmLeaves = leaves);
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

  void _rebuildCalendarStream() {
    _calendarStream = CombineLatestStream.combine4(
      AttendanceService.streamAttendanceRange(
        _days.first,
        _days.last.add(const Duration(days: 1)),
      ),
      UserService.streamUsers(),
      UserService.streamAllUsers(),
      DesignationService.streamDesignations(),
      (a, b, c, d) => _CalendarData(records: a, employees: b, allUsers: c, designations: d),
    ).asBroadcastStream();
  }

  void _generateDays() {
    final now = DateTime.now();
    final firmCreated = Globals.firmDetails?.createdAt;
    final start =
        firmCreated != null &&
            firmCreated.isAfter(DateTime(now.year, now.month - 6, 1))
        ? DateUtils.dateOnly(firmCreated)
        : DateTime(now.year, now.month - 6, 1);
    final end = DateUtils.dateOnly(now);
    _days = [];
    for (var d = start; !d.isAfter(end); d = d.add(const Duration(days: 1))) {
      _days.add(d);
    }
    // Build mixed items list: insert month label before the 1st of each month
    _calendarItems = [];
    int? lastMonth;
    for (final d in _days) {
      if (lastMonth == null || d.month != lastMonth) {
        _calendarItems.add('${_monthName(d.month)} ${d.year}');
        lastMonth = d.month;
      }
      _calendarItems.add(d);
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final viewWidth = _scrollController.position.viewportDimension;
    final centerOffset =
        _scrollController.offset + (viewWidth / 2) - _listPadding;
    final centerIndex = (centerOffset / (_itemWidth + _separatorWidth))
        .floor()
        .clamp(0, _days.length - 1);
    final centerDate = _days[centerIndex];
    if (centerDate.month != _displayedMonth.month ||
        centerDate.year != _displayedMonth.year) {
      setState(
        () => _displayedMonth = DateTime(centerDate.year, centerDate.month),
      );
    }
  }

  void _scrollToSelected({bool animate = true}) {
    if (!_scrollController.hasClients) return;
    // Calculate offset by iterating calendarItems so month labels are counted
    double offset = _listPadding;
    for (final item in _calendarItems) {
      if (item is DateTime && DateUtils.isSameDay(item, _selectedDate)) break;
      final w = item is String ? _monthLabelWidth : _itemWidth;
      offset += w + _separatorWidth;
    }
    final viewWidth = _scrollController.position.viewportDimension;
    final target = (offset - (viewWidth / 2) + (_itemWidth / 2))
        .clamp(0.0, _scrollController.position.maxScrollExtent);
    if (animate) {
      _scrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeInOut,
      );
    } else {
      _scrollController.jumpTo(target);
    }
  }

  @override
  void dispose() {
    _dayChangeTimer?.cancel();
    _leavesSub?.cancel();
    _leaveTypeSub?.cancel();
    _holidaySub?.cancel();
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  bool _isWorkingDay(DateTime date) {
    final raw = DashboardCache.attendanceConfig?.workingDays;
    if (raw == null || raw.isEmpty || raw == '[]') return true;
    List<Map<String, dynamic>> days;
    try {
      days = List<Map<String, dynamic>>.from(
        (jsonDecode(raw) as List).map((e) => Map<String, dynamic>.from(e as Map)),
      );
    } catch (_) {
      return true;
    }
    if (days.isEmpty) return true;
    const dayNames = [
      'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday',
    ];
    final dayData = days.firstWhere(
      (d) => d['day_name'] == dayNames[date.weekday - 1],
      orElse: () => {'selected': true},
    );
    return dayData['selected'] == true;
  }

  String _formatDate(DateTime d) {
    const dayNames = [
      'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday',
    ];
    return '${dayNames[d.weekday - 1]}, ${d.day} ${_monthName(d.month)} ${d.year}';
  }

  String _monthName(int m) => const [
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
  ][m - 1];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final user = Globals.userDetails;
    final isAdmin = user?.admin == true || user?.adminAdvocate == true;
    // Hide the logged-in user from Present/Absent panels and day counts.
    final currentUserId = user?.id;

    // Build a date->set<employeeId> map for approved leaves only (dot in calendar)
    Map<String, Set<String>> leaveByDate = {};
    for (final l in _firmLeaves) {
      if (l.appliedById == null || l.fromDate == null || l.uptoDate == null) continue;
      if (l.status != 'Approved') continue;
      var d = DateUtils.dateOnly(l.fromDate!);
      final end = DateUtils.dateOnly(l.uptoDate!);
      while (!d.isAfter(end)) {
        leaveByDate.putIfAbsent(d.toIso8601String(), () => {}).add(l.appliedById!);
        d = d.add(const Duration(days: 1));
      }
    }

    return StreamBuilder<_CalendarData>(
      stream: _calendarStream,
      builder: (context, snapshot) {
        final records = snapshot.data?.records ?? [];
        final employees = snapshot.data?.employees ?? [];
        final allUsers = snapshot.data?.allUsers ?? [];
        final designations = snapshot.data?.designations ?? [];

        // Group records by date-only key
        Map<String, Set<String>> byDate = {};
        for (final r in records) {
          if (r.date == null || r.employeeId == null) continue;
          final key = DateUtils.dateOnly(r.date!).toIso8601String();
          byDate.putIfAbsent(key, () => {}).add(r.employeeId!);
        }

        // For the selected date
        final selKey = DateUtils.dateOnly(_selectedDate).toIso8601String();
        final presentIds = byDate[selKey] ?? {};
        final presentEmployees = employees
            .where(
              (e) =>
                  presentIds.contains(e.id) &&
                  e.id != currentUserId &&
                  (e.joiningDate == null ||
                      !DateUtils.dateOnly(
                        e.joiningDate!,
                      ).isAfter(_selectedDate)),
            )
            .toList();
        final absentEmployees = employees
            .where(
              (e) =>
                  !presentIds.contains(e.id) &&
                  e.id != currentUserId &&
                  (e.joiningDate == null ||
                      !DateUtils.dateOnly(
                        e.joiningDate!,
                      ).isAfter(_selectedDate)),
            )
            .toList();

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Page title + view toggle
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
                  if (isAdmin) ...[
                    const SizedBox(width: 12),
                    ElevatedButton.icon(
                      onPressed: () => showAttendanceConfiguration(context),
                      icon: Icon(
                        Icons.settings_rounded,
                        size: 18,
                        color: colorScheme.brightness == Brightness.light
                            ? Colors.white
                            : Colors.black,
                      ),
                      label: Text(
                        'Configuration',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: colorScheme.brightness == Brightness.light
                              ? Colors.white
                              : Colors.black,
                        ),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor:
                            colorScheme.brightness == Brightness.light
                            ? Colors.black
                            : Colors.white,
                        foregroundColor:
                            colorScheme.brightness == Brightness.light
                            ? Colors.white
                            : Colors.black,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 14,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 22),
              Container(
                  decoration: BoxDecoration(
                    color: colorScheme.surface,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: colorScheme.outline.withValues(alpha: 0.8),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: colorScheme.shadow.withValues(alpha: 0.04),
                        blurRadius: 20,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 14, 8, 14),
                        child: Row(
                          children: [
                            Icon(
                              Icons.calendar_month_rounded,
                              size: 22,
                              color: colorScheme.primary,
                            ),
                            const SizedBox(width: 10),
                            Text(
                              _formatDate(_selectedDate),
                              style: textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            if (_holidayNameByDate[HolidayService.dateKey(
                                  _selectedDate,
                                )] !=
                                null) ...[
                              const SizedBox(width: 10),
                              _HolidayChip(
                                label: _holidayNameByDate[HolidayService.dateKey(
                                  _selectedDate,
                                )]!,
                              ),
                            ],
                            const Spacer(),
                            _LegendDot(color: Colors.green, label: 'Present'),
                            const SizedBox(width: 12),
                            _LegendDot(color: Colors.red, label: 'Absent'),
                            const SizedBox(width: 12),
                            _LegendDot(color: Color(0xFF3B82F6), label: 'Leave'),
                            const SizedBox(width: 12),
                            _LegendDot(color: kHolidayColor, label: 'Holiday'),
                            const SizedBox(width: 4),
                            IconButton(
                              icon: Icon(
                                Icons.today_rounded,
                                color: colorScheme.primary,
                              ),
                              tooltip: 'Today',
                              onPressed: () {
                                final now = DateUtils.dateOnly(DateTime.now());
                                setState(() {
                                  _selectedDate = now;
                                  _displayedMonth = now;
                                });
                                WidgetsBinding.instance.addPostFrameCallback(
                                  (_) => _scrollToSelected(),
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                      Divider(
                        height: 1,
                        color: colorScheme.outline.withValues(alpha: 0.6),
                      ),
                      const SizedBox(height: 12),
                      ValueListenableBuilder<AttendanceConfiguration?>(
                        valueListenable: DashboardCache.attendanceConfigNotifier,
                        builder: (context, _, a) {
                          return SizedBox(
                            height: 80,
                            child: ListView.separated(
                              controller: _scrollController,
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.symmetric(
                                horizontal: _listPadding,
                              ),
                              itemCount: _calendarItems.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(width: _separatorWidth),
                              itemBuilder: (context, index) {
                                final item = _calendarItems[index];

                                // Month label
                                if (item is String) {
                                  return SizedBox(
                                    width: _monthLabelWidth,
                                    child: Column(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Container(
                                          width: 1,
                                          height: 28,
                                          color: colorScheme.outline.withValues(alpha: 0.5),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          item,
                                          textAlign: TextAlign.center,
                                          style: textTheme.labelSmall?.copyWith(
                                            color: colorScheme.onSurface.withValues(alpha: 0.55),
                                            fontWeight: FontWeight.w600,
                                            fontSize: 10,
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                }

                                final day = item as DateTime;
                                final isSelected = DateUtils.isSameDay(day, _selectedDate);
                                final isToday = DateUtils.isSameDay(day, DateTime.now());
                                final isWorking = _isWorkingDay(day);
                                final dayKey = DateUtils.dateOnly(day).toIso8601String();
                                final dayPresentIds = byDate[dayKey] ?? {};
                                final dayEligibleCount = employees
                                    .where(
                                      (e) =>
                                          e.id != currentUserId &&
                                          (e.joiningDate == null ||
                                              !DateUtils.dateOnly(
                                                e.joiningDate!,
                                              ).isAfter(day)),
                                    )
                                    .length;
                                final p = dayPresentIds.where((id) {
                                  final emp = employees.firstWhere(
                                    (e) => e.id == id,
                                    orElse: () => employees.first,
                                  );
                                  return emp.id != currentUserId &&
                                      (emp.joiningDate == null ||
                                          !DateUtils.dateOnly(
                                            emp.joiningDate!,
                                          ).isAfter(day));
                                }).length;
                                final isHolidayOnDay =
                                    _holidayNameByDate.containsKey(dayKey);
                                final a = (!isWorking || isHolidayOnDay)
                                    ? 0
                                    : dayEligibleCount > 0
                                        ? (dayEligibleCount - p).clamp(0, dayEligibleCount)
                                        : 0;
                                return AttendanceCalendarCard(
                                  date: day,
                                  isSelected: isSelected,
                                  isToday: isToday,
                                  isWorkingDay: isWorking,
                                  presentCount: p,
                                  absentCount: a,
                                  notSubmittedCount: 0,
                                  isHoliday: isHolidayOnDay,
                                  isLeave: (leaveByDate[dayKey] ?? {}).any((id) {
                                    final emp = employees.firstWhere(
                                      (e) => e.id == id,
                                      orElse: () => AppUser(id: '', createdAt: DateTime.now(), hasEnrolementNo: false, terminated: false, adminAdvocate: false, firmCreated: false, userDetailsCreated: false, employeeFirstLogin: false, emailVerifiedForEmp: false, rowDeleted: false),
                                    );
                                    return emp.terminated != true && emp.id.isNotEmpty;
                                  }),
                                  onTap: () {
                                    setState(() => _selectedDate = day);
                                    _scrollToSelected();
                                  },
                                );
                              },
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 12),
                    ],
                  ),
                ),

              const SizedBox(height: 16),
              Expanded(
                  child: ValueListenableBuilder<AttendanceConfiguration?>(
                    valueListenable: DashboardCache.attendanceConfigNotifier,
                    builder: (context, config, _) {
                      return StreamBuilder<({Set<String> create, Set<String> update, Set<String> delete})>(
                        stream: watchActionPermissions(),
                        builder: (context, permSnapshot) {
                          final canUpdate = permSnapshot.data?.update.contains('attendance') ?? false;
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 16,
                            children: [
                              Expanded(
                                child: _EmployeePanel(
                                  title: 'Present',
                                  count: presentEmployees.length,
                                  color: Colors.green,
                                  icon: Icons.check_circle_rounded,
                                  employees: presentEmployees,
                                  allEmployees: allUsers,
                                  attendanceRecords: records,
                                  selectedDate: _selectedDate,
                                  designations: designations,
                                  firmLeaves: _firmLeaves,
                                  leaveNameById: _leaveNameById,
                                  onMarkAbsent: canUpdate ? (emp) async {
                                    if (!Globals.checkInternetWithToast()) return;
                                    final record = records
                                        .where(
                                          (r) =>
                                              r.employeeId == emp.id &&
                                              r.date != null &&
                                              DateUtils.isSameDay(
                                                r.date!,
                                                _selectedDate,
                                              ),
                                        )
                                        .firstOrNull;
                                    if (record == null) return;
                                    await ConfirmationDialog.show(
                                      context: context,
                                      title: 'Mark as Absent',
                                      message:
                                          'Are you sure you want to mark ${emp.name ?? "this employee"} as absent? This will remove their attendance record for this date.',
                                      confirmText: 'Yes, Mark Absent',
                                      icon: Icons.cancel_rounded,
                                      isDestructive: true,
                                      onConfirm: () async {
                                        if (!Globals.checkInternetWithToast()) return;
                                        await AttendanceService.markAbsent(
                                          attendanceId: record.id,
                                        );
                                        ToastService.show(
                                          '${emp.name ?? "Employee"} marked as absent',
                                          type: ToastType.success,
                                        );
                                      },
                                    );
                                  } : null,
                                ),
                              ),
                              Expanded(
                                child: _EmployeePanel(
                                  title: 'Absent',
                                  count: absentEmployees.length,
                                  color: Colors.red,
                                  icon: Icons.cancel_rounded,
                                  employees: absentEmployees,
                                  allEmployees: allUsers,
                                  attendanceRecords: const [],
                                  selectedDate: _selectedDate,
                                  designations: designations,
                                  firmLeaves: _firmLeaves,
                                  leaveNameById: _leaveNameById,
                                  onMarkPresent: canUpdate ? (emp) async {
                                    if (!Globals.checkInternetWithToast()) return;
                                    final isUserAndSelfService =
                                        emp.isUser == true &&
                                        config?.selfServiceAttendance == true;
                                    final message = isUserAndSelfService
                                        ? '${emp.name ?? "This user"} is a User and Self Attendance is enabled. Are you sure you want to mark attendance on their behalf?'
                                        : 'Are you sure you want to mark ${emp.name ?? "this employee"} as present?';
                                    await ConfirmationDialog.show(
                                      context: context,
                                      title: 'Mark as Present',
                                      message: message,
                                      confirmText: 'Yes, Mark Present',
                                      icon: Icons.check_circle_outline_rounded,
                                      onConfirm: () async {
                                        if (!Globals.checkInternetWithToast()) return;
                                        await AttendanceService.markPresent(
                                          employeeId: emp.id,
                                          date: _selectedDate,
                                        );
                                        ToastService.show(
                                          '${emp.name ?? "Employee"} marked as present',
                                          type: ToastType.success,
                                        );
                                      },
                                    );
                                  } : null,
                                ),
                              ),
                            ],
                          );
                        },
                      );
                    },
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _CalendarData {
  final List<AttendanceData> records;
  final List<AppUser> employees;
  final List<AppUser> allUsers;
  final List<DesignationData> designations;
  _CalendarData({
    required this.records,
    required this.employees,
    required this.allUsers,
    required this.designations,
  });
}

class _EmployeePanel extends StatelessWidget {
  final String title;
  final int count;
  final Color color;
  final IconData icon;
  final List<AppUser> employees;
  final List<AppUser> allEmployees;
  final List<AttendanceData> attendanceRecords;
  final DateTime selectedDate;
  final void Function(AppUser employee)? onMarkPresent;
  final void Function(AppUser employee)? onMarkAbsent;
  final List<DesignationData> designations;
  final List<Leave> firmLeaves;
  final Map<String, String> leaveNameById;

  const _EmployeePanel({
    required this.title,
    required this.count,
    required this.color,
    required this.icon,
    required this.employees,
    required this.attendanceRecords,
    required this.selectedDate,
    this.onMarkPresent,
    this.onMarkAbsent,
    this.designations = const [],
    this.allEmployees = const [],
    this.firmLeaves = const [],
    this.leaveNameById = const {},
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.8)),
        boxShadow: [
          BoxShadow(
            color: colorScheme.shadow.withValues(alpha: 0.04),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Row(
              spacing: 10,
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon, color: color, size: 18),
                ),
                Text(
                  title,
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '$count',
                    style: textTheme.labelMedium?.copyWith(
                      color: color,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: colorScheme.outline.withValues(alpha: 0.6)),
          Expanded(
            child: employees.isEmpty
                ? Center(
                    child: Text(
                      'No employees',
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.4),
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: employees.length,
                    itemBuilder: (context, index) {
                      final emp = employees[index];
                      final initials = (emp.name ?? 'NN')
                          .split(' ')
                          .map((w) => w.isNotEmpty ? w[0] : '')
                          .take(2)
                          .join()
                          .toUpperCase();
                      // Find the attendance record for this employee on selectedDate
                      final record = attendanceRecords
                          .where(
                            (r) =>
                                r.employeeId == emp.id &&
                                r.date != null &&
                                DateUtils.isSameDay(r.date!, selectedDate),
                          )
                          .firstOrNull;
                      final config = DashboardCache.attendanceConfig;
                      final checkinEnabled =
                          config?.setCheckinTimeGlobal == true;
                      final checkoutEnabled =
                          config?.setCheckoutTimeGlobal == true;

                      final markedByUser = record?.markedById != null
                          ? allEmployees.where((u) => u.id == record!.markedById).firstOrNull
                          : null;
                      final markedByName = markedByUser?.name;
                      final markedByDesignation = markedByUser?.designationId != null
                          ? designations.where((d) => d.id == markedByUser!.designationId).map((d) => d.designationName).firstOrNull
                          : null;

                      // Find approved or pending leave for this employee on selectedDate
                      final empLeave = firmLeaves.where((l) {
                        final s = l.status ?? '';
                        return (s == 'Approved' || s == 'Pending') &&
                          l.appliedById == emp.id &&
                          l.fromDate != null &&
                          l.uptoDate != null &&
                          !DateUtils.dateOnly(selectedDate).isBefore(DateUtils.dateOnly(l.fromDate!)) &&
                          !DateUtils.dateOnly(selectedDate).isAfter(DateUtils.dateOnly(l.uptoDate!));
                      }).firstOrNull;

                      if (checkinEnabled) {
                        final checkInTime = record?.startsAt != null
                            ? TimeOfDay.fromDateTime(
                                IstTime.toIst(record!.startsAt!),
                              ).format(context)
                            : null;
                        final checkOutTime = checkoutEnabled && record?.endsAt != null
                            ? TimeOfDay.fromDateTime(
                                IstTime.toIst(record!.endsAt!),
                              ).format(context)
                            : null;
                        String? checkInStatus;
                        String? checkInStatusLabel;
                        if (record?.startsAt != null && config != null && config.setCheckinTimeGlobal) {
                          final configuredTime = _workingDayTime(config.workingDays, IstTime.toIst(record!.startsAt!), isFrom: true);
                          if (configuredTime != null) {
                            final parts = configuredTime.split(':');
                            if (parts.length >= 2) {
                              final configured = int.parse(parts[0]) * 60 + int.parse(parts[1]);
                              final actual = IstTime.toIst(record.startsAt!).hour * 60 + IstTime.toIst(record.startsAt!).minute;
                              final diff = actual - configured;
                              if (diff > 0) {
                                checkInStatus = 'late';
                                checkInStatusLabel = _formatDuration(diff, 'Late');
                              }
                            }
                          }
                        }
                        String? checkOutStatus;
                        String? checkOutStatusLabel;
                        if (record?.endsAt != null && config != null && config.setCheckoutTimeGlobal) {
                          final configuredTime = _workingDayTime(config.workingDays, IstTime.toIst(record!.endsAt!), isFrom: false);
                          if (configuredTime != null) {
                            final parts = configuredTime.split(':');
                            if (parts.length >= 2) {
                              final configured = int.parse(parts[0]) * 60 + int.parse(parts[1]);
                              final actual = IstTime.toIst(record.endsAt!).hour * 60 + IstTime.toIst(record.endsAt!).minute;
                              final diff = configured - actual;
                              if (diff > 0) {
                                checkOutStatus = 'early';
                                checkOutStatusLabel = _formatDuration(diff, 'Early');
                              }
                            }
                          }
                        }
                        final checkInDist =
                            record?.checkinDistanceFromOffice != null
                            ? '${record!.checkinDistanceFromOffice!.toStringAsFixed(0)} m away from office'
                            : null;
                        final checkOutDist = checkoutEnabled && record?.checkoutDistanceFromOffice != null
                            ? '${record!.checkoutDistanceFromOffice!.toStringAsFixed(0)} m away from office'
                            : null;
                        return EmployeeListTile(
                          name: emp.name ?? '',
                          role: emp.email ?? '',
                          initials: initials,
                          imageUrl: emp.userImage,
                          markedByName: markedByName,
                          markedByDesignation: markedByDesignation,
                          onPresent: onMarkPresent != null
                              ? () => onMarkPresent!(emp)
                              : null,
                          onAbsent: onMarkAbsent != null
                              ? () => onMarkAbsent!(emp)
                              : null,
                          designation: emp.designationId != null
                              ? designations
                                    .where((d) => d.id == emp.designationId)
                                    .map((d) => d.designationName ?? '')
                                    .firstOrNull
                              : null,
                          userTag: emp.isUser == true
                              ? 'User'
                              : (emp.admin == true ? 'Admin' : null),
                          checkInTime: checkInTime,
                          checkInStatus: checkInStatus,
                          checkInStatusLabel: checkInStatusLabel,
                          checkInLocation: record?.checkInLocationAddress,
                          checkInDistance: checkInDist,
                          checkInQrOrCode: record?.checkInQrOrCodeOrNone,
                          onViewCheckInLocation: record != null && record.checkInLatitude != null && record.checkInLongitude != null
                              ? () => showLocationViewer(context, latitude: record.checkInLatitude!, longitude: record.checkInLongitude!)
                              : null,
                          checkOutTime: checkOutTime,
                          checkOutStatus: checkOutStatus,
                          checkOutStatusLabel: checkOutStatusLabel,
                          checkOutLocation: checkoutEnabled ? record?.checkOutLocationAddress : null,
                          checkOutDistance: checkOutDist,
                          checkOutQrOrCode: checkoutEnabled ? record?.checkOutQrOrCodeOrNone : null,
                          onViewCheckOutLocation: checkoutEnabled && record != null && record.checkOutLatitude != null && record.checkOutLongitude != null
                              ? () => showLocationViewer(context, latitude: record.checkOutLatitude!, longitude: record.checkOutLongitude!)
                              : null,
                          officeOrField: record?.officeOrField,
                          leaveStatus: empLeave != null
                              ? (empLeave.status == 'Approved' ? LeaveStatus.approved : LeaveStatus.pending)
                              : null,
                          leaveTypeName: empLeave != null ? (leaveNameById[empLeave.leaveTypeId] ?? empLeave.leaveTypeId) : null,
                          leaveDetails: empLeave?.leaveDetails,
                          leaveFromDate: empLeave?.fromDate,
                          leaveUptoDate: empLeave?.uptoDate,
                        );
                      } else {
                        final submissionTime = record?.startsAt != null
                            ? TimeOfDay.fromDateTime(
                                IstTime.toIst(record!.startsAt!),
                              ).format(context)
                            : null;
                        return EmployeeListTile(
                          name: emp.name ?? '',
                          role: emp.email ?? '',
                          initials: initials,
                          imageUrl: emp.userImage,
                          reportLocation: record?.checkInLocationAddress,
                          markedByName: markedByName,
                          markedByDesignation: markedByDesignation,
                          submissionTime: submissionTime,
                          onPresent: onMarkPresent != null
                              ? () => onMarkPresent!(emp)
                              : null,
                          onAbsent: onMarkAbsent != null
                              ? () => onMarkAbsent!(emp)
                              : null,
                          designation: emp.designationId != null
                              ? designations
                                    .where((d) => d.id == emp.designationId)
                                    .map((d) => d.designationName ?? '')
                                    .firstOrNull
                              : null,
                          userTag: emp.isUser == true
                              ? 'User'
                              : (emp.admin == true ? 'Admin' : null),
                          officeOrField: record?.officeOrField,
                          leaveStatus: empLeave != null
                              ? (empLeave.status == 'Approved' ? LeaveStatus.approved : LeaveStatus.pending)
                              : null,
                          leaveTypeName: empLeave != null ? (leaveNameById[empLeave.leaveTypeId] ?? empLeave.leaveTypeId) : null,
                          leaveDetails: empLeave?.leaveDetails,
                          leaveFromDate: empLeave?.fromDate,
                          leaveUptoDate: empLeave?.uptoDate,
                        );
                      }
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// Purple pill naming the holiday on the selected date.
class _HolidayChip extends StatelessWidget {
  final String label;
  const _HolidayChip({required this.label});

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: kHolidayColor.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: kHolidayColor.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          const Icon(Icons.celebration_outlined, size: 14, color: kHolidayColor),
          Text(
            label,
            style: textTheme.labelMedium?.copyWith(
              color: kHolidayColor,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  final Color color;
  final String label;
  const _LegendDot({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 5,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: Theme.of(
              context,
            ).colorScheme.onSurface.withValues(alpha: 0.6),
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

/// Returns the "from" or "to" time string ("HH:mm") for the weekday of [date]
/// from the working_days JSON stored in attendance config.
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

