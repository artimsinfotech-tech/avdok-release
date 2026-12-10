import '../../../../Global/functions/ist_time.dart';
import 'package:avdok/Global/widgets/app_back_button.dart';
import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:rxdart/rxdart.dart';

import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/Components/current_address_pointer.dart'
    show showLocationViewer;
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../database/database.dart';
import '../../../../services/attendance_service.dart';
import '../../../../services/designation_service.dart';
import '../../../../services/globals.dart';
import '../../../../services/holiday_service.dart';
import '../../../../services/user_service.dart';
import '../Common/attendance_calendar_card.dart' show kHolidayColor;
import '../Common/attendance_configuration.dart'
    show showAttendanceConfigurationSheet;
import '../Common/employee_list_tile.dart';

/// Phone attendance screen.
///
/// A reimagined, mobile-first take on [AttendanceWeb]: instead of two
/// side-by-side panels it uses a compact day strip, a summary band and a
/// segmented Present / Absent list so everything fits a single column.
class AttendancePhone extends StatefulWidget {
  const AttendancePhone({super.key});

  @override
  State<AttendancePhone> createState() => _AttendancePhoneState();
}

class _AttendancePhoneState extends State<AttendancePhone> {
  static const double _itemWidth = 54;
  static const double _separatorWidth = 8;
  static const double _listPadding = 16;

  late DateTime _selectedDate;
  late DateTime _displayedMonth;
  late List<DateTime> _days;

  final ScrollController _stripController = ScrollController();
  late Stream<_AttendanceData> _dataStream;

  Timer? _dayChangeTimer;
  int _tabIndex = 0;

  List<Leave> _firmLeaves = [];
  Map<String, String> _leaveNameById = {};
  Map<String, String> _holidayNameByDate = {};

  StreamSubscription<List<Leave>>? _leavesSub;
  StreamSubscription<List<LeaveType>>? _leaveTypeSub;
  StreamSubscription<Map<String, String>>? _holidaySub;

  @override
  void initState() {
    super.initState();
    final now = DateUtils.dateOnly(DateTime.now());
    _selectedDate = now;
    _displayedMonth = now;
    _generateDays();
    _rebuildDataStream();
    _initLeavesStream();
    _initLeaveTypeStream();
    _initHolidayStream();
    _stripController.addListener(_onStripScroll);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _scrollToSelected(animate: false),
    );
    _scheduleNextMidnight();
  }

  @override
  void dispose() {
    _dayChangeTimer?.cancel();
    _leavesSub?.cancel();
    _leaveTypeSub?.cancel();
    _holidaySub?.cancel();
    _stripController.removeListener(_onStripScroll);
    _stripController.dispose();
    super.dispose();
  }

  // ── Streams ────────────────────────────────────────────────────────────

  void _rebuildDataStream() {
    _dataStream = CombineLatestStream.combine4(
      AttendanceService.streamAttendanceRange(
        _days.first,
        _days.last.add(const Duration(days: 1)),
      ),
      UserService.streamUsers(),
      UserService.streamAllUsers(),
      DesignationService.streamDesignations(),
      (a, b, c, d) => _AttendanceData(
        records: a,
        employees: b,
        allUsers: c,
        designations: d,
      ),
    ).asBroadcastStream();
  }

  void _initLeavesStream() {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;
    final db = AppDatabase.instance;
    _leavesSub =
        (db.select(db.leaves)
              ..where((t) => t.firmId.equals(firmId))
              ..where((t) => t.rowDeleted.equals(false)))
            .watch()
            .listen((leaves) {
              if (mounted) setState(() => _firmLeaves = leaves);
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

  void _scheduleNextMidnight() {
    _dayChangeTimer?.cancel();
    final now = DateTime.now();
    final nextMidnight = DateTime(now.year, now.month, now.day + 1);
    _dayChangeTimer = Timer(nextMidnight.difference(now), _onDayChanged);
  }

  void _onDayChanged() {
    final now = DateUtils.dateOnly(DateTime.now());
    setState(() {
      _selectedDate = now;
      _displayedMonth = now;
    });
    _generateDays();
    _rebuildDataStream();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _scrollToSelected(animate: false),
    );
    _scheduleNextMidnight();
  }

  // ── Day strip ──────────────────────────────────────────────────────────

  void _generateDays() {
    final now = DateTime.now();
    final firmCreated = Globals.firmDetails?.createdAt;
    final earliest = DateTime(now.year, now.month - 6, 1);
    final start = firmCreated != null && firmCreated.isAfter(earliest)
        ? DateUtils.dateOnly(firmCreated)
        : earliest;
    final end = DateUtils.dateOnly(now);
    _days = [];
    for (var d = start; !d.isAfter(end); d = d.add(const Duration(days: 1))) {
      _days.add(d);
    }
  }

  void _onStripScroll() {
    if (!_stripController.hasClients) return;
    final viewWidth = _stripController.position.viewportDimension;
    final centerOffset =
        _stripController.offset + (viewWidth / 2) - _listPadding;
    final index = (centerOffset / (_itemWidth + _separatorWidth)).floor().clamp(
      0,
      _days.length - 1,
    );
    final centerDate = _days[index];
    if (centerDate.month != _displayedMonth.month ||
        centerDate.year != _displayedMonth.year) {
      setState(
        () => _displayedMonth = DateTime(centerDate.year, centerDate.month),
      );
    }
  }

  void _scrollToSelected({bool animate = true}) {
    if (!_stripController.hasClients) return;
    final index = _days.indexWhere(
      (d) => DateUtils.isSameDay(d, _selectedDate),
    );
    if (index < 0) return;
    final offset = _listPadding + index * (_itemWidth + _separatorWidth);
    final viewWidth = _stripController.position.viewportDimension;
    final target = (offset - (viewWidth / 2) + (_itemWidth / 2)).clamp(
      0.0,
      _stripController.position.maxScrollExtent,
    );
    if (animate) {
      _stripController.animateTo(
        target,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeInOut,
      );
    } else {
      _stripController.jumpTo(target);
    }
  }

  void _selectDate(DateTime date) {
    setState(() {
      _selectedDate = DateUtils.dateOnly(date);
      _displayedMonth = DateTime(date.year, date.month);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToSelected());
  }

  // ── Helpers ────────────────────────────────────────────────────────────

  bool _isWorkingDay(DateTime date) {
    final raw = DashboardCache.attendanceConfig?.workingDays;
    if (raw == null || raw.isEmpty || raw == '[]') return true;
    List<Map<String, dynamic>> days;
    try {
      days = List<Map<String, dynamic>>.from(
        (jsonDecode(raw) as List).map(
          (e) => Map<String, dynamic>.from(e as Map),
        ),
      );
    } catch (_) {
      return true;
    }
    if (days.isEmpty) return true;
    final dayData = days.firstWhere(
      (d) => d['day_name'] == _dayKeys[date.weekday - 1],
      orElse: () => {'selected': true},
    );
    return dayData['selected'] == true;
  }

  bool _isEligible(AppUser e, DateTime day) =>
      e.joiningDate == null || !DateUtils.dateOnly(e.joiningDate!).isAfter(day);

  /// Approved-leave employee ids keyed by date-only ISO string.
  Map<String, Set<String>> get _approvedLeaveByDate {
    final map = <String, Set<String>>{};
    for (final l in _firmLeaves) {
      if (l.appliedById == null || l.fromDate == null || l.uptoDate == null) {
        continue;
      }
      if (l.status != 'Approved') continue;
      var d = DateUtils.dateOnly(l.fromDate!);
      final end = DateUtils.dateOnly(l.uptoDate!);
      while (!d.isAfter(end)) {
        map.putIfAbsent(d.toIso8601String(), () => {}).add(l.appliedById!);
        d = d.add(const Duration(days: 1));
      }
    }
    return map;
  }

  Leave? _leaveFor(String employeeId, DateTime date) {
    final day = DateUtils.dateOnly(date);
    return _firmLeaves.where((l) {
      final s = l.status ?? '';
      return (s == 'Approved' || s == 'Pending') &&
          l.appliedById == employeeId &&
          l.fromDate != null &&
          l.uptoDate != null &&
          !day.isBefore(DateUtils.dateOnly(l.fromDate!)) &&
          !day.isAfter(DateUtils.dateOnly(l.uptoDate!));
    }).firstOrNull;
  }

  String _monthName(int m) => _monthNames[m - 1];

  // ── Build ──────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return PhoneScaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        backgroundColor: colorScheme.surface,
        elevation: 0,
        leading: const AppBackButton(),
        // Same header treatment as Holiday List / Designations.
        title: Align(
          alignment: Alignment.centerRight,
          child: Text(
            'Attendance',
            style: textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurface,
            ),
          ),
        ),
      ),
      body: StreamBuilder<_AttendanceData>(
        stream: _dataStream,
        builder: (context, snapshot) {
          final data = snapshot.data;
          final records = data?.records ?? const <AttendanceData>[];
          final employees = data?.employees ?? const <AppUser>[];
          final allUsers = data?.allUsers ?? const <AppUser>[];
          final designations = data?.designations ?? const <DesignationData>[];

          // Present employee ids per date.
          final byDate = <String, Set<String>>{};
          for (final r in records) {
            if (r.date == null || r.employeeId == null) continue;
            byDate
                .putIfAbsent(
                  DateUtils.dateOnly(r.date!).toIso8601String(),
                  () => {},
                )
                .add(r.employeeId!);
          }

          final leaveByDate = _approvedLeaveByDate;
          final selKey = DateUtils.dateOnly(_selectedDate).toIso8601String();
          final presentIds = byDate[selKey] ?? const <String>{};

          // Hide the logged-in user from the Present/Absent lists.
          final currentUserId = Globals.userDetails?.id;
          final eligible = employees
              .where((e) => _isEligible(e, _selectedDate) && e.id != currentUserId)
              .toList();
          final present = eligible
              .where((e) => presentIds.contains(e.id))
              .toList();
          final absent = eligible
              .where((e) => !presentIds.contains(e.id))
              .toList();
          final holidayName =
              _holidayNameByDate[HolidayService.dateKey(_selectedDate)];

          return Column(
            children: [
              _buildDayStrip(
                context,
                employees: employees,
                byDate: byDate,
                leaveByDate: leaveByDate,
              ),
              _buildHolidayBanner(context, holidayName),
              _buildTabs(context, present.length, absent.length),
              Expanded(
                child: ValueListenableBuilder<AttendanceConfiguration?>(
                  valueListenable: DashboardCache.attendanceConfigNotifier,
                  builder: (context, config, _) {
                    return StreamBuilder<
                      ({
                        Set<String> create,
                        Set<String> update,
                        Set<String> delete,
                      })
                    >(
                      stream: watchActionPermissions(),
                      builder: (context, permSnapshot) {
                        final canUpdate =
                            permSnapshot.data?.update.contains('attendance') ??
                            false;
                        final showingPresent = _tabIndex == 0;
                        final list = showingPresent ? present : absent;

                        if (list.isEmpty) {
                          return _EmptyState(
                            isPresentTab: showingPresent,
                            isHoliday: holidayName != null,
                          );
                        }

                        return ListView.builder(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                          itemCount: list.length,
                          itemBuilder: (context, index) {
                            final emp = list[index];
                            return _buildEmployeeTile(
                              context,
                              emp: emp,
                              records: showingPresent
                                  ? records
                                  : const <AttendanceData>[],
                              allUsers: allUsers,
                              designations: designations,
                              config: config,
                              canUpdate: canUpdate,
                              isPresentTab: showingPresent,
                            );
                          },
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildDayStrip(
    BuildContext context, {
    required List<AppUser> employees,
    required Map<String, Set<String>> byDate,
    required Map<String, Set<String>> leaveByDate,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final user = Globals.userDetails;
    final isAdmin = user?.admin == true || user?.adminAdvocate == true;
    // Keep the strip's counts consistent with the Present/Absent tabs.
    final currentUserId = user?.id;

    return Container(
      padding: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        border: Border(
          bottom: BorderSide(color: colorScheme.outline.withValues(alpha: 0.6)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
            child: Row(
              children: [
                Text(
                  '${_monthName(_displayedMonth.month)} ${_displayedMonth.year}',
                  style: textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onSurface.withValues(alpha: 0.7),
                  ),
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'Today',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    Icons.today_rounded,
                    size: 18,
                    color: colorScheme.primary,
                  ),
                  onPressed: () =>
                      _selectDate(DateUtils.dateOnly(DateTime.now())),
                ),
                if (isAdmin)
                  IconButton(
                    tooltip: 'Configuration',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      Icons.settings_rounded,
                      size: 18,
                      color: colorScheme.onSurface,
                    ),
                    onPressed: () => showAttendanceConfigurationSheet(context),
                  ),
              ],
            ),
          ),
          ValueListenableBuilder<AttendanceConfiguration?>(
            valueListenable: DashboardCache.attendanceConfigNotifier,
            builder: (context, _, _) {
              return SizedBox(
                height: 74,
                child: ListView.separated(
                  controller: _stripController,
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: _listPadding),
                  itemCount: _days.length,
                  separatorBuilder: (_, _) =>
                      const SizedBox(width: _separatorWidth),
                  itemBuilder: (context, index) {
                    final day = _days[index];
                    final key = DateUtils.dateOnly(day).toIso8601String();
                    final isWorking = _isWorkingDay(day);
                    final isHoliday = _holidayNameByDate.containsKey(key);
                    final eligibleCount = employees
                        .where(
                          (e) =>
                              _isEligible(e, day) && e.id != currentUserId,
                        )
                        .length;
                    final presentCount = (byDate[key] ?? const <String>{})
                        .where(
                          (id) => employees.any(
                            (e) =>
                                e.id == id &&
                                _isEligible(e, day) &&
                                e.id != currentUserId,
                          ),
                        )
                        .length;
                    final absentCount = (!isWorking || isHoliday)
                        ? 0
                        : (eligibleCount - presentCount).clamp(
                            0,
                            eligibleCount,
                          );
                    final hasLeave = (leaveByDate[key] ?? const <String>{}).any(
                      (id) => employees.any((e) => e.id == id),
                    );

                    return _DayChip(
                      date: day,
                      isSelected: DateUtils.isSameDay(day, _selectedDate),
                      isToday: DateUtils.isSameDay(day, DateTime.now()),
                      isWorkingDay: isWorking,
                      isHoliday: isHoliday,
                      hasLeave: hasLeave,
                      presentCount: presentCount,
                      absentCount: absentCount,
                      onTap: () => _selectDate(day),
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

  /// Purple banner naming the holiday on the selected date, if any.
  Widget _buildHolidayBanner(BuildContext context, String? holidayName) {
    if (holidayName == null) return const SizedBox.shrink();
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: kHolidayColor.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: kHolidayColor.withValues(alpha: 0.35)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              const Icon(
                Icons.celebration_outlined,
                size: 14,
                color: kHolidayColor,
              ),
              Text(
                holidayName,
                style: textTheme.labelMedium?.copyWith(
                  color: kHolidayColor,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTabs(BuildContext context, int presentCount, int absentCount) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    Widget tab(int index, String label, int count, Color color) {
      final selected = _tabIndex == index;
      return Expanded(
        child: GestureDetector(
          onTap: () => setState(() => _tabIndex = index),
          behavior: HitTestBehavior.opaque,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              color: selected ? color.withValues(alpha: 0.12) : null,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: selected
                    ? color.withValues(alpha: 0.5)
                    : colorScheme.outline.withValues(alpha: 0.8),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 6,
              children: [
                Text(
                  label,
                  style: textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: selected
                        ? color
                        : colorScheme.onSurface.withValues(alpha: 0.7),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: (selected ? color : colorScheme.onSurface)
                        .withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '$count',
                    style: textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: selected
                          ? color
                          : colorScheme.onSurface.withValues(alpha: 0.7),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        spacing: 10,
        children: [
          tab(0, 'Present', presentCount, Colors.green),
          tab(1, 'Absent', absentCount, Colors.red),
        ],
      ),
    );
  }

  Widget _buildEmployeeTile(
    BuildContext context, {
    required AppUser emp,
    required List<AttendanceData> records,
    required List<AppUser> allUsers,
    required List<DesignationData> designations,
    required AttendanceConfiguration? config,
    required bool canUpdate,
    required bool isPresentTab,
  }) {
    final initials = (emp.name ?? 'NN')
        .split(' ')
        .map((w) => w.isNotEmpty ? w[0] : '')
        .take(2)
        .join()
        .toUpperCase();

    final record = records
        .where(
          (r) =>
              r.employeeId == emp.id &&
              r.date != null &&
              DateUtils.isSameDay(r.date!, _selectedDate),
        )
        .firstOrNull;

    final markedByUser = record?.markedById != null
        ? allUsers.where((u) => u.id == record!.markedById).firstOrNull
        : null;
    final markedByDesignation = markedByUser?.designationId != null
        ? designations
              .where((d) => d.id == markedByUser!.designationId)
              .map((d) => d.designationName)
              .firstOrNull
        : null;

    final designation = emp.designationId != null
        ? designations
              .where((d) => d.id == emp.designationId)
              .map((d) => d.designationName ?? '')
              .firstOrNull
        : null;

    final empLeave = _leaveFor(emp.id, _selectedDate);
    final leaveStatus = empLeave == null
        ? null
        : (empLeave.status == 'Approved'
              ? LeaveStatus.approved
              : LeaveStatus.pending);

    final checkinEnabled = config?.setCheckinTimeGlobal == true;
    final checkoutEnabled = config?.setCheckoutTimeGlobal == true;

    final onPresent = (!isPresentTab && canUpdate)
        ? () => _confirmMarkPresent(emp, config)
        : null;
    final onAbsent = (isPresentTab && canUpdate && record != null)
        ? () => _confirmMarkAbsent(emp, record)
        : null;

    Widget tile;
    if (checkinEnabled) {
      final checkInTime = record?.startsAt != null
          ? TimeOfDay.fromDateTime(IstTime.toIst(record!.startsAt!)).format(context)
          : null;
      final checkOutTime = checkoutEnabled && record?.endsAt != null
          ? TimeOfDay.fromDateTime(IstTime.toIst(record!.endsAt!)).format(context)
          : null;

      String? checkInStatus;
      String? checkInStatusLabel;
      if (record?.startsAt != null && checkinEnabled && config != null) {
        final diff = _minutesDiff(
          config.workingDays,
          IstTime.toIst(record!.startsAt!),
          isFrom: true,
        );
        if (diff != null && diff > 0) {
          checkInStatus = 'late';
          checkInStatusLabel = _formatDuration(diff, 'Late');
        }
      }

      String? checkOutStatus;
      String? checkOutStatusLabel;
      if (record?.endsAt != null && checkoutEnabled && config != null) {
        final diff = _minutesDiff(
          config.workingDays,
          IstTime.toIst(record!.endsAt!),
          isFrom: false,
        );
        if (diff != null && diff < 0) {
          checkOutStatus = 'early';
          checkOutStatusLabel = _formatDuration(-diff, 'Early');
        }
      }

      tile = EmployeeListTile(
        name: emp.name ?? '',
        role: emp.email ?? '',
        initials: initials,
        imageUrl: emp.userImage,
        designation: designation,
        userTag: emp.isUser == true
            ? 'User'
            : (emp.admin == true ? 'Admin' : null),
        markedByName: markedByUser?.name,
        markedByDesignation: markedByDesignation,
        onPresent: onPresent,
        onAbsent: onAbsent,
        checkInTime: checkInTime,
        checkInStatus: checkInStatus,
        checkInStatusLabel: checkInStatusLabel,
        checkInLocation: record?.checkInLocationAddress,
        checkInDistance: record?.checkinDistanceFromOffice != null
            ? '${record!.checkinDistanceFromOffice!.toStringAsFixed(0)} m away from office'
            : null,
        checkInQrOrCode: record?.checkInQrOrCodeOrNone,
        onViewCheckInLocation:
            record?.checkInLatitude != null && record?.checkInLongitude != null
            ? () => showLocationViewer(
                context,
                latitude: record!.checkInLatitude!,
                longitude: record.checkInLongitude!,
              )
            : null,
        checkOutTime: checkOutTime,
        checkOutStatus: checkOutStatus,
        checkOutStatusLabel: checkOutStatusLabel,
        checkOutLocation: checkoutEnabled
            ? record?.checkOutLocationAddress
            : null,
        checkOutDistance:
            checkoutEnabled && record?.checkoutDistanceFromOffice != null
            ? '${record!.checkoutDistanceFromOffice!.toStringAsFixed(0)} m away from office'
            : null,
        checkOutQrOrCode: checkoutEnabled
            ? record?.checkOutQrOrCodeOrNone
            : null,
        onViewCheckOutLocation:
            checkoutEnabled &&
                record?.checkOutLatitude != null &&
                record?.checkOutLongitude != null
            ? () => showLocationViewer(
                context,
                latitude: record!.checkOutLatitude!,
                longitude: record.checkOutLongitude!,
              )
            : null,
        officeOrField: record?.officeOrField,
        leaveStatus: leaveStatus,
        leaveTypeName: empLeave != null
            ? (_leaveNameById[empLeave.leaveTypeId] ?? empLeave.leaveTypeId)
            : null,
        leaveDetails: empLeave?.leaveDetails,
        leaveFromDate: empLeave?.fromDate,
        leaveUptoDate: empLeave?.uptoDate,
      );
    } else {
      tile = EmployeeListTile(
        name: emp.name ?? '',
        role: emp.email ?? '',
        initials: initials,
        imageUrl: emp.userImage,
        designation: designation,
        userTag: emp.isUser == true
            ? 'User'
            : (emp.admin == true ? 'Admin' : null),
        reportLocation: record?.checkInLocationAddress,
        markedByName: markedByUser?.name,
        markedByDesignation: markedByDesignation,
        submissionTime: record?.startsAt != null
            ? TimeOfDay.fromDateTime(IstTime.toIst(record!.startsAt!)).format(context)
            : null,
        onPresent: onPresent,
        onAbsent: onAbsent,
        officeOrField: record?.officeOrField,
        leaveStatus: leaveStatus,
        leaveTypeName: empLeave != null
            ? (_leaveNameById[empLeave.leaveTypeId] ?? empLeave.leaveTypeId)
            : null,
        leaveDetails: empLeave?.leaveDetails,
        leaveFromDate: empLeave?.fromDate,
        leaveUptoDate: empLeave?.uptoDate,
      );
    }

    return Padding(padding: const EdgeInsets.only(bottom: 12), child: tile);
  }

  Future<void> _confirmMarkPresent(
    AppUser emp,
    AttendanceConfiguration? config,
  ) async {
    if (!Globals.checkInternetWithToast()) return;
    final isUserAndSelfService =
        emp.isUser == true && config?.selfServiceAttendance == true;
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
  }

  Future<void> _confirmMarkAbsent(AppUser emp, AttendanceData record) async {
    if (!Globals.checkInternetWithToast()) return;
    await ConfirmationDialog.show(
      context: context,
      title: 'Mark as Absent',
      message:
          'Are you sure you want to mark ${emp.name ?? "this employee"} as absent? '
          'This will remove their attendance record for this date.',
      confirmText: 'Yes, Mark Absent',
      icon: Icons.cancel_rounded,
      isDestructive: true,
      onConfirm: () async {
        if (!Globals.checkInternetWithToast()) return;
        await AttendanceService.markAbsent(attendanceId: record.id);
        ToastService.show(
          '${emp.name ?? "Employee"} marked as absent',
          type: ToastType.success,
        );
      },
    );
  }
}

/// Combined snapshot of everything the screen renders from.
class _AttendanceData {
  final List<AttendanceData> records;
  final List<AppUser> employees;
  final List<AppUser> allUsers;
  final List<DesignationData> designations;

  _AttendanceData({
    required this.records,
    required this.employees,
    required this.allUsers,
    required this.designations,
  });
}

/// Compact day cell for the horizontal strip.
class _DayChip extends StatelessWidget {
  final DateTime date;
  final bool isSelected;
  final bool isToday;
  final bool isWorkingDay;
  final bool isHoliday;
  final bool hasLeave;
  final int presentCount;
  final int absentCount;
  final VoidCallback? onTap;

  const _DayChip({
    required this.date,
    required this.isSelected,
    required this.isToday,
    required this.isWorkingDay,
    required this.isHoliday,
    required this.hasLeave,
    required this.presentCount,
    required this.absentCount,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final Color background = isSelected
        ? colorScheme.primary
        : isHoliday
        ? kHolidayColor.withValues(alpha: 0.1)
        : isToday
        ? colorScheme.tertiary.withValues(alpha: 0.1)
        : colorScheme.outline.withValues(alpha: 0.3);
    final Color borderColor = isSelected
        ? colorScheme.primary
        : isHoliday
        ? kHolidayColor
        : isToday
        ? colorScheme.tertiary
        : colorScheme.outline;
    final Color foreground = isSelected
        ? colorScheme.onPrimary
        : isHoliday
        ? kHolidayColor
        : isToday
        ? colorScheme.tertiary
        : colorScheme.onSurface;

    return Semantics(
      button: true,
      selected: isSelected,
      label: '${date.day} ${_monthNames[date.month - 1]} ${date.year}',
      child: Opacity(
        opacity: isWorkingDay ? 1 : 0.45,
        child: GestureDetector(
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: 54,
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: borderColor,
                width: isSelected || isToday || isHoliday ? 1.5 : 1,
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  _shortDayNames[date.weekday - 1],
                  style: textTheme.labelSmall?.copyWith(
                    color: foreground.withValues(alpha: isSelected ? 1 : 0.7),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${date.day}'.padLeft(2, '0'),
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: foreground,
                  ),
                ),
                if (presentCount > 0 ||
                    absentCount > 0 ||
                    isHoliday ||
                    hasLeave) ...[
                  const SizedBox(height: 5),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    spacing: 3,
                    children: [
                      if (presentCount > 0)
                        _Dot(
                          color: isSelected
                              ? Colors.green.shade200
                              : Colors.green,
                        ),
                      if (absentCount > 0)
                        _Dot(
                          color: isSelected ? Colors.red.shade200 : Colors.red,
                        ),
                      if (isHoliday)
                        _Dot(
                          color: isSelected
                              ? const Color(0xFFC4B5FD)
                              : kHolidayColor,
                        ),
                      if (hasLeave)
                        _Dot(
                          color: isSelected
                              ? const Color(0xFF93C5FD)
                              : const Color(0xFF3B82F6),
                        ),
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

class _EmptyState extends StatelessWidget {
  final bool isPresentTab;
  final bool isHoliday;

  const _EmptyState({required this.isPresentTab, required this.isHoliday});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final message = isHoliday && !isPresentTab
        ? 'Holiday — nobody is marked absent'
        : isPresentTab
        ? 'No one marked present yet'
        : 'Everyone is accounted for';

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isPresentTab
                  ? Icons.person_off_outlined
                  : Icons.verified_user_outlined,
              size: 44,
              color: colorScheme.onSurface.withValues(alpha: 0.25),
            ),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.5),
              ),
            ),
          ],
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

const List<String> _shortDayNames = [
  'Mon',
  'Tue',
  'Wed',
  'Thu',
  'Fri',
  'Sat',
  'Sun',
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

/// Minutes between the actual [time] and the configured from/to time for that
/// weekday. Positive means later than configured, negative means earlier.
/// Returns null when the day has no configured time.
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

String _formatDuration(int diffMinutes, String prefix) {
  if (diffMinutes < 60) return '$prefix by $diffMinutes min';
  final hours = diffMinutes ~/ 60;
  final mins = diffMinutes % 60;
  if (mins == 0) return '$prefix by $hours hr';
  return '$prefix by $hours hr $mins min';
}
