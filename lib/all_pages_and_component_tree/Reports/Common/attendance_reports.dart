import 'dart:async';
import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:rxdart/rxdart.dart';

import '../../../../Global/widgets/file_viewer.dart' show storageImageProvider;
import '../../../../services/globals.dart';
import '../../../../services/user_service.dart';
import '../../../../services/designation_service.dart';
import '../../../../services/attendance_service.dart';
import '../../../services/holiday_service.dart';
import '../../People/Attendance/Common/attendance_calendar_card.dart'
    show kHolidayColor;
import '../../../../database/database.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/Components/current_address_pointer.dart'
    show showLocationViewer;
import '../../../../Global/Components/section_card.dart';
import '../Function/generate_attendance_report_pdf.dart';
import '../Function/hr_reports_excel.dart';
import '../Function/report_excel.dart';
import '../../../../Global/functions/email_recipient_memory.dart';
import 'report_email_button.dart';
import 'report_excel_button.dart';
import 'report_live.dart';

class AttendanceReport extends StatefulWidget {
  const AttendanceReport({super.key});

  @override
  State<AttendanceReport> createState() => _AttendanceReportState();
}

class _AttendanceReportState extends State<AttendanceReport>
    with LiveFirmReport<AttendanceReport> {
  late Stream<_Data> _stream;

  // The selected employee's attendance stream, created once per employee
  // instead of on every rebuild.
  String? _attStreamFor;
  Stream<List<AttendanceData>>? _attStream;
  final TextEditingController _searchController = TextEditingController();

  AppUser? _selectedEmp;
  late int _selectedYear;
  late int _selectedMonth;

  Map<String, String> _holidayNameByDate = {};
  StreamSubscription? _holidaySub;
  List<Leave> _firmLeaves = [];
  StreamSubscription? _leavesSub;
  Map<String, String> _leaveNameById = {};
  StreamSubscription? _leaveTypeSub;

  @override
  void initState() {
    super.initState();
    _resetToCurrent();
    attachLiveFirm();
    // Working days come from the attendance configuration, which the app keeps
    // in a notifier — follow it so a change shows up immediately.
    DashboardCache.attendanceConfigNotifier.addListener(_onConfigChanged);
    _stream = _buildUsersStream();
    _initHolidayStream();
    _initLeaveStreams();
  }

  Stream<_Data> _buildUsersStream() => CombineLatestStream.combine3(
    UserService.streamUsers(),
    UserService.streamAllUsers(),
    DesignationService.streamDesignations(),
    (a, b, c) => _Data(
      employees: a.where((u) => !u.rowDeleted).toList(),
      allUsers: b,
      designations: c.where((d) => !d.rowDeleted).toList(),
    ),
  );

  void _onConfigChanged() {
    if (mounted) setState(() {});
  }

  @override
  void restartStreams() {
    _firmLeaves = [];
    _leaveNameById = {};
    _selectedEmp = null;
    _attStreamFor = null;
    _stream = _buildUsersStream();
    _initHolidayStream();
    _initLeaveStreams();
  }

  @override
  void dispose() {
    detachLiveFirm();
    DashboardCache.attendanceConfigNotifier.removeListener(_onConfigChanged);
    _searchController.dispose();
    _holidaySub?.cancel();
    _leavesSub?.cancel();
    _leaveTypeSub?.cancel();
    super.dispose();
  }

  void _initHolidayStream() {
    _holidaySub?.cancel();
    _holidaySub = HolidayService.streamHolidayNamesByDate().listen((map) {
      if (mounted) setState(() => _holidayNameByDate = map);
    });
  }

  void _initLeaveStreams() {
    _leavesSub?.cancel();
    _leaveTypeSub?.cancel();
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;
    final db = AppDatabase.instance;
    _leavesSub =
        (db.select(db.leaves)
              ..where((t) => t.firmId.equals(firmId))
              ..where((t) => t.rowDeleted.equals(false)))
            .watch()
            .listen((rows) {
              if (mounted) setState(() => _firmLeaves = rows);
            });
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

  Stream<List<AttendanceData>> _attendanceStreamFor(String employeeId) {
    if (_attStreamFor != employeeId || _attStream == null) {
      _attStreamFor = employeeId;
      _attStream = AttendanceService.streamEmployeeAttendance(employeeId);
    }
    return _attStream!;
  }

  /// Holiday name for [date], or null when it is an ordinary day.
  String? _holidayFor(DateTime date) =>
      _holidayNameByDate[HolidayService.dateKey(date)];

  /// Approved leave of [empId] covering [date], if any.
  Leave? _leaveFor(DateTime date, String empId) {
    final d = DateUtils.dateOnly(date);
    for (final l in _firmLeaves) {
      if (l.appliedById != empId) continue;
      if (l.status != 'Approved') continue;
      if (l.fromDate == null || l.uptoDate == null) continue;
      if (!d.isBefore(DateUtils.dateOnly(l.fromDate!)) &&
          !d.isAfter(DateUtils.dateOnly(l.uptoDate!))) {
        return l;
      }
    }
    return null;
  }

  void _resetToCurrent() {
    final now = DateTime.now();
    _selectedYear = now.year;
    _selectedMonth = now.month;
  }

  String _monthName(int month) {
    const months = [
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
    return months[month - 1];
  }

  List<AttendanceReportEntry> _buildReportEntries({
    required DateTime monthStart,
    required DateTime monthLastDay,
    required DateTime today,
    required String employeeId,
    required Map<String, AttendanceData> recordByDate,
    required bool Function(DateTime) isWorkingDay,
  }) {
    final entries = <AttendanceReportEntry>[];
    for (
      var date = monthStart;
      !date.isAfter(monthLastDay);
      date = date.add(const Duration(days: 1))
    ) {
      final record = recordByDate[DateUtils.dateOnly(date).toIso8601String()];
      final holidayName = _holidayFor(date);
      final leave = _leaveFor(date, employeeId);
      String status;
      String? remark;
      String? checkIn;
      String? checkOut;

      if (!isWorkingDay(date)) {
        status = 'Weekly Off';
      } else if (record != null) {
        status = 'Present';
        checkIn = record.startsAt != null
            ? TimeOfDay.fromDateTime(record.startsAt!).format(context)
            : null;
        checkOut = record.endsAt != null
            ? TimeOfDay.fromDateTime(record.endsAt!).format(context)
            : null;
      } else if (holidayName != null) {
        status = 'Holiday';
        remark = holidayName;
      } else if (leave != null) {
        status = 'Leave';
        remark = _leaveNameById[leave.leaveTypeId] ?? 'Leave';
      } else if (!date.isAfter(today)) {
        status = 'Absent';
      } else {
        status = 'Scheduled';
      }

      entries.add(
        AttendanceReportEntry(
          date: date,
          status: status,
          checkIn: checkIn,
          checkOut: checkOut,
          remark: remark,
        ),
      );
    }
    return entries;
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final now = DateTime.now();

    return StreamBuilder<_Data>(
      stream: _stream,
      builder: (context, snapshot) {
        final employees = snapshot.data?.employees ?? [];
        final allUsers = snapshot.data?.allUsers ?? [];
        final designations = snapshot.data?.designations ?? [];

        final filtered = employees
            .where(
              (u) =>
                  !u.terminated &&
                  u.firmId == Globals.firmDetails?.id &&
                  Globals.firmDetails != null,
            )
            .toList();
        _selectedEmp =
            filtered.where((e) => e.id == _selectedEmp?.id).firstOrNull ??
            filtered.firstOrNull;

        final monthStart = DateTime(_selectedYear, _selectedMonth, 1);
        final monthEnd = DateTime(_selectedYear, _selectedMonth + 1, 1);
        final today = DateUtils.dateOnly(now);

        return SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_selectedEmp != null)
                StreamBuilder<List<AttendanceData>>(
                  key: ValueKey(_selectedEmp!.id),
                  stream: _attendanceStreamFor(_selectedEmp!.id),
                  builder: (context, attSnapshot) {
                    if (!attSnapshot.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    final records = attSnapshot.data ?? [];
                    final monthRecords = records
                        .where(
                          (r) =>
                              r.date != null &&
                              !r.date!.isBefore(monthStart) &&
                              r.date!.isBefore(monthEnd),
                        )
                        .toList();
                    final presentDays = monthRecords.length;
                    final workingDaysConfig =
                        DashboardCache.attendanceConfig?.workingDays;
                    List<Map<String, dynamic>> workingDaysList = [];
                    if (workingDaysConfig != null &&
                        workingDaysConfig.isNotEmpty &&
                        workingDaysConfig != '[]') {
                      try {
                        workingDaysList = List<Map<String, dynamic>>.from(
                          (jsonDecode(workingDaysConfig) as List).map(
                            (e) => Map<String, dynamic>.from(e as Map),
                          ),
                        );
                      } catch (_) {}
                    }
                    const dayNames = [
                      'monday',
                      'tuesday',
                      'wednesday',
                      'thursday',
                      'friday',
                      'saturday',
                      'sunday',
                    ];
                    bool isWorkingDay(DateTime date) {
                      if (workingDaysList.isEmpty) return true;
                      final dayData = workingDaysList.firstWhere(
                        (d) => d['day_name'] == dayNames[date.weekday - 1],
                        orElse: () => {'selected': true},
                      );
                      return dayData['selected'] == true;
                    }

                    // "Working Days" covers the whole month (not just the days
                    // elapsed so far): total days in the month − weekly off days
                    // (from attendance_configuration.working_days) − holidays.
                    // Approved leaves do not reduce working days; they are shown
                    // separately in the Leave stat card.
                    final monthLastDay = monthEnd.subtract(
                      const Duration(days: 1),
                    );
                    final isCurrentMonth =
                        !today.isBefore(monthStart) && today.isBefore(monthEnd);
                    final empId = _selectedEmp!.id;
                    int scheduledDays = 0;
                    int holidayDays = 0;
                    int leaveDays = 0;
                    int elapsedWork = 0;
                    int elapsedHolidays = 0;
                    for (
                      var d = monthStart;
                      !d.isAfter(monthLastDay);
                      d = d.add(const Duration(days: 1))
                    ) {
                      if (!isWorkingDay(d)) continue;
                      scheduledDays++;
                      final isHoliday = _holidayFor(d) != null;
                      if (isHoliday) holidayDays++;
                      // Future days of the current month only count towards the
                      // month's total working days; Present/Absent/Leave use the
                      // elapsed days.
                      if (isCurrentMonth && d.isAfter(today)) continue;
                      elapsedWork++;
                      if (isHoliday) {
                        elapsedHolidays++;
                      } else if (_leaveFor(d, empId) != null) {
                        leaveDays++;
                      }
                    }
                    final totalWorkingDays = (scheduledDays - holidayDays)
                        .clamp(0, scheduledDays);
                    final absentDays =
                        (elapsedWork -
                                elapsedHolidays -
                                leaveDays -
                                presentDays)
                            .clamp(0, elapsedWork);

                    final recordByDate = {
                      for (final r in monthRecords)
                        if (r.date != null)
                          DateUtils.dateOnly(r.date!).toIso8601String(): r,
                    };
                    final emp = _selectedEmp!;
                    final dsg = designations
                        .where((d) => d.id == emp.designationId)
                        .firstOrNull;
                    final periodLabel =
                        '${_monthName(_selectedMonth)} $_selectedYear';
                    final entries = _buildReportEntries(
                      monthStart: monthStart,
                      monthLastDay: monthLastDay,
                      today: today,
                      employeeId: emp.id,
                      recordByDate: recordByDate,
                      isWorkingDay: isWorkingDay,
                    );
                    final summary = AttendanceReportSummary(
                      present: presentDays,
                      absent: absentDays,
                      leave: leaveDays,
                      holiday: holidayDays,
                      weeklyOff: entries
                          .where((entry) => entry.status == 'Weekly Off')
                          .length,
                      workingDays: totalWorkingDays,
                    );

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // All dropdowns in one row
                        Row(
                          spacing: 16,
                          children: [
                            Expanded(
                              flex: 2,
                              child: CustomDropdown<AppUser>(
                                value: _selectedEmp,
                                hintText: 'Select Employee',
                                items: filtered.map((emp) {
                                  final dsg = designations
                                      .where((d) => d.id == emp.designationId)
                                      .firstOrNull;
                                  return DropdownMenuItem(
                                    value: emp,
                                    child: Row(
                                      spacing: 10,
                                      children: [
                                        CircleAvatar(
                                          radius: 14,
                                          backgroundColor: colorScheme.primary
                                              .withValues(alpha: 0.1),
                                          backgroundImage:
                                              emp.userImage != null &&
                                                  emp.userImage!.isNotEmpty
                                              ? storageImageProvider(
                                                  emp.userImage!,
                                                )
                                              : null,
                                          child:
                                              emp.userImage == null ||
                                                  emp.userImage!.isEmpty
                                              ? Icon(
                                                  CupertinoIcons.person_fill,
                                                  size: 14,
                                                  color: colorScheme.primary,
                                                )
                                              : null,
                                        ),
                                        Expanded(
                                          child: Text(
                                            emp.name ?? 'No Name',
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        if (dsg != null &&
                                            dsg.designationName != null)
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: Colors.purple.withValues(
                                                alpha: 0.1,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                              border: Border.all(
                                                color: Colors.purple.withValues(
                                                  alpha: 0.3,
                                                ),
                                              ),
                                            ),
                                            child: Text(
                                              dsg.designationName!,
                                              style: const TextStyle(
                                                fontSize: 10,
                                                color: Colors.purple,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  );
                                }).toList(),
                                selectedItemBuilder: (value) {
                                  final emp = value;
                                  if (emp == null) {
                                    return const Text('Select Employee');
                                  }
                                  return Row(
                                    spacing: 10,
                                    children: [
                                      CircleAvatar(
                                        radius: 14,
                                        backgroundColor: colorScheme.primary
                                            .withValues(alpha: 0.1),
                                        backgroundImage:
                                            emp.userImage != null &&
                                                emp.userImage!.isNotEmpty
                                            ? storageImageProvider(
                                                emp.userImage!,
                                              )
                                            : null,
                                        child:
                                            emp.userImage == null ||
                                                emp.userImage!.isEmpty
                                            ? Icon(
                                                CupertinoIcons.person_fill,
                                                size: 14,
                                                color: colorScheme.primary,
                                              )
                                            : null,
                                      ),
                                      Expanded(
                                        child: Text(
                                          emp.name ?? 'No Name',
                                          style: textTheme.bodyMedium?.copyWith(
                                            fontWeight: FontWeight.w500,
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
                                  );
                                },
                                searchTextBuilder: (item) =>
                                    item.value?.name ?? '',
                                showSearch: true,
                                searchHintText: 'Search employees...',
                                onChanged: (v) {
                                  setState(() {
                                    _selectedEmp = v;
                                    _resetToCurrent();
                                  });
                                },
                              ),
                            ),
                            Expanded(
                              child: CustomDropdown<int>(
                                value: _selectedYear,
                                hintText: 'Year',
                                items: () {
                                  final joinYear =
                                      _selectedEmp!.joiningDate?.year ??
                                      now.year;
                                  return List.generate(
                                    now.year - joinYear + 1,
                                    (i) => DropdownMenuItem(
                                      value: joinYear + i,
                                      child: Text('${joinYear + i}'),
                                    ),
                                  );
                                }(),
                                onChanged: (v) {
                                  if (v != null) {
                                    setState(() => _selectedYear = v);
                                  }
                                },
                              ),
                            ),
                            Expanded(
                              child: CustomDropdown<int>(
                                value: _selectedMonth,
                                hintText: 'Month',
                                items: () {
                                  final joinMonth =
                                      _selectedEmp!.joiningDate?.month ?? 1;
                                  final isJoinYear =
                                      _selectedYear ==
                                      _selectedEmp!.joiningDate?.year;
                                  final isCurrentYear =
                                      _selectedYear == now.year;
                                  final startMonth = isJoinYear ? joinMonth : 1;
                                  final endMonth = isCurrentYear
                                      ? now.month
                                      : 12;
                                  return List.generate(
                                    endMonth - startMonth + 1,
                                    (i) => DropdownMenuItem(
                                      value: startMonth + i,
                                      child: Text(_monthName(startMonth + i)),
                                    ),
                                  );
                                }(),
                                onChanged: (v) {
                                  if (v != null) {
                                    setState(() => _selectedMonth = v);
                                  }
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 20),

                        // Stats Row
                        Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          children: [
                            _EmpStatCard(
                              label: 'Present',
                              value: '$presentDays',
                              color: const Color(0xFF10B981),
                              icon: Icons.check_circle_rounded,
                            ),
                            _EmpStatCard(
                              label: 'Absent',
                              value: '$absentDays',
                              color: const Color(0xFFEF4444),
                              icon: Icons.cancel_rounded,
                            ),
                            _EmpStatCard(
                              label: 'Leave',
                              value: '$leaveDays',
                              color: const Color(0xFF3B82F6),
                              icon: Icons.event_outlined,
                            ),
                            _EmpStatCard(
                              label: 'Holiday',
                              value: '$holidayDays',
                              color: kHolidayColor,
                              icon: Icons.celebration_outlined,
                            ),
                            _EmpStatCard(
                              label: 'Working Days',
                              value: '$totalWorkingDays',
                              color: colorScheme.primary,
                              icon: Icons.calendar_today_rounded,
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),

                        // Calendar Card
                        SectionCard(
                          title: '${_monthName(_selectedMonth)} $_selectedYear',
                          icon: Icons.calendar_month_rounded,
                          headerActions: [
                            SectionCardActionButton(
                              icon: Icons.picture_as_pdf_rounded,
                              tooltip: 'Export PDF',
                              onPressed: () {
                                openAttendanceReportPdf(
                                  context: context,
                                  employeeName: emp.name ?? 'Unknown',
                                  designationName: dsg?.designationName,
                                  employeeCode: emp.employeeId,
                                  periodLabel: periodLabel,
                                  summary: summary,
                                  entries: entries,
                                  // Match the on-screen stat cards.
                                  colors: AttendanceReportColors(
                                    present: const Color(0xFF10B981),
                                    absent: const Color(0xFFEF4444),
                                    leave: const Color(0xFF3B82F6),
                                    holiday: kHolidayColor,
                                    weeklyOff: colorScheme.onSurface.withValues(
                                      alpha: 0.5,
                                    ),
                                    workingDays: colorScheme.primary,
                                  ),
                                );
                              },
                              color: Colors.red,
                            ),
                            const SizedBox(width: 8),
                            ReportExcelButton(
                              fileName: reportExcelFileName(
                                'Attendance Report',
                                subject: emp.name ?? 'Unknown',
                                period: periodLabel,
                              ),
                              buildBytes: () => buildAttendanceReportXlsx(
                                firmName: Globals.firmDetails?.firmName ?? '',
                                employeeName: emp.name ?? 'Unknown',
                                employeeCode: emp.employeeId,
                                designationName: dsg?.designationName,
                                periodLabel: periodLabel,
                                summary: summary,
                                entries: entries,
                              ),
                            ),
                            const SizedBox(width: 8),
                            ReportEmailButton(
                              reportTitle: 'Attendance Report',
                              periodLabel: periodLabel,
                              rememberScope: EmailRecipientMemory.employeeScope(
                                emp.id,
                              ),
                              defaultEmail: emp.email,
                              recipientName: emp.name,
                              pdfFileName:
                                  'Attendance Report - ${emp.name ?? 'Unknown'}',
                              buildPdf: () async => generateAttendanceReportPdf(
                                employeeName: emp.name ?? 'Unknown',
                                designationName: dsg?.designationName,
                                employeeCode: emp.employeeId,
                                periodLabel: periodLabel,
                                summary: summary,
                                entries: entries,
                                colors: AttendanceReportColors(
                                  present: const Color(0xFF10B981),
                                  absent: const Color(0xFFEF4444),
                                  leave: const Color(0xFF3B82F6),
                                  holiday: kHolidayColor,
                                  weeklyOff: colorScheme.onSurface.withValues(
                                    alpha: 0.5,
                                  ),
                                  workingDays: colorScheme.primary,
                                ),
                                firmDetails: await loadReportFirmRecord(),
                              ),
                              excelFileName: reportExcelFileName(
                                'Attendance Report',
                                subject: emp.name ?? 'Unknown',
                                period: periodLabel,
                              ),
                              buildExcel: () => buildAttendanceReportXlsx(
                                firmName: Globals.firmDetails?.firmName ?? '',
                                employeeName: emp.name ?? 'Unknown',
                                employeeCode: emp.employeeId,
                                designationName: dsg?.designationName,
                                periodLabel: periodLabel,
                                summary: summary,
                                entries: entries,
                              ),
                            ),
                          ],
                          children: [
                            _CalendarGrid(
                              selectedYear: _selectedYear,
                              selectedMonth: _selectedMonth,
                              today: today,
                              employee: _selectedEmp!,
                              recordByDate: recordByDate,
                              isWorkingDay: isWorkingDay,
                              holidayFor: _holidayFor,
                              leaveFor: (d) => _leaveFor(d, empId),
                              leaveNameById: _leaveNameById,
                              allUsers: allUsers,
                              designations: designations,
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                      ],
                    );
                  },
                ),
            ],
          ),
        );
      },
    );
  }
}

// ─── Helper widgets (adapted from attendance_web.dart) ─────────────────────

class _Data {
  final List<AppUser> employees;
  final List<AppUser> allUsers;
  final List<DesignationData> designations;
  _Data({
    required this.employees,
    required this.allUsers,
    required this.designations,
  });
}

class _EmpStatCard extends StatefulWidget {
  final String label;
  final String value;
  final Color color;
  final IconData icon;
  const _EmpStatCard({
    required this.label,
    required this.value,
    required this.color,
    required this.icon,
  });

  @override
  State<_EmpStatCard> createState() => _EmpStatCardState();
}

class _EmpStatCardState extends State<_EmpStatCard> {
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
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: widget.color.withValues(alpha: 0.08),
              shape: BoxShape.circle,
            ),
            child: Icon(widget.icon, color: widget.color, size: 22),
          ),
          const SizedBox(width: 16),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.value,
                style: textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: colorScheme.onSurface,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                widget.label,
                style: textTheme.labelMedium?.copyWith(
                  color: colorScheme.onSurface.withValues(alpha: 0.5),
                  fontWeight: FontWeight.w500,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CalendarGrid extends StatefulWidget {
  final int selectedYear;
  final int selectedMonth;
  final DateTime today;
  final AppUser employee;
  final Map<String, AttendanceData> recordByDate;
  final bool Function(DateTime) isWorkingDay;
  final String? Function(DateTime) holidayFor;
  final Leave? Function(DateTime) leaveFor;
  final Map<String, String> leaveNameById;
  final List<AppUser> allUsers;
  final List<DesignationData> designations;

  const _CalendarGrid({
    required this.selectedYear,
    required this.selectedMonth,
    required this.today,
    required this.employee,
    required this.recordByDate,
    required this.isWorkingDay,
    required this.holidayFor,
    required this.leaveFor,
    required this.leaveNameById,
    required this.allUsers,
    required this.designations,
  });

  @override
  State<_CalendarGrid> createState() => _CalendarGridState();
}

class _CalendarGridState extends State<_CalendarGrid> {
  DateTime? _expandedDate;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final joinDate = widget.employee.joiningDate;
    final isJoinMonth =
        joinDate != null &&
        joinDate.year == widget.selectedYear &&
        joinDate.month == widget.selectedMonth;
    final startDay = isJoinMonth ? joinDate.day : 1;
    final maxDay =
        widget.selectedYear == widget.today.year &&
            widget.selectedMonth == widget.today.month
        ? widget.today.day
        : DateTime(widget.selectedYear, widget.selectedMonth + 1, 0).day;

    const dayNames = [
      'Sunday',
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
    ];

    final days = List.generate(maxDay - startDay + 1, (i) => startDay + i);

    return Column(
      children: [
        for (final day in days)
          _buildDayRow(day, colorScheme, textTheme, dayNames),
      ],
    );
  }

  Widget _buildDayRow(
    int day,
    ColorScheme colorScheme,
    TextTheme textTheme,
    List<String> dayNames,
  ) {
    final date = DateTime(widget.selectedYear, widget.selectedMonth, day);
    final dateKey = DateUtils.dateOnly(date).toIso8601String();
    final record = widget.recordByDate[dateKey];
    final isWorkDay = widget.isWorkingDay(date);
    final isPastOrToday = !date.isAfter(widget.today);
    final isSel =
        _expandedDate != null && DateUtils.isSameDay(_expandedDate!, date);
    final isTodayDate = DateUtils.isSameDay(date, DateTime.now());

    final holidayName = widget.holidayFor(date);
    final leave = widget.leaveFor(date);
    final present = record != null;
    // A holiday or an approved leave is not an absence.
    final absent =
        isWorkDay &&
        isPastOrToday &&
        !present &&
        holidayName == null &&
        leave == null;

    return Column(
      children: [
        InkWell(
          onTap: () {
            setState(() {
              _expandedDate = isSel ? null : date;
            });
          },
          splashFactory: NoSplash.splashFactory,
          highlightColor: Colors.transparent,
          hoverColor: Colors.transparent,
          mouseCursor: SystemMouseCursors.click,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isTodayDate
                        ? colorScheme.primary
                        : isSel
                        ? colorScheme.tertiary.withValues(alpha: 0.2)
                        : colorScheme.onSurface.withValues(alpha: 0.05),
                  ),
                  child: Text(
                    '$day',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: isTodayDate
                          ? colorScheme.onPrimary
                          : isSel
                          ? colorScheme.tertiary
                          : colorScheme.onSurface,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    dayNames[date.weekday % 7],
                    style: textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w500,
                      color: colorScheme.onSurface.withValues(alpha: 0.7),
                    ),
                  ),
                ),
                if (present)
                  const _RowBadge(label: 'Present', color: Color(0xFF10B981)),
                if (absent)
                  const _RowBadge(label: 'Absent', color: Color(0xFFEF4444)),
                if (holidayName != null) ...[
                  if (present || absent) const SizedBox(width: 6),
                  _RowBadge(
                    label: holidayName,
                    color: kHolidayColor,
                    icon: Icons.celebration_outlined,
                  ),
                ],
                if (leave != null) ...[
                  if (present || absent || holidayName != null)
                    const SizedBox(width: 6),
                  _RowBadge(
                    label: widget.leaveNameById[leave.leaveTypeId] ?? 'Leave',
                    color: const Color(0xFF3B82F6),
                    icon: Icons.event_outlined,
                  ),
                ],
                if (isSel)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Icon(
                      Icons.keyboard_arrow_up_rounded,
                      size: 20,
                      color: colorScheme.primary,
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 20,
                      color: colorScheme.onSurface.withValues(alpha: 0.3),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (isSel && record != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: _AttendanceDetailCard(
              record: record,
              markedByName: () {
                final u = record.markedById != null
                    ? widget.allUsers
                          .where((u) => u.id == record.markedById)
                          .firstOrNull
                    : null;
                return u?.name;
              }(),
              markedByDesignation: () {
                final u = record.markedById != null
                    ? widget.allUsers
                          .where((u) => u.id == record.markedById)
                          .firstOrNull
                    : null;
                if (u?.designationId == null) return null;
                return widget.designations
                    .where((d) => d.id == u!.designationId)
                    .map((d) => d.designationName)
                    .firstOrNull;
              }(),
            ),
          ),
        if (isSel && !present && holidayName != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: kHolidayColor.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: kHolidayColor.withValues(alpha: 0.3)),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.celebration_outlined,
                    color: kHolidayColor,
                    size: 22,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Holiday · $holidayName',
                      style: textTheme.bodySmall?.copyWith(
                        color: kHolidayColor,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (isSel && !present && holidayName == null && leave != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: const Color(0xFF3B82F6).withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: const Color(0xFF3B82F6).withValues(alpha: 0.3),
                ),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.event_outlined,
                    color: Color(0xFF3B82F6),
                    size: 22,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.leaveNameById[leave.leaveTypeId] ?? 'Leave',
                          style: textTheme.bodySmall?.copyWith(
                            color: const Color(0xFF3B82F6),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (leave.leaveDetails != null &&
                            leave.leaveDetails!.isNotEmpty)
                          Text(
                            leave.leaveDetails!,
                            style: textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurface.withValues(
                                alpha: 0.55,
                              ),
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (isSel && !present && absent)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: colorScheme.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: const Color(0xFFEF4444).withValues(alpha: 0.3),
                ),
              ),
              child: Row(
                children: [
                  Icon(Icons.cancel_rounded, color: Colors.red, size: 22),
                  const SizedBox(width: 12),
                  Text(
                    'Absent',
                    style: textTheme.bodySmall?.copyWith(
                      color: Colors.red.shade700,
                    ),
                  ),
                ],
              ),
            ),
          ),
        Divider(
          height: 1,
          thickness: 1,
          color: colorScheme.outline.withValues(alpha: 0.4),
          indent: 0,
          endIndent: 0,
        ),
      ],
    );
  }
}

/// Small pill used in a calendar day row (Present / Absent / Holiday / Leave).
class _RowBadge extends StatelessWidget {
  final String label;
  final Color color;
  final IconData? icon;
  const _RowBadge({required this.label, required this.color, this.icon});

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _AttendanceDetailCard extends StatelessWidget {
  final AttendanceData record;
  final String? markedByName;
  final String? markedByDesignation;
  const _AttendanceDetailCard({
    required this.record,
    this.markedByName,
    this.markedByDesignation,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final config = DashboardCache.attendanceConfig;
    final checkinEnabled = config?.setCheckinTimeGlobal == true;
    final checkoutEnabled = config?.setCheckoutTimeGlobal == true;

    final checkInTime = record.startsAt != null
        ? TimeOfDay.fromDateTime(record.startsAt!).format(context)
        : null;
    final checkOutTime = checkoutEnabled && record.endsAt != null
        ? TimeOfDay.fromDateTime(record.endsAt!).format(context)
        : null;

    String? checkInStatus;
    String? checkInStatusLabel;
    if (record.startsAt != null &&
        config != null &&
        config.setCheckinTimeGlobal) {
      final configuredTime = _workingDayTime(
        config.workingDays,
        record.startsAt!,
        isFrom: true,
      );
      if (configuredTime != null) {
        final parts = configuredTime.split(':');
        if (parts.length >= 2) {
          final configured = int.parse(parts[0]) * 60 + int.parse(parts[1]);
          final actual = record.startsAt!.hour * 60 + record.startsAt!.minute;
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
    if (record.endsAt != null &&
        config != null &&
        config.setCheckoutTimeGlobal) {
      final configuredTime = _workingDayTime(
        config.workingDays,
        record.endsAt!,
        isFrom: false,
      );
      if (configuredTime != null) {
        final parts = configuredTime.split(':');
        if (parts.length >= 2) {
          final configured = int.parse(parts[0]) * 60 + int.parse(parts[1]);
          final actual = record.endsAt!.hour * 60 + record.endsAt!.minute;
          final diff = configured - actual;
          if (diff > 0) {
            checkOutStatus = 'early';
            checkOutStatusLabel = _formatDuration(diff, 'Early');
          }
        }
      }
    }

    final checkInDist = record.checkinDistanceFromOffice != null
        ? '${record.checkinDistanceFromOffice!.toStringAsFixed(0)} m away from office'
        : null;
    final checkOutDist =
        checkoutEnabled && record.checkoutDistanceFromOffice != null
        ? '${record.checkoutDistanceFromOffice!.toStringAsFixed(0)} m away from office'
        : null;

    return Column(
      children: [
        Row(
          children: [
            Icon(Icons.check_circle_rounded, size: 18, color: Colors.green),
            const SizedBox(width: 8),
            Text(
              'Present',
              style: textTheme.titleSmall?.copyWith(
                color: Colors.green.shade700,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (checkinEnabled && checkInTime != null)
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.green.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.green.withValues(alpha: 0.2)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.login_rounded, size: 18, color: Colors.green),
                    const SizedBox(width: 8),
                    Text(
                      'Check-in',
                      style: textTheme.titleSmall?.copyWith(
                        color: Colors.green,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (record.checkInQrOrCodeOrNone == 'qr' ||
                        record.checkInQrOrCodeOrNone == 'code')
                      Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: _QrCodeBadge(type: record.checkInQrOrCodeOrNone),
                      ),
                    const Spacer(),
                    if (record.checkInLatitude != null &&
                        record.checkInLongitude != null)
                      SizedBox(
                        height: 28,
                        child: ElevatedButton.icon(
                          onPressed: () => showLocationViewer(
                            context,
                            latitude: record.checkInLatitude!,
                            longitude: record.checkInLongitude!,
                          ),
                          icon: const Icon(Icons.map_outlined, size: 14),
                          label: const Text(
                            'View Location',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: colorScheme.primary,
                            foregroundColor: colorScheme.onPrimary,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                _DetailRow(
                  icon: Icons.access_time_rounded,
                  text: checkInTime,
                  suffix: checkInStatus != null && checkInStatusLabel != null
                      ? _StatusBadge(
                          label: checkInStatusLabel,
                          color: checkInStatus == 'late'
                              ? Colors.red
                              : Colors.green,
                        )
                      : null,
                ),
                if (record.checkInLocationAddress != null &&
                    record.checkInLocationAddress!.isNotEmpty)
                  _DetailRow(
                    icon: Icons.location_on_outlined,
                    text: record.checkInLocationAddress!,
                  ),
                if (checkInDist != null)
                  _DetailRow(icon: Icons.straighten_rounded, text: checkInDist),
              ],
            ),
          ),
        if (checkoutEnabled && checkOutTime != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.orange.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.orange.withValues(alpha: 0.2)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.logout_rounded,
                        size: 18,
                        color: Colors.orange,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Check-out',
                        style: textTheme.titleSmall?.copyWith(
                          color: Colors.orange,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (record.checkOutQrOrCodeOrNone == 'qr' ||
                          record.checkOutQrOrCodeOrNone == 'code')
                        Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: _QrCodeBadge(
                            type: record.checkOutQrOrCodeOrNone!,
                          ),
                        ),
                      const Spacer(),
                      if (record.checkOutLatitude != null &&
                          record.checkOutLongitude != null)
                        SizedBox(
                          height: 28,
                          child: ElevatedButton.icon(
                            onPressed: () => showLocationViewer(
                              context,
                              latitude: record.checkOutLatitude!,
                              longitude: record.checkOutLongitude!,
                            ),
                            icon: const Icon(Icons.map_outlined, size: 14),
                            label: const Text(
                              'View Location',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: colorScheme.primary,
                              foregroundColor: colorScheme.onPrimary,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  _DetailRow(
                    icon: Icons.access_time_rounded,
                    text: checkOutTime,
                    suffix:
                        checkOutStatus != null && checkOutStatusLabel != null
                        ? _StatusBadge(
                            label: checkOutStatusLabel,
                            color: checkOutStatus == 'early'
                                ? Colors.red
                                : Colors.green,
                          )
                        : null,
                  ),
                  if (record.checkOutLocationAddress != null &&
                      record.checkOutLocationAddress!.isNotEmpty)
                    _DetailRow(
                      icon: Icons.location_on_outlined,
                      text: record.checkOutLocationAddress!,
                    ),
                  if (checkOutDist != null)
                    _DetailRow(
                      icon: Icons.straighten_rounded,
                      text: checkOutDist,
                    ),
                ],
              ),
            ),
          ),
        if (markedByName != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                Icon(
                  Icons.admin_panel_settings_outlined,
                  size: 14,
                  color: Colors.green,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    'Marked by $markedByName',
                    style: textTheme.bodySmall?.copyWith(
                      color: Colors.green.shade700,
                      fontWeight: FontWeight.w600,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (markedByDesignation != null) ...[
                  const SizedBox(width: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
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
                      markedByDesignation!,
                      style: textTheme.labelSmall?.copyWith(
                        fontSize: 9,
                        color: Colors.purple,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        if (!checkinEnabled && record.checkInLocationAddress != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              children: [
                Icon(
                  Icons.location_on_outlined,
                  size: 14,
                  color: colorScheme.onSurface.withValues(alpha: 0.5),
                ),
                const SizedBox(width: 2),
                Text(
                  record.checkInLocationAddress!,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurface.withValues(alpha: 0.5),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _DetailRow extends StatelessWidget {
  final IconData icon;
  final String text;
  final Widget? suffix;
  const _DetailRow({required this.icon, required this.text, this.suffix});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        children: [
          Icon(
            icon,
            size: 13,
            color: colorScheme.onSurface.withValues(alpha: 0.5),
          ),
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
          if (suffix != null) ...[const SizedBox(width: 6), suffix!],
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
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: color),
          const SizedBox(width: 3),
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
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.3)),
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

/// Returns the "from" or "to" time string ("HH:mm") for the weekday of [date]
/// from the working_days JSON stored in attendance config.
String? _workingDayTime(
  String workingDaysJson,
  DateTime date, {
  required bool isFrom,
}) {
  try {
    final raw = jsonDecode(workingDaysJson);
    if (raw is! List) return null;
    const dayNames = [
      'monday',
      'tuesday',
      'wednesday',
      'thursday',
      'friday',
      'saturday',
      'sunday',
    ];
    final dayName = dayNames[date.weekday - 1];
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

String _formatDuration(int diffMinutes, String prefix) {
  if (diffMinutes < 60) return '$prefix by $diffMinutes min';
  final hours = diffMinutes ~/ 60;
  final mins = diffMinutes % 60;
  if (mins == 0) return '$prefix by $hours hr';
  return '$prefix by $hours hr $mins min';
}
