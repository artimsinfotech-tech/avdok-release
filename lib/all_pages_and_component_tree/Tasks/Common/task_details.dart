import 'dart:convert';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';
import '../../../database/database.dart';
import '../../../database/local_to_cloud.dart';
import '../../../services/globals.dart';
import '../../../Global/toast/toast_service.dart';
import '../../../Global/Components/confirmation_dialog.dart';
import 'add_more_employee.dart';
import 'assigned_employee_card.dart';
import 'assigned_employee_detail_card.dart';
import 'assigned_task_log.dart';
import 'edit_task.dart';

class TaskDetailsPanel extends StatelessWidget {
  const TaskDetailsPanel({
    super.key,
    required this.task,
    required this.taskTypeName,
    required this.status,
    required this.userStatus,
    required this.dueDateText,
    required this.createdBy,
    required this.assignees,
    this.caseItem,
    this.applicantName,
    this.respondentName,
    required this.currentUserId,
    this.creatorUserId,
    required this.isOverallCompleted,
    required this.isUserCompleted,
    required this.isUserRedo,
    this.onUpdated,
    this.isModal = false,
  });

  final AppTask task;
  final String taskTypeName;
  final String status;
  final String userStatus;
  final String dueDateText;
  final String? createdBy;
  final List<AssignedEmployeeEntry> assignees;
  final Case? caseItem;
  final String? applicantName;
  final String? respondentName;
  final String currentUserId;
  final String? creatorUserId;
  final bool isOverallCompleted;
  final bool isUserCompleted;
  final bool isUserRedo;
  final VoidCallback? onUpdated;
  final bool isModal;

  ({Color fg, Color bg, IconData icon}) _priorityConfig(String priority) {
    switch (priority.toLowerCase()) {
      case 'routine':
        return (
          fg: Colors.blue.shade700,
          bg: Colors.blue.withValues(alpha: 0.1),
          icon: Icons.schedule_outlined,
        );
      case 'standard':
        return (
          fg: Colors.teal.shade700,
          bg: Colors.teal.withValues(alpha: 0.1),
          icon: Icons.work_outline,
        );
      case 'urgent':
        return (
          fg: Colors.orange.shade700,
          bg: Colors.orange.withValues(alpha: 0.1),
          icon: Icons.priority_high_outlined,
        );
      case 'critical':
        return (
          fg: Colors.red.shade700,
          bg: Colors.red.withValues(alpha: 0.1),
          icon: Icons.error_outline,
        );
      default:
        return (
          fg: Colors.blue.shade700,
          bg: Colors.blue.withValues(alpha: 0.1),
          icon: Icons.schedule_outlined,
        );
    }
  }

  Future<void> _handleMarkComplete(BuildContext context) async {
    final messageController = TextEditingController();
    final formKey = GlobalKey<FormState>();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Mark as Complete'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Enter a message describing your submission:',
                style: Theme.of(dialogContext).textTheme.bodyMedium,
              ),
              const SizedBox(height: 12),
              TextFormField(
                selectAllOnFocus: false,
                controller: messageController,
                maxLines: null,
                minLines: 3,
                autofocus: true,
                textCapitalization: TextCapitalization.sentences,
                keyboardType: TextInputType.multiline,
                autocorrect: true,
                enableSuggestions: true,
                inputFormatters: [CapitalizeSentencesFormatter()],
                style: const TextStyle(fontSize: 12),
                decoration: const InputDecoration(
                  labelText: 'Message',
                  hintText: 'Enter your submission details...',
                  border: OutlineInputBorder(),
                  alignLabelWithHint: true,
                ),
                validator: (value) => null, // Optional
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              final isValid = formKey.currentState?.validate() ?? false;
              if (isValid) {
                Navigator.of(dialogContext).pop(true);
              }
            },
            child: const Text('Submit'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      if (!Globals.checkInternetWithToast()) return;

      // Find the current user's assignment
      final currentAssignment = assignees
          .where((a) => a.employeeId == currentUserId && a.id.isNotEmpty)
          .firstOrNull;
      if (currentAssignment == null) {
        ToastService.show('Assignment not found', type: ToastType.error);
        return;
      }

      // Work from the live local row, not the snapshot this panel was opened
      // with: it may be older than the last change (redo, reschedule, an
      // earlier submit), and its logs would then overwrite newer history.
      final localDb = AppDatabase.instance;
      final liveAssignment = await (localDb.select(
        localDb.assignedTasks,
      )..where((t) => t.id.equals(currentAssignment.id))).getSingleOrNull();
      if (liveAssignment == null || liveAssignment.rowDeleted) {
        ToastService.show(
          'This task assignment no longer exists',
          type: ToastType.error,
        );
        onUpdated?.call();
        return;
      }
      if (liveAssignment.submitted && !liveAssignment.redo) {
        ToastService.show(
          'This task is already marked as complete',
          type: ToastType.success,
        );
        onUpdated?.call();
        return;
      }

      final List<SyncOp> ops = [];

      // Build updated logs list — append a new submission log entry
      final existingLogsRaw = liveAssignment.logs;
      List<dynamic> existingLogs = [];
      if (existingLogsRaw != null && existingLogsRaw.isNotEmpty) {
        try {
          final decoded = jsonDecode(existingLogsRaw);
          if (decoded is List) existingLogs = decoded;
        } catch (_) {}
      }
      existingLogs.add({
        'status': 'submitted',
        'pending': false,
        'redo': false,
        'actual_submitted_date': DateTime.now().toUtc().toIso8601String(),
        'submission_message': messageController.text.trim(),
        'log_action_date': DateTime.now().toUtc().toIso8601String(),
      });
      final updatedLogs = jsonEncode(existingLogs);

      // Update the assigned_task record
      ops.add(
        SyncOp(
          tableName: 'assigned_task',
          type: SyncType.update,
          description: 'Marked task as complete: ${task.id}',
          data: {
            'id': currentAssignment.id,
            'pending': false,
            'redo': false,
            'submitted': true,
            'submission_message': messageController.text.trim(),
            'actual_submitted_date': DateTime.now().toUtc().toIso8601String(),
            'logs': updatedLogs,
          },
        ),
      );

      // Insert log entry in logs table
      ops.add(
        SyncOp(
          tableName: 'logs',
          type: SyncType.insert,
          description: 'Task marked as complete',
          data: {
            'id': const Uuid().v4(),
            'firm_id': Globals.firmDetails?.id,
            'user_id': currentUserId,
            'action': 'task_completed',
            'table_name': 'assigned_task',
            'row_id': currentAssignment.id,
            'description':
                'Task "$taskTypeName" marked as complete. Message: ${messageController.text.trim()}',
            'source': 'mobile_app',
          },
        ),
      );

      // Send notification to task creator's auth user ID (users.user_id)
      String? creatorAuthId;
      final creatorEmpId = task.taskCreatedBy;
      final db = AppDatabase.instance;

      if (creatorEmpId != null && creatorEmpId.isNotEmpty) {
        final creatorUserRow =
            await (db.select(db.appUsers)
                  ..where((t) => t.id.equals(creatorEmpId))
                  ..where((t) => t.rowDeleted.equals(false)))
                .getSingleOrNull();
        if (creatorUserRow != null && creatorUserRow.isUser == true) {
          creatorAuthId = creatorUserRow.userId;
        }
      }

      if ((creatorAuthId == null || creatorAuthId.isEmpty) &&
          creatorUserId != null &&
          creatorUserId!.isNotEmpty) {
        final userByUserId =
            await (db.select(db.appUsers)
                  ..where((t) => t.userId.equals(creatorUserId!))
                  ..where((t) => t.rowDeleted.equals(false)))
                .getSingleOrNull();
        if (userByUserId != null && userByUserId.isUser == true) {
          creatorAuthId = userByUserId.userId;
        }
      }

      if (creatorAuthId != null && creatorAuthId.isNotEmpty) {
        final submitterName = currentAssignment.name.isNotEmpty
            ? currentAssignment.name
            : (Globals.userDetails?.name ?? 'An employee');
        final taskName = taskTypeName.isNotEmpty ? ' "$taskTypeName"' : '';

        ops.add(
          SyncOp(
            tableName: 'notifications',
            type: SyncType.insert,
            description: 'Task submitted notification to creator',
            data: {
              'id': const Uuid().v4(),
              'title': 'Task Completed',
              'text':
                  'Your task$taskName has been marked as complete by $submitterName.',
              'route_page': 'tasks',
              'send_to': [creatorAuthId],
            },
          ),
        );
      }

      // Execute sync
      if (context.mounted) {
        await LocalToCloud.syncData(
          context: context,
          ops: ops,
          onPop: () {
            ToastService.show(
              'Task marked as complete',
              type: ToastType.success,
            );
            onUpdated?.call();
          },
        );
      }
    }
  }

  Future<void> _handleDelete(BuildContext context) async {
    final confirmed = await ConfirmationDialog.show(
      context: context,
      title: 'Delete Task',
      message:
          'Are you sure you want to delete this task? This action will dismiss all assigned employees and notify them.',
      confirmText: 'Delete',
      isDestructive: true,
      icon: Icons.delete_forever_rounded,
      onConfirm: () {},
    );

    if (confirmed == true) {
      if (!Globals.checkInternetWithToast()) return;

      final List<SyncOp> ops = [];

      // 1. Mark main task as deleted
      ops.add(
        SyncOp(
          tableName: 'tasks',
          type: SyncType.delete,
          description: 'Deleted task: ${task.id}',
          data: {'id': task.id},
        ),
      );

      // 2. Mark all assigned tasks as deleted
      for (final assignee in assignees) {
        if (assignee.id.isNotEmpty) {
          ops.add(
            SyncOp(
              tableName: 'assigned_task',
              type: SyncType.delete,
              description:
                  'Dismissed assignee ${assignee.name} from task ${task.id}',
              data: {'id': assignee.id},
            ),
          );
        }
      }

      // 3. Send notification to all assigned users (resolving their auth users.user_id)
      final db = AppDatabase.instance;
      final Set<String> targetUserAuthIds = {};

      // First gather existing userIds from in-memory assignees
      for (final a in assignees) {
        if (a.userId != null && a.userId!.isNotEmpty) {
          targetUserAuthIds.add(a.userId!);
        }
      }

      // For assignees whose userId was missing, fetch from AppUsers by employeeId
      final missingEmpIds = assignees
          .where(
            (a) =>
                (a.userId == null || a.userId!.isEmpty) &&
                a.employeeId.isNotEmpty,
          )
          .map((a) => a.employeeId)
          .toList();

      if (missingEmpIds.isNotEmpty) {
        final missingUsers =
            await (db.select(db.appUsers)
                  ..where((t) => t.id.isIn(missingEmpIds))
                  ..where((t) => t.rowDeleted.equals(false)))
                .get();
        for (final u in missingUsers) {
          if (u.isUser == true && u.userId != null && u.userId!.isNotEmpty) {
            targetUserAuthIds.add(u.userId!);
          }
        }
      }

      // Also query assigned_task directly by taskId to ensure no assignee is omitted
      final dbAssignedTasks =
          await (db.select(db.assignedTasks)
                ..where((t) => t.taskId.equals(task.id))
                ..where((t) => t.rowDeleted.equals(false)))
              .get();

      final dbEmpIds = dbAssignedTasks
          .map((at) => at.assignedTo)
          .whereType<String>()
          .where((id) => id.isNotEmpty)
          .toSet();

      if (dbEmpIds.isNotEmpty) {
        final dbUsers =
            await (db.select(db.appUsers)
                  ..where((t) => t.id.isIn(dbEmpIds))
                  ..where((t) => t.rowDeleted.equals(false)))
                .get();
        for (final u in dbUsers) {
          if (u.isUser == true && u.userId != null && u.userId!.isNotEmpty) {
            targetUserAuthIds.add(u.userId!);
          }
        }
      }

      // Exclude the current user deleting the task
      final currentAuthId = Globals.userDetails?.userId;
      if (currentAuthId != null && currentAuthId.isNotEmpty) {
        targetUserAuthIds.remove(currentAuthId);
      }

      if (targetUserAuthIds.isNotEmpty) {
        final deleterName = Globals.userDetails?.name ?? 'The creator';
        final taskName = taskTypeName.isNotEmpty ? ' "$taskTypeName"' : '';

        ops.add(
          SyncOp(
            tableName: 'notifications',
            type: SyncType.insert,
            description: 'Notified assignees of task deletion',
            data: {
              'id': const Uuid().v4(),
              'title': 'Task Deleted',
              'text': 'The task$taskName has been deleted by $deleterName.',
              'route_page': 'tasks',
              'send_to': targetUserAuthIds.toList(),
            },
          ),
        );
      }

      // Execute sync
      if (context.mounted) {
        await LocalToCloud.syncData(
          context: context,
          ops: ops,
          onPop: () {
            if (isModal && context.mounted) {
              Navigator.of(context).pop();
            }
            ToastService.show(
              'Task deleted successfully',
              type: ToastType.success,
            );
            onUpdated?.call();
          },
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final pc = _priorityConfig(task.taskPriority ?? 'Medium');

    // Check if should show mark as complete button
    bool shouldShowMarkComplete = false;
    if (currentUserId != task.taskCreatedBy) {
      for (final a in assignees) {
        if (a.employeeId == currentUserId && a.id.isNotEmpty) {
          if (a.status == AssignedTaskStatus.pending || a.pending == true) {
            shouldShowMarkComplete = true;
            break;
          }
        }
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Header Card
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.outline.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: colorScheme.outline.withValues(alpha: 0.8),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: pc.bg,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: pc.fg.withValues(alpha: 0.2)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(pc.icon, size: 14, color: pc.fg),
                        const SizedBox(width: 4),
                        Text(
                          (task.taskPriority ?? 'Medium').toUpperCase(),
                          style: textTheme.labelSmall?.copyWith(
                            color: pc.fg,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.6,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (currentUserId == task.taskCreatedBy) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: isOverallCompleted
                            ? Colors.green.withValues(alpha: 0.1)
                            : Colors.orange.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: isOverallCompleted
                              ? Colors.green.withValues(alpha: 0.2)
                              : Colors.orange.withValues(alpha: 0.2),
                        ),
                      ),
                      child: Text(
                        isOverallCompleted ? 'COMPLETED' : 'PENDING',
                        style: textTheme.labelSmall?.copyWith(
                          color: isOverallCompleted
                              ? Colors.green.shade700
                              : Colors.orange.shade700,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ),
                  ],
                  if (currentUserId != task.taskCreatedBy) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: isUserCompleted
                            ? Colors.green.withValues(alpha: 0.1)
                            : Colors.orange.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: isUserCompleted
                              ? Colors.green.withValues(alpha: 0.2)
                              : Colors.orange.withValues(alpha: 0.2),
                        ),
                      ),
                      child: Text(
                        userStatus.toUpperCase(),
                        style: textTheme.labelSmall?.copyWith(
                          color: isUserCompleted
                              ? Colors.green.shade700
                              : Colors.orange.shade700,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ),
                  ],
                  if (isUserRedo && currentUserId != task.taskCreatedBy) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.red.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: Colors.red.withValues(alpha: 0.2),
                        ),
                      ),
                      child: Text(
                        'REDO',
                        style: textTheme.labelSmall?.copyWith(
                          color: Colors.red.shade700,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ),
                  ],
                  const Spacer(),
                  if (currentUserId == task.taskCreatedBy) ...[
                    IconButton(
                      onPressed: () {
                        if (AppBreakpoints.isCompact(context)) {
                          showModalBottomSheet(
                            context: context,
                            isScrollControlled: true,
                            useSafeArea: true,
                            backgroundColor: Colors.transparent,
                            builder: (context) => Padding(
                              padding: EdgeInsets.only(
                                bottom: MediaQuery.of(
                                  context,
                                ).viewInsets.bottom,
                              ),
                              child: EditTask(
                                task: task,
                                assignees: assignees,
                                onUpdated: () {
                                  Navigator.pop(context);
                                  onUpdated?.call();
                                },
                              ),
                            ),
                          );
                        } else {
                          showGeneralDialog(
                            context: context,
                            barrierDismissible: true,
                            barrierLabel: '',
                            barrierColor: Colors.black54,
                            transitionDuration: const Duration(
                              milliseconds: 400,
                            ),
                            pageBuilder: (context, anim1, anim2) {
                              return Align(
                                alignment: Alignment.centerRight,
                                child: EditTask(
                                  task: task,
                                  assignees: assignees,
                                  onUpdated: () {
                                    Navigator.pop(context);
                                    onUpdated?.call();
                                  },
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
                      icon: const Icon(Icons.edit_outlined, size: 20),
                      tooltip: 'Edit Task',
                      constraints: const BoxConstraints(),
                      style: IconButton.styleFrom(
                        foregroundColor: colorScheme.primary,
                        padding: const EdgeInsets.all(6),
                      ),
                    ),

                    IconButton(
                      onPressed: () => _handleDelete(context),
                      icon: const Icon(Icons.delete_outline_rounded, size: 20),
                      tooltip: 'Delete Task',
                      constraints: const BoxConstraints(),
                      style: IconButton.styleFrom(
                        foregroundColor: colorScheme.error,
                        padding: const EdgeInsets.all(6),
                      ),
                    ),
                  ],
                  if (currentUserId != task.taskCreatedBy) ...[
                    IconButton(
                      onPressed: () {
                        if (AppBreakpoints.isCompact(context)) {
                          showModalBottomSheet(
                            context: context,
                            isScrollControlled: true,
                            useSafeArea: true,
                            backgroundColor: Colors.transparent,
                            builder: (context) => Padding(
                              padding: EdgeInsets.only(
                                bottom: MediaQuery.of(
                                  context,
                                ).viewInsets.bottom,
                              ),
                              child: AssignedTaskLog(
                                assignedTaskId: assignees.isNotEmpty
                                    ? assignees
                                          .firstWhere(
                                            (a) =>
                                                a.employeeId == currentUserId,
                                          )
                                          .id
                                    : '',
                              ),
                            ),
                          );
                        } else {
                          showGeneralDialog(
                            context: context,
                            barrierDismissible: true,
                            barrierLabel: '',
                            barrierColor: Colors.black54,
                            transitionDuration: const Duration(
                              milliseconds: 400,
                            ),
                            pageBuilder: (context, anim1, anim2) {
                              return Align(
                                alignment: Alignment.centerRight,
                                child: AssignedTaskLog(
                                  assignedTaskId: assignees.isNotEmpty
                                      ? assignees
                                            .firstWhere(
                                              (a) =>
                                                  a.employeeId == currentUserId,
                                            )
                                            .id
                                      : '',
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
                      icon: const Icon(Icons.history_rounded, size: 20),
                      tooltip: 'Task Logs',
                      constraints: const BoxConstraints(),
                      style: IconButton.styleFrom(
                        foregroundColor: colorScheme.primary,
                        padding: const EdgeInsets.all(6),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 16),
              Text(
                taskTypeName,
                style: textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: colorScheme.onSurface,
                  height: 1.3,
                ),
              ),
              const SizedBox(height: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (task.taskCreatedBy != currentUserId) ...[
                    Builder(
                      builder: (context) {
                        final myAssignment = assignees
                            .where(
                              (a) =>
                                  a.employeeId == currentUserId &&
                                  a.id.isNotEmpty,
                            )
                            .toList();

                        String? expectedDateText;
                        if (myAssignment.isNotEmpty &&
                            myAssignment.first.expectedSubmissionDate != null) {
                          try {
                            final dateTime = DateTime.parse(
                              myAssignment.first.expectedSubmissionDate!,
                            );
                            expectedDateText =
                                '${dateTime.day}/${dateTime.month}/${dateTime.year}';
                          } catch (_) {
                            expectedDateText =
                                myAssignment.first.expectedSubmissionDate;
                          }
                        }

                        if (expectedDateText == null) {
                          return const SizedBox.shrink();
                        }

                        return Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.schedule_rounded,
                              size: 14,
                              color: colorScheme.onSurface.withValues(
                                alpha: 0.45,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Expected Submission: $expectedDateText',
                              style: textTheme.labelMedium?.copyWith(
                                color: colorScheme.onSurface.withValues(
                                  alpha: 0.55,
                                ),
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 8),
                  ],
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.person_outline_rounded,
                        size: 14,
                        color: colorScheme.onSurface.withValues(alpha: 0.45),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'Created By: ${createdBy ?? 'N/A'}',
                        style: textTheme.labelMedium?.copyWith(
                          color: colorScheme.onSurface.withValues(alpha: 0.55),
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),

        // Case Details Card (Moved here)
        if (caseItem != null) ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest.withValues(alpha: 1),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: colorScheme.outline.withValues(alpha: 0.8),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.blue.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    caseItem!.caseNumber ?? 'N/A',
                    style: textTheme.labelSmall?.copyWith(
                      color: Colors.blue.shade700,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          applicantName ?? 'N/A',
                          style: textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: colorScheme.onSurface,
                          ),
                        ),
                        if (caseItem!.courtProceeding == 'Applicant') ...[
                          const SizedBox(width: 4),
                          Icon(
                            Icons.star_rounded,
                            size: 14,
                            color: Colors.amber.shade700,
                          ),
                        ],
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text(
                        'vs',
                        style: textTheme.labelSmall?.copyWith(
                          color: colorScheme.onSurface.withValues(alpha: 0.5),
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          respondentName ?? 'N/A',
                          style: textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: colorScheme.onSurface,
                          ),
                        ),
                        if (caseItem!.courtProceeding == 'Respondent') ...[
                          const SizedBox(width: 4),
                          Icon(
                            Icons.star_rounded,
                            size: 14,
                            color: Colors.amber.shade700,
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
        ],

        // Task Description
        if (task.taskDetails != null && task.taskDetails!.isNotEmpty) ...[
          Text(
            'Task Description',
            style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: colorScheme.outline.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: colorScheme.outline.withValues(alpha: 0.8),
              ),
            ),
            child: Text(
              task.taskDetails!,
              style: textTheme.bodyMedium?.copyWith(height: 1.5),
            ),
          ),
          const SizedBox(height: 24),
        ],

        // Mark as Complete Button (only for non-creators who have pending tasks)
        if (shouldShowMarkComplete) ...[
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: () => _handleMarkComplete(context),
              icon: const Icon(Icons.check_circle_outline_rounded, size: 20),
              label: const Text(
                'Mark as Complete',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.green.shade600,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                elevation: 0,
              ),
            ),
          ),
          const SizedBox(height: 24),
        ],

        // Submission Details (only for non-creators who have submitted)
        if (currentUserId != task.taskCreatedBy) ...[
          () {
            // Find current user's assignment
            final myAssignment = assignees
                .where((a) => a.employeeId == currentUserId && a.id.isNotEmpty)
                .toList();

            if (myAssignment.isEmpty) return const SizedBox.shrink();

            final assignment = myAssignment.first;
            final hasSubmission =
                assignment.submissionDate != null ||
                (assignment.submissionMessage != null &&
                    assignment.submissionMessage!.isNotEmpty);

            if (!hasSubmission) return const SizedBox.shrink();

            String? formattedDate;
            if (assignment.submissionDate != null) {
              try {
                final dateTime = DateTime.parse(assignment.submissionDate!);
                formattedDate =
                    '${dateTime.day}/${dateTime.month}/${dateTime.year} at ${dateTime.hour.toString().padLeft(2, '0')}:${dateTime.minute.toString().padLeft(2, '0')}';
              } catch (_) {
                formattedDate = assignment.submissionDate;
              }
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.green.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: Colors.green.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (formattedDate != null) ...[
                        Row(
                          children: [
                            Icon(
                              Icons.check_circle_outline_rounded,
                              size: 16,
                              color: Colors.green.shade700,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Submitted on $formattedDate',
                              style: textTheme.labelMedium?.copyWith(
                                color: Colors.green.shade700,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                        if (assignment.submissionMessage != null &&
                            assignment.submissionMessage!.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Divider(
                            height: 1,
                            color: Colors.green.shade700.withValues(alpha: 0.3),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            assignment.submissionMessage!,
                            style: textTheme.bodyMedium?.copyWith(height: 1.5),
                          ),
                        ],
                      ] else if (assignment.submissionMessage != null &&
                          assignment.submissionMessage!.isNotEmpty) ...[
                        Text(
                          assignment.submissionMessage!,
                          style: textTheme.bodyMedium?.copyWith(height: 1.5),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 24),
              ],
            );
          }(),
        ],

        // Redo Details (only for non-creators who have redo)
        if (currentUserId != task.taskCreatedBy) ...[
          Builder(
            builder: (context) {
              final myAssignment = assignees
                  .where(
                    (a) => a.employeeId == currentUserId && a.id.isNotEmpty,
                  )
                  .toList();

              if (myAssignment.isEmpty) return const SizedBox.shrink();

              final assignment = myAssignment.first;

              if (!assignment.redo) return const SizedBox.shrink();

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.red.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: Colors.red.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.replay_rounded,
                              size: 16,
                              color: Colors.red.shade700,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Redo Reason',
                              style: textTheme.labelMedium?.copyWith(
                                color: Colors.red.shade700,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                        if (assignment.redoReason != null &&
                            assignment.redoReason!.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Divider(
                            height: 1,
                            color: Colors.red.shade700.withValues(alpha: 0.3),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            assignment.redoReason!,
                            style: textTheme.bodyMedium?.copyWith(height: 1.5),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                ],
              );
            },
          ),
        ],

        // Assigned Employees
        if (task.taskCreatedBy == currentUserId) ...[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Assigned Employees',
                style: textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              ElevatedButton.icon(
                onPressed: () {
                  if (AppBreakpoints.isCompact(context)) {
                    showModalBottomSheet(
                      context: context,
                      isScrollControlled: true,
                      useSafeArea: true,
                      enableDrag: false,
                      builder: (context) {
                        return SizedBox(
                          height: MediaQuery.of(context).size.height * 0.9,
                          child: AddMoreEmployee(
                            task: task,
                            onCreated: () {
                              // Let parent handle refresh if necessary
                            },
                          ),
                        );
                      },
                    );
                  } else {
                    showGeneralDialog(
                      context: context,
                      barrierDismissible: true,
                      barrierLabel: 'Add More Employees',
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
                              child: AddMoreEmployee(
                                task: task,
                                onCreated: () {
                                  // Let parent handle refresh if necessary
                                },
                              ),
                            ),
                          ),
                        );
                      },
                      transitionBuilder:
                          (context, animation, secondaryAnimation, child) {
                            return SlideTransition(
                              position:
                                  Tween<Offset>(
                                    begin: const Offset(1, 0),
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
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text(
                  'Add More',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: colorScheme.primary,
                  foregroundColor: colorScheme.onPrimary,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  elevation: 0,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (assignees.isEmpty)
            Text('No assignees', style: textTheme.bodyMedium)
          else
            Column(
              children: assignees.map((emp) {
                return AssignedEmployeeDetailCard(
                  entry: emp,
                  taskName: taskTypeName,
                );
              }).toList(),
            ),
        ],
      ],
    );
  }
}

class CapitalizeSentencesFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.isEmpty) {
      return newValue;
    }

    final String text = newValue.text;
    final StringBuffer result = StringBuffer();
    bool capitalizeNext = true;

    for (int i = 0; i < text.length; i++) {
      final String char = text[i];
      if (capitalizeNext && RegExp(r'[a-z]').hasMatch(char)) {
        result.write(char.toUpperCase());
        capitalizeNext = false;
      } else {
        result.write(char);
        if (char == '.' || char == '!' || char == '?') {
          capitalizeNext = true;
        } else if (char.trim().isNotEmpty && capitalizeNext) {
          capitalizeNext = false;
        }
      }
    }

    return newValue.copyWith(
      text: result.toString(),
      selection: newValue.selection,
    );
  }
}
