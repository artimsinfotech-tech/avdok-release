import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:rxdart/rxdart.dart';

import '../../../database/database.dart';
import '../../../services/globals.dart';

class ActivityChart extends StatefulWidget {
  const ActivityChart({super.key});

  @override
  State<ActivityChart> createState() => _ActivityChartState();
}

class _ActivityChartState extends State<ActivityChart> {
  StreamSubscription? _dataSub;

  List<int> _hearingCounts = [0, 0, 0, 0, 0, 0, 0];
  List<int> _appointmentCounts = [0, 0, 0, 0, 0, 0, 0];
  String _dateRangeText = '';

  @override
  void initState() {
    super.initState();
    _setupDataStream();
  }

  @override
  void dispose() {
    _dataSub?.cancel();
    super.dispose();
  }

  void _setupDataStream() {
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;

    // Calculate current week start (Monday) and end (Sunday)
    final now = DateTime.now();
    final weekday = now.weekday; // 1 = Monday, 7 = Sunday
    final weekStart = DateTime(now.year, now.month, now.day - (weekday - 1));
    final weekEnd = weekStart.add(const Duration(days: 6));

    // Format date range
    _dateRangeText = _formatDateRange(weekStart, weekEnd);

    // Hearing dates stream
    final hearingQuery = db.select(db.hearingDates)
      ..where((t) => t.rowDeleted.equals(false));
    if (firmId != null) {
      hearingQuery.where((t) => t.firmId.equals(firmId));
    }
    final hearingStream = hearingQuery.watch();

    // Appointments stream
    final appointmentQuery = db.select(db.appointments)
      ..where((t) => t.rowDeleted.equals(false));
    if (firmId != null) {
      appointmentQuery.where((t) => t.firmId.equals(firmId));
    }
    final appointmentStream = appointmentQuery.watch();

    // Appointment access stream
    final accessQuery = db.select(db.appointmentAccess)
      ..where((t) => t.rowDeleted.equals(false));
    final accessStream = accessQuery.watch();

    // Cases stream for permission filtering
    final casesQuery = db.select(db.cases)
      ..where((t) => t.rowDeleted.equals(false));
    if (firmId != null) {
      casesQuery.where((t) => t.firmId.equals(firmId));
    }
    final casesStream = casesQuery.watch();

    _dataSub = Rx.combineLatest4(
      hearingStream,
      appointmentStream,
      accessStream,
      casesStream,
      (hearings, appointments, accessList, cases) {
        return {
          'hearings': hearings,
          'appointments': appointments,
          'accessList': accessList,
          'cases': cases,
        };
      },
    ).listen((data) {
      if (!mounted) return;

      final hearings = data['hearings'] as List<HearingDate>;
      final appointments = data['appointments'] as List<Appointment>;
      final accessList = data['accessList'] as List<AppointmentAccessData>;
      final cases = data['cases'] as List<Case>;

      final currentUserId = Globals.userDetails?.id;
      final isAdmin = Globals.userDetails?.admin == true ||
          Globals.userDetails?.adminAdvocate == true;

      // Calculate filtered appointments
      final filteredAppointments = _getFilteredAppointments(
        appointments,
        accessList,
        currentUserId,
        isAdmin,
      );

      // Calculate hearings per day (Mon-Sun)
      final hearingCountsPerDay = List<int>.filled(7, 0);
      final appointmentCountsPerDay = List<int>.filled(7, 0);

      for (final hearing in hearings) {
        if (hearing.date == null) continue;

        // Permission check: only show hearings where user is advocate
        bool canView = isAdmin;
        if (!canView && currentUserId != null) {
          final caseItem = cases.where((c) => c.id == hearing.caseId).firstOrNull;
          if (caseItem != null) {
            canView = caseItem.applicantAdvocateId == currentUserId ||
                caseItem.respondentAdvocateId == currentUserId;
          }
        }

        if (!canView) continue;

        // Check if date falls within current week
        final dayIndex = _getWeekdayIndex(hearing.date!);
        if (dayIndex != -1) {
          hearingCountsPerDay[dayIndex]++;
        }
      }

      for (final appointment in filteredAppointments) {
        if (appointment.appointmentDate == null) continue;

        final dayIndex = _getWeekdayIndex(appointment.appointmentDate!);
        if (dayIndex != -1) {
          appointmentCountsPerDay[dayIndex]++;
        }
      }

      if (mounted) {
        setState(() {
          _hearingCounts = hearingCountsPerDay;
          _appointmentCounts = appointmentCountsPerDay;
        });
      }
    });
  }

  List<Appointment> _getFilteredAppointments(
    List<Appointment> appointments,
    List<AppointmentAccessData> accessList,
    String? currentUserId,
    bool isAdmin,
  ) {
    if (currentUserId == null) return [];
    if (isAdmin) return appointments;

    return appointments.where((a) {
      if (a.appointmentFor == currentUserId) return true;
      return accessList.any(
        (access) =>
            access.ownerId == a.appointmentFor &&
            access.accessGivenTo == currentUserId,
      );
    }).toList();
  }

  int _getWeekdayIndex(DateTime date) {
    final now = DateTime.now();
    final weekday = now.weekday;
    final weekStart = DateTime(now.year, now.month, now.day - (weekday - 1));
    final weekEnd = weekStart.add(const Duration(days: 6));

    final dateOnly = DateTime(date.year, date.month, date.day);
    final weekStartOnly = DateTime(weekStart.year, weekStart.month, weekStart.day);
    final weekEndOnly = DateTime(weekEnd.year, weekEnd.month, weekEnd.day);

    if (dateOnly.isBefore(weekStartOnly) || dateOnly.isAfter(weekEndOnly)) {
      return -1;
    }

    // weekday returns 1-7 (Mon-Sun), we want 0-6
    return date.weekday - 1;
  }

  String _formatDateRange(DateTime start, DateTime end) {
    const months = [
      'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December'
    ];

    String formatDay(DateTime date) {
      return '${date.day}';
    }

    final startStr = '${formatDay(start)} ${months[start.month - 1]}';
    final endStr = '${formatDay(end)} ${months[end.month - 1]}';

    return '$startStr to $endStr';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    // Calculate max for scaling
    final maxHearing = _hearingCounts.reduce((a, b) => a > b ? a : b);
    final maxAppointment = _appointmentCounts.reduce((a, b) => a > b ? a : b);
    final maxCount = [maxHearing, maxAppointment, 1].reduce((a, b) => a > b ? a : b);

    final days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colorScheme.outline.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Row with title and date range
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Activity',
                style: textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSurface,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: colorScheme.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _dateRangeText,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          _buildChart(colorScheme, days, maxCount),
          const SizedBox(height: 16),
          _buildLegend(colorScheme, textTheme),
        ],
      ),
    );
  }

  Widget _buildChart(ColorScheme colorScheme, List<String> days, int maxCount) {
    return SizedBox(
      height: 150,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: List.generate(7, (index) {
          final h1 = maxCount > 0 ? (_hearingCounts[index] / maxCount) * 120 : 0.0;
          final h2 = maxCount > 0 ? (_appointmentCounts[index] / maxCount) * 120 : 0.0;
          return _buildBar(
            colorScheme,
            h1.clamp(4, 120),
            h2.clamp(4, 120),
            days[index],
            _hearingCounts[index],
            _appointmentCounts[index],
          );
        }),
      ),
    );
  }

  Widget _buildBar(
    ColorScheme colorScheme,
    double h1,
    double h2,
    String label,
    int hearingCount,
    int appointmentCount,
  ) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Stack(
          alignment: Alignment.bottomCenter,
          children: [
            Container(
              width: 14,
              height: h1,
              decoration: BoxDecoration(
                color: colorScheme.primary,
                borderRadius: BorderRadius.circular(6),
              ),
            ),
            Container(
              width: 14,
              height: h2,
              decoration: BoxDecoration(
                color: colorScheme.tertiary,
                borderRadius: BorderRadius.circular(6),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: colorScheme.onSurface.withValues(alpha: 0.6),
          ),
        ),
      ],
    );
  }

  Widget _buildLegend(ColorScheme colorScheme, TextTheme textTheme) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _buildLegendItem(
          colorScheme.primary,
          'Hearings',
          textTheme,
          colorScheme,
        ),
        const SizedBox(width: 24),
        _buildLegendItem(
          colorScheme.tertiary,
          'Appointments',
          textTheme,
          colorScheme,
        ),
      ],
    );
  }

  Widget _buildLegendItem(
    Color color,
    String label,
    TextTheme textTheme,
    ColorScheme colorScheme,
  ) {
    return Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 8),
        Text(
          label,
          style: textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurface.withValues(alpha: 0.8),
          ),
        ),
      ],
    );
  }
}