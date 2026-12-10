import 'dart:convert';

import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import '../../../Global/toast/toast_service.dart';
import '../../../Global/Components/confirmation_dialog.dart';
import '../../../database/database.dart';
import '../../../database/local_to_cloud.dart';
import '../../../services/globals.dart';

class RescheduleTask extends StatefulWidget {
  final String assignedTaskId;
  final VoidCallback? onSubmitted;

  const RescheduleTask({
    super.key,
    required this.assignedTaskId,
    this.onSubmitted,
  });

  @override
  State<RescheduleTask> createState() => _RescheduleTaskState();
}

class _RescheduleTaskState extends State<RescheduleTask> {
  DateTime? _newSubmissionDateTime;
  bool _isSaving = false;

  bool _checkHasChanges() {
    return _newSubmissionDateTime != null;
  }

  Future<void> _pickSubmissionDateTime() async {
    final DateTime? pickedDate = await showDatePicker(
      context: context,
      initialDate: _newSubmissionDateTime ?? DateTime.now(),
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );

    if (pickedDate == null) return;
    if (!mounted) return;

    final TimeOfDay? pickedTime = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(
        _newSubmissionDateTime ?? DateTime.now(),
      ),
    );

    if (pickedTime == null) return;
    if (!mounted) return;

    final DateTime combinedDateTime = DateTime(
      pickedDate.year,
      pickedDate.month,
      pickedDate.day,
      pickedTime.hour,
      pickedTime.minute,
    );

    setState(() {
      _newSubmissionDateTime = combinedDateTime;
    });
  }

  Future<void> _handleSave() async {
    if (!Globals.checkInternetWithToast()) return;

    if (_newSubmissionDateTime == null) {
      ToastService.show(
        'Please select a new submission date and time',
        type: ToastType.error,
      );
      return;
    }

    setState(() => _isSaving = true);

    try {
      final db = AppDatabase.instance;

      final assignedTask = await (db.select(
        db.assignedTasks,
      )..where((t) => t.id.equals(widget.assignedTaskId))).getSingle();

      final task = await (db.select(
        db.appTasks,
      )..where((t) => t.id.equals(assignedTask.taskId ?? ''))).getSingle();

      final assignee = await (db.select(
        db.appUsers,
      )..where((t) => t.id.equals(assignedTask.assignedTo ?? ''))).getSingle();

      final user = Globals.userDetails;
      if (user == null) throw Exception('User not found');

      final newDateUtc = _newSubmissionDateTime!.toUtc();
      final nowUtc = DateTime.now().toUtc();

      // Build updated logs list
      final existingLogsRaw = assignedTask.logs;
      List<dynamic> existingLogs = [];
      if (existingLogsRaw != null && existingLogsRaw.isNotEmpty) {
        try {
          final decoded = jsonDecode(existingLogsRaw);
          if (decoded is List) existingLogs = decoded;
        } catch (_) {}
      }

      existingLogs.add({
        'status': _statusToString(assignedTask),
        'new_submission_date': newDateUtc.toIso8601String(),
        'expected_submission_date': assignedTask.expectedSubmissionDate
            ?.toIso8601String(),
        'log_action_date': nowUtc.toIso8601String(),
        'message': 'Task rescheduled',
      });

      final updatedLogs = jsonEncode(existingLogs);

      final ops = <SyncOp>[
        SyncOp(
          tableName: 'assigned_task',
          type: SyncType.update,
          description: 'Rescheduled task',
          data: {
            'id': widget.assignedTaskId,
            'expected_submission_date': newDateUtc.toIso8601String(),
            'logs': updatedLogs,
          },
        ),
      ];

      // Create notification for the assigned user (using auth users.user_id)
      String taskName = task.taskDetails ?? '';
      if (taskName.isEmpty && (task.taskType ?? '').isNotEmpty) {
        taskName = task.taskType!;
      }
      if (taskName.isEmpty) taskName = 'Task';

      final assigneeAuthId = assignee.userId;
      if (assigneeAuthId != null &&
          assigneeAuthId.isNotEmpty &&
          assignee.isUser == true) {
        final reschedulerName = user.name ?? 'Manager';
        final formattedDate = DateFormat(
          'dd MMM yyyy, hh:mm a',
        ).format(_newSubmissionDateTime!);

        ops.add(
          SyncOp(
            tableName: 'notifications',
            type: SyncType.insert,
            description: 'Task rescheduled notification',
            data: {
              'id': const Uuid().v4(),
              'title': 'Task Rescheduled',
              'text':
                  'Your task "$taskName" has been rescheduled to $formattedDate by $reschedulerName.',
              'route_page': 'tasks',
              'send_to': [assigneeAuthId],
            },
          ),
        );
      }

      if (!mounted) return;
      await LocalToCloud.syncData(
        context: context,
        ops: ops,
        onPop: () {
          if (!mounted) return;
          ToastService.show(
            'Task rescheduled successfully',
            type: ToastType.success,
          );
          widget.onSubmitted?.call();
        },
      );
    } catch (e) {
      if (!mounted) return;
      ToastService.show('Failed to reschedule task: $e', type: ToastType.error);
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  String _statusToString(AssignedTask a) {
    if (a.redo) return 'redo';
    if (a.submitted) return 'submitted';
    if (a.pending) return 'pending';
    return 'in_progress';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isCompact = AppBreakpoints.isCompact(context);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (!_checkHasChanges()) {
          Navigator.pop(context);
          return;
        }
        ConfirmationDialog.show(
          context: context,
          title: 'Discard Changes?',
          message: 'Are you sure you want to discard changes?',
          confirmText: 'Discard',
          isDestructive: true,
          onConfirm: () => Navigator.pop(context),
        );
      },
      child: SafeArea(
        child: Container(
          width: isCompact ? double.infinity : 500,
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: !isCompact
                ? const BorderRadius.only(
                    topLeft: Radius.circular(12),
                    bottomLeft: Radius.circular(12),
                  )
                : const BorderRadius.only(
                    topLeft: Radius.circular(12),
                    topRight: Radius.circular(12),
                  ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: colorScheme.outline.withValues(alpha: 0.6),
                    ),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: colorScheme.primary.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Icon(
                            Icons.calendar_month_rounded,
                            color: colorScheme.primary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          'Reschedule Task',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    IconButton(
                      onPressed: () {
                        if (!_checkHasChanges()) {
                          Navigator.pop(context);
                          return;
                        }
                        ConfirmationDialog.show(
                          context: context,
                          title: 'Discard Changes?',
                          message: 'Are you sure you want to discard changes?',
                          confirmText: 'Discard',
                          isDestructive: true,
                          onConfirm: () => Navigator.pop(context),
                        );
                      },
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),

              // Body
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      InkWell(
                        onTap: _pickSubmissionDateTime,
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: colorScheme.outline.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: colorScheme.outline.withValues(alpha: 0.3),
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.event_note_rounded,
                                color: colorScheme.primary,
                                size: 24,
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'New Submission Date & Time',
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.bold,
                                            color: colorScheme.onSurface
                                                .withValues(alpha: 0.7),
                                          ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      _newSubmissionDateTime != null
                                          ? DateFormat(
                                              'EEEE, MMM d, y - h:mm a',
                                            ).format(_newSubmissionDateTime!)
                                          : 'Select new date and time',
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            color:
                                                _newSubmissionDateTime == null
                                                ? colorScheme.onSurface
                                                      .withValues(alpha: 0.5)
                                                : colorScheme.onSurface,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // Footer
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(
                      color: colorScheme.outline.withValues(alpha: 0.6),
                    ),
                  ),
                ),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _isSaving ? null : _handleSave,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: colorScheme.primary,
                      foregroundColor: colorScheme.onPrimary,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: _isSaving
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              color: Colors.white,
                              strokeWidth: 2,
                            ),
                          )
                        : const Text(
                            'Reschedule',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
