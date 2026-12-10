import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../../../database/database.dart';
import 'payroll_details_panel.dart';
import 'recurring_payroll_item.dart';

/// What the admin decided about an employee's unpaid payroll while
/// terminating them.
enum TerminationPayrollChoice {
  /// No salary structure, or every payslip is already generated.
  nothingPending,

  /// Generate and settle every pending payslip up to the termination month.
  generateAndSettle,

  /// Leave the payslips ungenerated; the Payroll tab still shows them with
  /// the Terminated Midway tag.
  dismiss,
}

/// The admin's decision while terminating: what to do with the unpaid
/// payroll and, for [TerminationPayrollChoice.generateAndSettle], the last
/// day the employee worked.
class TerminationPayrollDecision {
  const TerminationPayrollDecision(this.choice, {this.lastWorkingDate});

  final TerminationPayrollChoice choice;

  /// Date-only. Set only for [TerminationPayrollChoice.generateAndSettle].
  final DateTime? lastWorkingDate;
}

/// Payslip months still owed to an employee whose last working day is
/// [lastWorkingDate]: every month from the month their salary structure was
/// created through the month of that day that has no payslip yet. Empty when
/// the employee has no salary structure.
Future<List<DateTime>> pendingTerminationPayrollMonths({
  required String firmId,
  required String employeeId,
  required DateTime lastWorkingDate,
}) async {
  final db = AppDatabase.instance;
  final salary =
      await (db.select(db.perEmpSalary)..where(
            (t) =>
                t.firmId.equals(firmId) &
                t.employeeId.equals(employeeId) &
                t.rowDeleted.equals(false),
          ))
          .getSingleOrNull();
  final created = salary?.createdAt;
  if (salary == null || created == null) return const [];

  var hasStructure = false;
  final breakup = salary.activeSalaryBreakup?.trim();
  if (breakup != null && breakup.isNotEmpty) {
    try {
      final decoded = jsonDecode(breakup);
      hasStructure = decoded is List && decoded.isNotEmpty;
    } catch (_) {}
  }
  if (!hasStructure) return const [];

  final payslips =
      await (db.select(db.payslipLists)..where(
            (t) =>
                t.firmId.equals(firmId) &
                t.employeeId.equals(employeeId) &
                t.rowDeleted.equals(false),
          ))
          .get();
  final generatedKeys = <String>{
    for (final row in payslips)
      if (parseMonthYear(row.monthYear) != null)
        '${parseMonthYear(row.monthYear)!.year}-${parseMonthYear(row.monthYear)!.month}',
  };

  final local = created.toLocal();
  final last = DateTime(lastWorkingDate.year, lastWorkingDate.month);
  final pending = <DateTime>[];
  for (
    var m = DateTime(local.year, local.month);
    !m.isAfter(last);
    m = DateTime(m.year, m.month + 1)
  ) {
    if (!generatedKeys.contains('${m.year}-${m.month}')) pending.add(m);
  }
  return pending;
}

/// Checks whether [employee] has payroll still owed and, if so, asks the
/// admin to generate and settle it or dismiss it. Choosing generate & settle
/// then asks for the employee's last working day, which the payroll is
/// generated up to. Returns null when the admin backs out, which must abort
/// the termination.
Future<TerminationPayrollDecision?> askTerminationPayrollChoice(
  BuildContext context, {
  required AppUser employee,
  required DateTime terminationDate,
}) async {
  const nothing = TerminationPayrollDecision(
    TerminationPayrollChoice.nothingPending,
  );
  final firmId = employee.firmId;
  if (firmId == null) return nothing;

  final today = DateUtils.dateOnly(terminationDate);
  final pending = await pendingTerminationPayrollMonths(
    firmId: firmId,
    employeeId: employee.id,
    lastWorkingDate: today,
  );
  if (pending.isEmpty) return nothing;

  while (true) {
    if (!context.mounted) return null;
    final choice = await showDialog<TerminationPayrollChoice>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _TerminationPayrollDialog(
        employeeName: employee.name ?? 'this employee',
        months: pending,
      ),
    );
    if (choice == null) return null;
    if (choice == TerminationPayrollChoice.dismiss) {
      return const TerminationPayrollDecision(TerminationPayrollChoice.dismiss);
    }
    if (!context.mounted) return null;

    // Generate & Settle: the payroll runs up to the last day worked.
    final lastWorked = await showDatePicker(
      context: context,
      initialDate: today,
      firstDate: pending.first.isBefore(today) ? pending.first : today,
      lastDate: today,
      helpText:
          'LAST WORKING DAY OF ${(employee.name ?? 'EMPLOYEE').toUpperCase()}',
      confirmText: 'Generate & Settle',
    );
    // Cancelling the picker returns to the choice dialog.
    if (lastWorked == null) continue;
    return TerminationPayrollDecision(
      TerminationPayrollChoice.generateAndSettle,
      lastWorkingDate: DateUtils.dateOnly(lastWorked),
    );
  }
}

class _TerminationPayrollDialog extends StatelessWidget {
  const _TerminationPayrollDialog({
    required this.employeeName,
    required this.months,
  });

  final String employeeName;
  final List<DateTime> months;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final monthFmt = DateFormat('MMMM yyyy');

    return AlertDialog(
      icon: Icon(Icons.payments_outlined, color: cs.tertiary, size: 32),
      title: const Text('Ongoing payroll'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$employeeName has payroll that has not been generated yet. '
              'Generate and settle it now (you will pick the last working '
              'day, and payroll is generated up to it), or dismiss it and '
              'leave it as is?',
              style: textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            for (final month in months)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: [
                    Icon(
                      Icons.calendar_month_outlined,
                      size: 16,
                      color: cs.onSurface.withValues(alpha: 0.6),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      monthFmt.format(month),
                      style: textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(
            enabledMouseCursor: SystemMouseCursors.click,
          ),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel termination'),
        ),
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            enabledMouseCursor: SystemMouseCursors.click,
          ),
          onPressed: () =>
              Navigator.of(context).pop(TerminationPayrollChoice.dismiss),
          child: const Text('Dismiss'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            enabledMouseCursor: SystemMouseCursors.click,
          ),
          onPressed: () => Navigator.of(
            context,
          ).pop(TerminationPayrollChoice.generateAndSettle),
          child: const Text('Generate & Settle'),
        ),
      ],
    );
  }
}

/// Generates and settles every pending payslip of the just-terminated
/// [employee] up to [lastWorkingDate]. Runs the payroll panel's own
/// generation code (offstage) so the payslips are identical to hand-generated
/// ones. Returns true when all of them were written.
Future<bool> settleTerminatedPayroll(
  BuildContext context, {
  required AppUser employee,
  required DateTime lastWorkingDate,
}) async {
  final result = Completer<bool>();
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PopScope(
        canPop: false,
        child: _SettlingDialog(
          employee: employee,
          lastWorkingDate: lastWorkingDate,
          onDone: (ok) {
            if (!result.isCompleted) result.complete(ok);
            if (ctx.mounted) Navigator.of(ctx).pop();
          },
        ),
      ),
    ),
  );
  return result.future;
}

class _SettlingDialog extends StatelessWidget {
  const _SettlingDialog({
    required this.employee,
    required this.lastWorkingDate,
    required this.onDone,
  });

  final AppUser employee;
  final DateTime lastWorkingDate;
  final ValueChanged<bool> onDone;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: Stack(
        children: [
          // The panel holds all the payroll data and the generation logic;
          // it is mounted but never shown.
          Offstage(
            child: SizedBox(
              width: 900,
              height: 700,
              child: PayrollDetailsPanel(
                selectedEmp: employee,
                lastWorkingDate: lastWorkingDate,
                autoSettle: true,
                onAutoSettleDone: onDone,
              ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.all(24),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
                SizedBox(width: 16),
                Text('Generating and settling payroll...'),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
