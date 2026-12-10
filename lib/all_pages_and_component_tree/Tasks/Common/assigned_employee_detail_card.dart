import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';
import 'assigned_employee_card.dart';
import 'redo_task.dart';
import 'assigned_task_log.dart';
import 'reschedule_task.dart';
import '../../../Global/toast/toast_service.dart';
import '../../../Global/widgets/file_viewer.dart' show storageImageProvider;
import '../../../Global/Components/confirmation_dialog.dart';
import '../../../database/database.dart';
import '../../../database/local_to_cloud.dart';
import '../../../services/globals.dart';

class AssignedEmployeeDetailCard extends StatelessWidget {
  final AssignedEmployeeEntry entry;
  final String taskName;

  const AssignedEmployeeDetailCard({
    super.key,
    required this.entry,
    required this.taskName,
  });

  ({Color fg, Color bg, IconData icon}) _statusMeta(AssignedTaskStatus s) {
    switch (s) {
      case AssignedTaskStatus.submitted:
        return (
          fg: const Color(0xFF1B5E20),
          bg: const Color(0xFFE8F5E9),
          icon: Icons.check_circle_rounded,
        );
      case AssignedTaskStatus.inProgress:
        return (
          fg: const Color(0xFF0D47A1),
          bg: const Color(0xFFE3F2FD),
          icon: Icons.timelapse_rounded,
        );
      case AssignedTaskStatus.redo:
        return (
          fg: const Color(0xFFB71C1C),
          bg: const Color(0xFFFFEBEE),
          icon: Icons.replay_rounded,
        );
      case AssignedTaskStatus.pending:
        return (
          fg: const Color(0xFF4E342E),
          bg: const Color(0xFFFBE9E7),
          icon: Icons.hourglass_top_rounded,
        );
    }
  }

  String _statusLabel(AssignedTaskStatus s) {
    switch (s) {
      case AssignedTaskStatus.submitted:
        return 'Submitted';
      case AssignedTaskStatus.inProgress:
        return 'In Progress';
      case AssignedTaskStatus.redo:
        return 'Redo';
      case AssignedTaskStatus.pending:
        return 'Pending';
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final meta = _statusMeta(entry.status);
    final label = _statusLabel(entry.status);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cs.outline.withValues(alpha: 0.8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) => Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildAvatar(cs, tt, radius: 20),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.name,
                        style: tt.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: cs.onSurface,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: meta.bg,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(meta.icon, size: 14, color: meta.fg),
                            const SizedBox(width: 6),
                            Text(
                              label,
                              style: tt.labelSmall?.copyWith(
                                color: meta.fg,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.3,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                // Action Button on the top right
                if (entry.status == AssignedTaskStatus.submitted)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildLogButton(context),
                      const SizedBox(width: 8),
                      InkWell(
                        onTap: () {
                          if (!Globals.checkInternetWithToast()) return;

                          if (AppBreakpoints.isCompact(context)) {
                            showModalBottomSheet(
                              context: context,
                              isScrollControlled: true,
                              useSafeArea: true,
                              enableDrag: false,
                              builder: (context) {
                                return SizedBox(
                                  height:
                                      MediaQuery.of(context).size.height * 0.9,
                                  child: RedoTask(
                                    assignedTaskId: entry.id,
                                    onSubmitted: () => Navigator.pop(context),
                                  ),
                                );
                              },
                            );
                          } else {
                            showGeneralDialog(
                              context: context,
                              barrierDismissible: true,
                              barrierLabel: 'Redo Task',
                              barrierColor: Colors.black.withValues(alpha: 0.5),
                              transitionDuration: const Duration(
                                milliseconds: 300,
                              ),
                              pageBuilder:
                                  (context, animation, secondaryAnimation) {
                                    return Align(
                                      alignment: Alignment.centerRight,
                                      child: Material(
                                        color: Colors.transparent,
                                        child: SizedBox(
                                          width: 500,
                                          height: double.infinity,
                                          child: RedoTask(
                                            assignedTaskId: entry.id,
                                            onSubmitted: () =>
                                                Navigator.pop(context),
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                              transitionBuilder:
                                  (
                                    context,
                                    animation,
                                    secondaryAnimation,
                                    child,
                                  ) {
                                    return SlideTransition(
                                      position:
                                          Tween<Offset>(
                                            begin: const Offset(1.0, 0.0),
                                            end: Offset.zero,
                                          ).animate(
                                            CurvedAnimation(
                                              parent: animation,
                                              curve: Curves.easeInOutCubic,
                                            ),
                                          ),
                                      child: child,
                                    );
                                  },
                            );
                          }
                        },
                        borderRadius: BorderRadius.circular(8),
                        mouseCursor: SystemMouseCursors.click,
                        child: _actionButton(
                          context: context,
                          icon: Icons.replay_rounded,
                          label: 'Redo',
                          color: Colors.red.shade700,
                        ),
                      ),
                    ],
                  )
                else if (entry.status != AssignedTaskStatus.submitted)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildLogButton(context),
                      const SizedBox(width: 8),
                      InkWell(
                        onTap: () {
                          if (!Globals.checkInternetWithToast()) return;

                          if (AppBreakpoints.isCompact(context)) {
                            showModalBottomSheet(
                              context: context,
                              isScrollControlled: true,
                              useSafeArea: true,
                              enableDrag: false,
                              builder: (context) {
                                return SizedBox(
                                  height:
                                      MediaQuery.of(context).size.height * 0.9,
                                  child: RescheduleTask(
                                    assignedTaskId: entry.id,
                                    onSubmitted: () => Navigator.pop(context),
                                  ),
                                );
                              },
                            );
                          } else {
                            showGeneralDialog(
                              context: context,
                              barrierDismissible: true,
                              barrierLabel: 'Reschedule Task',
                              barrierColor: Colors.black.withValues(alpha: 0.5),
                              transitionDuration: const Duration(
                                milliseconds: 300,
                              ),
                              pageBuilder:
                                  (context, animation, secondaryAnimation) {
                                    return Align(
                                      alignment: Alignment.centerRight,
                                      child: Material(
                                        color: Colors.transparent,
                                        child: SizedBox(
                                          width: 500,
                                          height: double.infinity,
                                          child: RescheduleTask(
                                            assignedTaskId: entry.id,
                                            onSubmitted: () =>
                                                Navigator.pop(context),
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                              transitionBuilder:
                                  (
                                    context,
                                    animation,
                                    secondaryAnimation,
                                    child,
                                  ) {
                                    return SlideTransition(
                                      position:
                                          Tween<Offset>(
                                            begin: const Offset(1.0, 0.0),
                                            end: Offset.zero,
                                          ).animate(
                                            CurvedAnimation(
                                              parent: animation,
                                              curve: Curves.easeInOutCubic,
                                            ),
                                          ),
                                      child: child,
                                    );
                                  },
                            );
                          }
                        },
                        borderRadius: BorderRadius.circular(8),
                        mouseCursor: SystemMouseCursors.click,
                        child: _actionButton(
                          context: context,
                          icon: Icons.calendar_month_rounded,
                          label: constraints.maxWidth < AppBreakpoints.compact
                              ? null
                              : 'Reschedule',
                          color: cs.primary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      InkWell(
                        onTap: () {
                          if (!Globals.checkInternetWithToast()) return;

                          ConfirmationDialog.show(
                            context: context,
                            title: 'Delete Assignment?',
                            message:
                                'Are you sure you want to delete this task assignment for ${entry.name}?',
                            confirmText: 'Delete',
                            isDestructive: true,
                            onConfirm: () async {
                              final ops = [
                                SyncOp(
                                  tableName: 'assigned_task',
                                  type: SyncType.delete,
                                  description: 'Deleted task assignment',
                                  data: {'id': entry.id},
                                ),
                              ];

                              // Resolve the user's auth ID (users.user_id)
                              String? targetAuthId = entry.userId;
                              if (targetAuthId == null ||
                                  targetAuthId.isEmpty) {
                                final db = AppDatabase.instance;
                                final emp =
                                    await (db.select(db.appUsers)
                                          ..where(
                                            (t) =>
                                                t.id.equals(entry.employeeId),
                                          )
                                          ..where(
                                            (t) => t.rowDeleted.equals(false),
                                          ))
                                        .getSingleOrNull();
                                if (emp != null && emp.isUser == true) {
                                  targetAuthId = emp.userId;
                                }
                              }

                              // Send notification to the unassigned user
                              if (targetAuthId != null &&
                                  targetAuthId.isNotEmpty) {
                                ops.add(
                                  SyncOp(
                                    tableName: 'notifications',
                                    type: SyncType.insert,
                                    description:
                                        'Unassigned from task notification',
                                    data: {
                                      'id': const Uuid().v4(),
                                      'title': 'Task Unassigned',
                                      'text':
                                          'You have been unassigned from the task "$taskName".',
                                      'route_page': 'tasks',
                                      'send_to': [targetAuthId],
                                    },
                                  ),
                                );
                              }

                              if (!context.mounted) return;
                              await LocalToCloud.syncData(
                                context: context,
                                ops: ops,
                                onPop: () {
                                  ToastService.show(
                                    'Assignment deleted successfully',
                                    type: ToastType.success,
                                  );
                                },
                              );
                            },
                          );
                        },
                        borderRadius: BorderRadius.circular(8),
                        mouseCursor: SystemMouseCursors.click,
                        child: _actionButton(
                          context: context,
                          icon: Icons.delete_outline_rounded,
                          color: Colors.red.shade700,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Divider(height: 1, color: cs.outline.withValues(alpha: 0.6)),
          const SizedBox(height: 16),
          // Info Rows
          _buildInfoRow(
            context,
            icon: Icons.event_available_rounded,
            label: 'Expected Submission:',
            value: entry.expectedSubmissionDate ?? 'Not set',
            valueColor: cs.onSurface.withValues(alpha: 0.8),
          ),
          if (entry.status == AssignedTaskStatus.submitted) ...[
            const SizedBox(height: 12),
            _buildInfoRow(
              context,
              icon: Icons.check_circle_outline_rounded,
              label: 'Submitted On:',
              value: entry.submissionDate ?? 'Unknown date',
              valueColor: const Color(0xFF1B5E20),
            ),
            if (entry.submissionMessage != null &&
                entry.submissionMessage!.isNotEmpty) ...[
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.message_outlined,
                    size: 16,
                    color: cs.onSurface.withValues(alpha: 0.5),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Submission Message:',
                          style: tt.bodySmall?.copyWith(
                            color: cs.onSurface.withValues(alpha: 0.5),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerHighest.withValues(
                              alpha: 0.4,
                            ),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: cs.outline.withValues(alpha: 0.6),
                            ),
                          ),
                          child: Text(
                            entry.submissionMessage!,
                            style: tt.bodyMedium?.copyWith(
                              color: cs.onSurface.withValues(alpha: 0.9),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildLogButton(BuildContext context) {
    return InkWell(
      onTap: () {
        if (AppBreakpoints.isCompact(context)) {
          showModalBottomSheet(
            context: context,
            isScrollControlled: true,
            useSafeArea: true,
            enableDrag: false,
            builder: (context) {
              return SizedBox(
                height: MediaQuery.of(context).size.height * 0.9,
                child: AssignedTaskLog(assignedTaskId: entry.id),
              );
            },
          );
        } else {
          showGeneralDialog(
            context: context,
            barrierDismissible: true,
            barrierLabel: 'Task Logs',
            barrierColor: Colors.black.withValues(alpha: 0.5),
            transitionDuration: const Duration(milliseconds: 300),
            pageBuilder: (context, animation, secondaryAnimation) {
              return Align(
                alignment: Alignment.centerRight,
                child: Material(
                  color: Colors.transparent,
                  child: SizedBox(
                    width: 500,
                    height: double.infinity,
                    child: AssignedTaskLog(assignedTaskId: entry.id),
                  ),
                ),
              );
            },
            transitionBuilder: (context, animation, secondaryAnimation, child) {
              return SlideTransition(
                position:
                    Tween<Offset>(
                      begin: const Offset(1.0, 0.0),
                      end: Offset.zero,
                    ).animate(
                      CurvedAnimation(
                        parent: animation,
                        curve: Curves.easeInOutCubic,
                      ),
                    ),
                child: child,
              );
            },
          );
        }
      },
      borderRadius: BorderRadius.circular(8),
      mouseCursor: SystemMouseCursors.click,
      child: _actionButton(
        context: context,
        icon: Icons.history_rounded,
        color: Theme.of(context).colorScheme.primary,
      ),
    );
  }

  Widget _buildInfoRow(
    BuildContext context, {
    required IconData icon,
    required String label,
    required String value,
    required Color valueColor,
  }) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: cs.onSurface.withValues(alpha: 0.5)),
        const SizedBox(width: 8),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: tt.bodySmall?.copyWith(
                  color: cs.onSurface.withValues(alpha: 0.5),
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  value,
                  style: tt.bodySmall?.copyWith(
                    color: valueColor,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAvatar(ColorScheme cs, TextTheme tt, {required double radius}) {
    if (entry.imageUrl != null && entry.imageUrl!.isNotEmpty) {
      return CircleAvatar(
        radius: radius,
        backgroundImage: storageImageProvider(entry.imageUrl!),
        backgroundColor: cs.secondaryContainer,
      );
    }

    final initials = entry.name.trim().isNotEmpty
        ? entry.name.trim().split(' ').take(2).map((w) => w[0]).join()
        : '?';

    final hue = (entry.name.codeUnits.fold(0, (a, b) => a + b) % 12) * 30.0;
    final avatarColor = HSLColor.fromAHSL(1, hue, 0.55, 0.45).toColor();

    return CircleAvatar(
      radius: radius,
      backgroundColor: avatarColor.withValues(alpha: 0.18),
      child: Text(
        initials.toUpperCase(),
        style: tt.titleMedium?.copyWith(
          color: avatarColor,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  Widget _actionButton({
    required BuildContext context,
    required IconData icon,
    String? label,
    required Color color,
  }) {
    final hasLabel = label != null;

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: hasLabel ? 10 : 4,
        vertical: hasLabel ? 6 : 4,
      ),
      decoration: hasLabel
          ? BoxDecoration(
              color: color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: color.withValues(alpha: 0.2)),
            )
          : null,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: hasLabel ? 16 : 20, color: color),
          if (hasLabel) ...[
            const SizedBox(width: 6),
            Text(
              label,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: color,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
