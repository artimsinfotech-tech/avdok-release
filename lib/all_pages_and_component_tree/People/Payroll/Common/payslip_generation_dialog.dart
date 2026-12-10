import 'dart:convert';

import '../../../../database/sync_to_drift_and_subscribe.dart'
    show SyncOnDemand;
import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../../../database/database.dart';
import '../../../../Global/Components/section_card.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../services/globals.dart';

/// Attendance/leave snapshot used while previewing and generating a payslip.
class PayslipAbsenceSummary {
  const PayslipAbsenceSummary({
    required this.absentDates,
    required this.pendingLeaves,
    required this.deductionPerDay,
    required this.totalDeduction,
    required this.deductionEnabled,
    this.attendanceComplete = true,
  });

  /// False when the month's attendance could not be loaded (an older month
  /// that is not on this device, while offline): the absences would be
  /// wrong, so no payslip may be generated from this summary.
  final bool attendanceComplete;

  final List<DateTime> absentDates;
  final List<PayslipPendingLeave> pendingLeaves;
  final double deductionPerDay;
  final double totalDeduction;
  final bool deductionEnabled;

  static const empty = PayslipAbsenceSummary(
    absentDates: [],
    pendingLeaves: [],
    deductionPerDay: 0,
    totalDeduction: 0,
    deductionEnabled: false,
  );
}

class PayslipPendingLeave {
  const PayslipPendingLeave({
    required this.from,
    required this.to,
    required this.numberOfDays,
  });

  final DateTime from;
  final DateTime to;
  final double numberOfDays;
}

class PayslipGenerationResult {
  const PayslipGenerationResult({
    required this.salaryPaidDate,
    required this.absenceSummary,
  });

  final DateTime salaryPaidDate;
  final PayslipAbsenceSummary absenceSummary;
}

/// Computes payroll absences from the firm's working-days configuration,
/// holidays, attendance, and leave applications.
///
/// The per-day salary divisor is the count of dates in the month whose
/// weekday is enabled in `working_days` — holidays do not reduce it. Holidays
/// only matter for absence detection: a holiday can never be an absent day.
/// Approved and pending (incl. submitted) leave excuses the day; denied leave
/// does not — that day still counts as absent. Pending/submitted leave is
/// additionally listed in the generation dialog for review.
class PayslipAbsenceCalculator {
  const PayslipAbsenceCalculator._();

  static Future<PayslipAbsenceSummary> calculate({
    required AppDatabase database,
    required String firmId,
    required AppUser employee,
    required DateTime month,

    /// Total monthly salary used for the per-day rate — the total sum of
    /// `per_emp_salary.active_salary_breakup` (recurring additions excluded
    /// by the caller).
    required double monthlyGross,
    AttendanceConfiguration? attendanceConfiguration,

    /// Last day the employee was on the payroll (termination date). Days
    /// after it are never counted as absent; the per-day divisor still
    /// covers the whole month. Null for a normal, fully served month.
    DateTime? lastPayableDate,
  }) async {
    final cutoff = lastPayableDate == null
        ? null
        : DateUtils.dateOnly(lastPayableDate);
    final first = DateTime(month.year, month.month);
    final afterLast = DateTime(month.year, month.month + 1);

    final config =
        attendanceConfiguration ??
        await (database.select(database.attendanceConfigurations)..where(
              (t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false),
            ))
            .getSingleOrNull();
    if (config == null) return PayslipAbsenceSummary.empty;

    // Partial sync: only the last few months of attendance come with the
    // first download; an older month is fetched before it is counted.
    final attendanceComplete = await SyncOnDemand.ensureRange(
      'attendance',
      first,
      afterLast,
    );
    final attendance =
        await (database.select(database.attendance)..where(
              (t) =>
                  t.firmId.equals(firmId) &
                  t.employeeId.equals(employee.id) &
                  t.rowDeleted.equals(false) &
                  t.date.isBiggerOrEqualValue(first) &
                  t.date.isSmallerThanValue(afterLast),
            ))
            .get();
    final leaves =
        await (database.select(database.leaves)..where(
              (t) =>
                  t.firmId.equals(firmId) &
                  t.appliedById.equals(employee.id) &
                  t.rowDeleted.equals(false) &
                  t.fromDate.isSmallerThanValue(afterLast) &
                  t.uptoDate.isBiggerOrEqualValue(first),
            ))
            .get();
    final holidays =
        await (database.select(database.holidayLists)..where(
              (t) =>
                  t.firmId.equals(firmId) &
                  t.rowDeleted.equals(false) &
                  t.holidayDate.isBiggerOrEqualValue(first) &
                  t.holidayDate.isSmallerThanValue(afterLast),
            ))
            .get();

    final presentKeys = <String>{
      for (final row in attendance)
        if (row.date != null) _dateKey(row.date!),
    };
    final holidayKeys = <String>{
      for (final row in holidays)
        if (row.holidayDate != null) _dateKey(row.holidayDate!),
    };
    final workingWeekdays = _workingWeekdays(config.workingDays);

    final pendingLeaves = <PayslipPendingLeave>[];
    for (final leave in leaves) {
      final status = leave.status ?? 'Pending';
      if ((status == 'Pending' || status == 'Submitted') &&
          leave.fromDate != null &&
          leave.uptoDate != null) {
        pendingLeaves.add(
          PayslipPendingLeave(
            from: DateUtils.dateOnly(leave.fromDate!),
            to: DateUtils.dateOnly(leave.uptoDate!),
            numberOfDays: leave.numberOfDays ?? 0,
          ),
        );
      }
    }
    pendingLeaves.sort((a, b) => a.from.compareTo(b.from));

    final absentDates = <DateTime>[];
    var payableWorkingDays = 0;
    for (
      var day = first;
      day.isBefore(afterLast);
      day = day.add(const Duration(days: 1))
    ) {
      final date = DateUtils.dateOnly(day);
      // The per-day salary divisor counts every weekday enabled in the firm's
      // working_days configuration for the full month — holidays do not
      // reduce it.
      if (!workingWeekdays.contains(date.weekday)) continue;
      payableWorkingDays++;

      // The employee is gone after the termination date — no absence.
      if (cutoff != null && date.isAfter(cutoff)) continue;

      // Absence detection: a holiday is never an absent day, regardless of
      // attendance.
      if (holidayKeys.contains(_dateKey(date))) continue;
      if (presentKeys.contains(_dateKey(date))) continue;

      final coveringLeaves = leaves.where((leave) {
        final from = leave.fromDate;
        final to = leave.uptoDate;
        if (from == null || to == null) return false;
        // Only sanctioned leave excuses the absence. A denied application
        // does not — the day counts as absent. Approved and pending
        // (incl. submitted) applications do.
        final status = leave.status ?? 'Pending';
        if (status != 'Approved' &&
            status != 'Pending' &&
            status != 'Submitted') {
          return false;
        }
        final start = DateUtils.dateOnly(from);
        final end = DateUtils.dateOnly(to);
        return !date.isBefore(start) && !date.isAfter(end);
      }).toList();

      // A day without attendance and without a sanctioned (approved/pending)
      // leave application is an unexplained absence.
      if (coveringLeaves.isEmpty) absentDates.add(date);
    }

    final appliesToEmployee =
        config.deductOnAbsent && config.absentDeductionAssignmentType == 'all';
    final perDay = !appliesToEmployee
        ? 0.0
        : config.absentDeductionType == 'custom'
        ? (config.absentCustomDeductionAmount ?? 0)
        : payableWorkingDays == 0
        ? 0.0
        : monthlyGross / payableWorkingDays;
    final roundedPerDay = _round2(perDay);
    final total = _round2(roundedPerDay * absentDates.length);

    return PayslipAbsenceSummary(
      absentDates: absentDates,
      pendingLeaves: pendingLeaves,
      deductionPerDay: roundedPerDay,
      totalDeduction: total,
      deductionEnabled: appliesToEmployee,
      attendanceComplete: attendanceComplete,
    );
  }

  /// Per-day salary for [month] at the attendance section's
  /// 'per_day_salary' rate: the monthly gross divided by the number of
  /// working weekdays in the month (weekdays enabled in the firm's
  /// working_days configuration — holidays do not reduce the divisor).
  /// Returns 0 when no working weekday is configured.
  static double perDaySalary({
    required String workingDays,
    required double monthlyGross,
    required DateTime month,
  }) {
    final workingWeekdays = _workingWeekdays(workingDays);
    final first = DateTime(month.year, month.month);
    final afterLast = DateTime(month.year, month.month + 1);
    var payableWorkingDays = 0;
    for (
      var day = first;
      day.isBefore(afterLast);
      day = day.add(const Duration(days: 1))
    ) {
      if (workingWeekdays.contains(DateUtils.dateOnly(day).weekday)) {
        payableWorkingDays++;
      }
    }
    if (payableWorkingDays == 0) return 0;
    return _round2(monthlyGross / payableWorkingDays);
  }

  /// Number of working weekdays (per the firm's working_days configuration)
  /// that fall in [month] strictly after [lastWorkedDay]. Used to leave out
  /// the days of a final month the employee was no longer employed for.
  static int workingDaysAfter({
    required String workingDays,
    required DateTime lastWorkedDay,
    required DateTime month,
  }) {
    final workingWeekdays = _workingWeekdays(workingDays);
    final afterLast = DateTime(month.year, month.month + 1);
    var count = 0;
    for (
      var day = DateUtils.dateOnly(lastWorkedDay).add(const Duration(days: 1));
      day.isBefore(afterLast);
      day = day.add(const Duration(days: 1))
    ) {
      if (day.year == month.year &&
          day.month == month.month &&
          workingWeekdays.contains(day.weekday)) {
        count++;
      }
    }
    return count;
  }

  static Set<int> _workingWeekdays(String value) {
    const names = {
      'monday': DateTime.monday,
      'tuesday': DateTime.tuesday,
      'wednesday': DateTime.wednesday,
      'thursday': DateTime.thursday,
      'friday': DateTime.friday,
      'saturday': DateTime.saturday,
      'sunday': DateTime.sunday,
    };
    try {
      final decoded = jsonDecode(value);
      if (decoded is List && decoded.isNotEmpty) {
        final result = <int>{};
        for (final item in decoded) {
          if (item is! Map || item['selected'] != true) continue;
          final weekday = names[item['day_name']?.toString().toLowerCase()];
          if (weekday != null) result.add(weekday);
        }
        return result;
      }
    } catch (_) {
      // Fall back to every day when legacy configuration is malformed.
    }
    return const {
      DateTime.monday,
      DateTime.tuesday,
      DateTime.wednesday,
      DateTime.thursday,
      DateTime.friday,
      DateTime.saturday,
      DateTime.sunday,
    };
  }

  static String _dateKey(DateTime date) =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  static double _round2(double value) => (value * 100).roundToDouble() / 100;
}

Future<PayslipGenerationResult?> showPayslipGenerationDialog({
  required BuildContext context,
  required DateTime month,
  required DateTime firstDate,
  required DateTime lastDate,
  required PayslipAbsenceSummary absenceSummary,
}) {
  return showDialog<PayslipGenerationResult>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Generate Payslip',
    builder: (_) => _PayslipGenerationDialog(
      month: month,
      firstDate: firstDate,
      lastDate: lastDate,
      absenceSummary: absenceSummary,
    ),
  );
}

class _PayslipGenerationDialog extends StatefulWidget {
  const _PayslipGenerationDialog({
    required this.month,
    required this.firstDate,
    required this.lastDate,
    required this.absenceSummary,
  });

  final DateTime month;
  final DateTime firstDate;
  final DateTime lastDate;
  final PayslipAbsenceSummary absenceSummary;

  @override
  State<_PayslipGenerationDialog> createState() =>
      _PayslipGenerationDialogState();
}

class _PayslipGenerationDialogState extends State<_PayslipGenerationDialog> {
  final NumberFormat _currency = NumberFormat('#,##0.00');
  final TextEditingController _paidOnController = TextEditingController();
  DateTime? _paidOn;

  Future<void> _pickDate() async {
    final value = await showDatePicker(
      context: context,
      initialDate: _paidOn ?? widget.lastDate,
      firstDate: widget.firstDate,
      lastDate: widget.lastDate,
    );
    if (value == null || !mounted) return;
    setState(() {
      _paidOn = value;
      _paidOnController.text = DateFormat('dd MMM yyyy').format(value);
    });
  }

  @override
  void dispose() {
    _paidOnController.dispose();
    super.dispose();
  }

  Widget _buildSummaryBox(
    BuildContext context, {
    required String label,
    required String value,
    required IconData icon,
    Color? valueColor,
  }) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: cs.outline.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: cs.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 18, color: cs.primary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelSmall?.copyWith(
                    color: cs.onSurface.withValues(alpha: 0.6),
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: valueColor ?? cs.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final textTheme = theme.textTheme;
    final summary = widget.absenceSummary;
    final dateFormat = DateFormat('dd MMM yyyy');

    // Pending leave applications block generation until they are reviewed.
    // The button stays tappable so a toast can explain why.
    final hasPendingLeaves = summary.pendingLeaves.isNotEmpty;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620, maxHeight: 720),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // ── Dialog Header ──
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: cs.primary.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      Icons.fact_check_outlined,
                      size: 20,
                      color: cs.primary,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Generate ${DateFormat('MMMM yyyy').format(widget.month)} Payslip',
                          style: textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: cs.onSurface,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Review monthly absence totals and select salary payment date',
                          style: textTheme.bodySmall?.copyWith(
                            color: cs.onSurface.withValues(alpha: 0.6),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: theme.dividerColor),

            // ── Dialog Content ──
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // ── 1. Absent without leave — only shown when the month
                    // has at least one absent day to review. ──
                    if (summary.absentDates.isNotEmpty) ...[
                      SectionCard(
                        title: 'Absent without leave',
                        icon: Icons.person_off_outlined,
                        actionWidget: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.red.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: Colors.red.withValues(alpha: 0.3),
                            ),
                          ),
                          child: Text(
                            '${summary.absentDates.length} day${summary.absentDates.length == 1 ? '' : 's'} absent',
                            style: textTheme.labelSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: Colors.red.shade700,
                            ),
                          ),
                        ),
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: _buildSummaryBox(
                                  context,
                                  label: 'Total Absent Days',
                                  value:
                                      '${summary.absentDates.length} day${summary.absentDates.length == 1 ? '' : 's'}',
                                  icon: Icons.calendar_today_outlined,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: _buildSummaryBox(
                                  context,
                                  label: 'Per-Day Deduction',
                                  value: summary.deductionEnabled
                                      ? '₹${_currency.format(summary.deductionPerDay)}'
                                      : 'Disabled',
                                  icon: Icons.payments_outlined,
                                ),
                              ),
                            ],
                          ),
                          if (summary.deductionEnabled) ...[
                            const SizedBox(height: 12),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                              decoration: BoxDecoration(
                                color: cs.errorContainer.withValues(
                                  alpha: 0.25,
                                ),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: cs.error.withValues(alpha: 0.3),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.remove_circle_outline_rounded,
                                    size: 18,
                                    color: cs.error,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      'Total Absence Deduction',
                                      style: textTheme.bodyMedium?.copyWith(
                                        fontWeight: FontWeight.w600,
                                        color: cs.onSurface,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    '- ₹${_currency.format(summary.totalDeduction)}',
                                    style: textTheme.titleSmall?.copyWith(
                                      color: cs.error,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ] else ...[
                            const SizedBox(height: 10),
                            Text(
                              'Absent deduction is not enabled for this employee in attendance configuration.',
                              style: textTheme.bodySmall?.copyWith(
                                color: cs.onSurface.withValues(alpha: 0.6),
                                fontStyle: FontStyle.italic,
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 16),
                    ],

                    // ── 2. Pending leave applications — only shown when at
                    // least one application is pending approval. ──
                    if (summary.pendingLeaves.isNotEmpty) ...[
                      SectionCard(
                        title: 'Pending leave applications',
                        icon: Icons.pending_actions_outlined,
                        actionWidget: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.orange.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: Colors.orange.withValues(alpha: 0.3),
                            ),
                          ),
                          child: Text(
                            '${summary.pendingLeaves.length} pending',
                            style: textTheme.labelSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: Colors.orange.shade800,
                            ),
                          ),
                        ),
                        children: [
                          for (final leave in summary.pendingLeaves) ...[
                            Container(
                              margin: const EdgeInsets.only(bottom: 8),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: cs.surfaceContainerHighest.withValues(
                                  alpha: 0.25,
                                ),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: cs.outline.withValues(alpha: 0.4),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.schedule_rounded,
                                    size: 18,
                                    color: Colors.orange.shade700,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          '${dateFormat.format(leave.from)} – ${dateFormat.format(leave.to)}',
                                          style: textTheme.bodyMedium?.copyWith(
                                            fontWeight: FontWeight.w600,
                                            color: cs.onSurface,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '${leave.numberOfDays.toStringAsFixed(leave.numberOfDays % 1 == 0 ? 0 : 1)} day(s) · Pending approval · not deducted',
                                          style: textTheme.bodySmall?.copyWith(
                                            color: cs.onSurface.withValues(
                                              alpha: 0.6,
                                            ),
                                            fontSize: 11.5,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 16),
                    ],

                    // ── 3. Salary Payment Date ──
                    SectionCard(
                      title: 'Salary Payment Date',
                      icon: Icons.event_available_outlined,
                      children: [
                        CustomTextField(
                          controller: _paidOnController,
                          hintText: 'Select salary payment date',
                          showTrailingIcon: true,
                          trailingIcon: Icons.calendar_month_rounded,
                          readOnly: true,
                          validate: false,
                          onTap: _pickDate,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Payment date must fall between ${dateFormat.format(widget.firstDate)} and ${dateFormat.format(widget.lastDate)}.',
                          style: textTheme.bodySmall?.copyWith(
                            color: cs.onSurface.withValues(alpha: 0.55),
                            fontSize: 11,
                          ),
                        ),
                        if (hasPendingLeaves) ...[
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.orange.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: Colors.orange.withValues(alpha: 0.3),
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.info_outline_rounded,
                                  size: 16,
                                  color: Colors.orange.shade700,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'This payroll month has leave applications pending approval — the payslip cannot be generated until they are reviewed.',
                                    style: textTheme.bodySmall?.copyWith(
                                      color: cs.onSurface.withValues(
                                        alpha: 0.75,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
            Divider(height: 1, color: theme.dividerColor),

            // ── Dialog Actions ──
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 12),
                  FilledButton.icon(
                    onPressed: _paidOn == null
                        ? null
                        : () {
                            // Generation writes the payslip to Supabase — the
                            // button stops execution here while the device is
                            // offline.
                            if (!Globals.checkInternetWithToast()) return;
                            if (hasPendingLeaves) {
                              ToastService.show(
                                'Payslip cannot be generated — leave applications are pending approval for this month',
                                type: ToastType.error,
                              );
                              return;
                            }
                            Navigator.pop(
                              context,
                              PayslipGenerationResult(
                                salaryPaidDate: _paidOn!,
                                absenceSummary: summary,
                              ),
                            );
                          },
                    style:
                        FilledButton.styleFrom(
                          backgroundColor: hasPendingLeaves
                              ? cs.surfaceContainerHighest.withValues(
                                  alpha: 0.55,
                                )
                              : cs.primary,
                          foregroundColor: hasPendingLeaves
                              ? cs.onSurface.withValues(alpha: 0.45)
                              : cs.onPrimary,
                          disabledBackgroundColor: cs.surfaceContainerHighest
                              .withValues(alpha: 0.55),
                          disabledForegroundColor: cs.onSurface.withValues(
                            alpha: 0.45,
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 12,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ).copyWith(
                          mouseCursor: WidgetStatePropertyAll(
                            _paidOn == null
                                ? SystemMouseCursors.basic
                                : SystemMouseCursors.click,
                          ),
                        ),
                    icon: const Icon(Icons.fact_check_outlined, size: 18),
                    label: const Text(
                      'Generate Payslip',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
