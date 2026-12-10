import 'dart:convert';

import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import '../../../Global/toast/toast_service.dart';
import '../../../Global/widgets/custom_textfield.dart';
import '../../../Global/Components/confirmation_dialog.dart';
import '../../../database/database.dart';
import '../../../database/local_to_cloud.dart';
import '../../../services/globals.dart';

class RedoTask extends StatefulWidget {
  final String assignedTaskId;
  final VoidCallback? onSubmitted;

  const RedoTask({super.key, required this.assignedTaskId, this.onSubmitted});

  @override
  State<RedoTask> createState() => _RedoTaskState();
}

class _RedoTaskState extends State<RedoTask> {
  final _formKey = GlobalKey<FormState>();
  final _redoReasonController = TextEditingController();

  DateTime? _submissionDateTime;
  bool _isSaving = false;

  @override
  void dispose() {
    _redoReasonController.dispose();
    super.dispose();
  }

  bool _checkHasChanges() {
    return _redoReasonController.text.isNotEmpty || _submissionDateTime != null;
  }

  /// Show date and time picker for submission date
  Future<void> _pickSubmissionDateTime(BuildContext context) async {
    // Pick date first
    final DateTime? pickedDate = await showDatePicker(
      context: context,
      initialDate: _submissionDateTime ?? DateTime.now(),
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );

    if (pickedDate == null || !mounted) return;

    // Pick time
    final TimeOfDay? pickedTime = await showTimePicker(
      context: this.context,
      initialTime: TimeOfDay.fromDateTime(
        _submissionDateTime ?? DateTime.now(),
      ),
    );

    if (pickedTime == null || !mounted) return;

    // Combine date and time
    final DateTime combinedDateTime = DateTime(
      pickedDate.year,
      pickedDate.month,
      pickedDate.day,
      pickedTime.hour,
      pickedTime.minute,
    );

    setState(() {
      _submissionDateTime = combinedDateTime;
    });
  }

  Future<void> _handleSave() async {
    if (!Globals.checkInternetWithToast()) return;

    // Trigger form validation
    final isValid = _formKey.currentState?.validate() ?? false;
    setState(() {});

    if (!isValid) {
      ToastService.show(
        'Please fill all required fields correctly',
        type: ToastType.error,
      );
      return;
    }

    if (_submissionDateTime == null) {
      ToastService.show(
        'Please select expected submission date and time',
        type: ToastType.error,
      );
      return;
    }

    setState(() => _isSaving = true);

    try {
      final db = AppDatabase.instance;

      // Fetch current assigned task to get taskId and assignedTo
      final assignedTask = await (db.select(
        db.assignedTasks,
      )..where((t) => t.id.equals(widget.assignedTaskId))).getSingle();

      // Fetch task details for notification text
      final task = await (db.select(
        db.appTasks,
      )..where((t) => t.id.equals(assignedTask.taskId ?? ''))).getSingle();

      // Fetch assignee details to get their userId (Supabase UUID)
      final assignee = await (db.select(
        db.appUsers,
      )..where((t) => t.id.equals(assignedTask.assignedTo ?? ''))).getSingle();

      final user = Globals.userDetails;
      if (user == null) {
        throw Exception('User not found');
      }

      final expectedSubmissionDateUtc = _submissionDateTime!.toUtc();
      final redoReason = _redoReasonController.text.trim();

      // Build updated logs list — append a new redo log entry
      final existingLogsRaw = assignedTask.logs;
      List<dynamic> existingLogs = [];
      if (existingLogsRaw != null && existingLogsRaw.isNotEmpty) {
        try {
          final decoded = jsonDecode(existingLogsRaw);
          if (decoded is List) existingLogs = decoded;
        } catch (_) {}
      }
      existingLogs.add({
        'status': 'pending',
        'redo': true,
        'actual_submitted_date': null,
        'expected_submission_date': expectedSubmissionDateUtc.toIso8601String(),
        'redo_reason': redoReason,
        'submission_message': null,
        'log_action_date': DateTime.now().toUtc().toIso8601String(),
      });
      final updatedLogs = jsonEncode(existingLogs);

      final ops = <SyncOp>[
        SyncOp(
          tableName: 'assigned_task',
          type: SyncType.update,
          description: 'Marked task for redo',
          data: {
            'id': widget.assignedTaskId,
            'redo': true,
            'submitted': false,
            'pending': true,
            'expected_submission_date': expectedSubmissionDateUtc
                .toIso8601String(),
            'redo_reason': redoReason,
            'actual_submitted_date': null, // Clear submission date
            'submission_message': null, // Clear submission message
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
        final reviewerName = user.name ?? 'Reviewer';
        final reasonPart = redoReason.isNotEmpty ? ' Reason: $redoReason' : '';

        ops.add(
          SyncOp(
            tableName: 'notifications',
            type: SyncType.insert,
            description: 'Redo task notification',
            data: {
              'id': const Uuid().v4(),
              'title': 'Task Redo Requested',
              'text':
                  'A redo has been requested for the task "$taskName" by $reviewerName.$reasonPart',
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
            'Redo request submitted successfully',
            type: ToastType.success,
          );
          widget.onSubmitted?.call();
        },
      );
    } catch (e) {
      if (!mounted) return;
      ToastService.show(
        'Failed to submit redo request: $e',
        type: ToastType.error,
      );
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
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
          message:
              'Are you sure you want to discard this form? All entered data will be lost.',
          confirmText: 'Discard',
          isDestructive: true,
          icon: Icons.delete_outline_rounded,
          onConfirm: () => Navigator.pop(context),
        );
      },
      child: SafeArea(
        child: Container(
          width: isCompact ? double.infinity : 500,
          constraints: BoxConstraints(
            maxWidth: isCompact ? double.infinity : 500,
          ),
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
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 16,
                ),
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
                            Icons.refresh_rounded,
                            color: colorScheme.primary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          'Redo Task',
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
                          message:
                              'Are you sure you want to discard this form? All entered data will be lost.',
                          confirmText: 'Discard',
                          isDestructive: true,
                          icon: Icons.delete_outline_rounded,
                          onConfirm: () => Navigator.pop(context),
                        );
                      },
                      icon: const Icon(Icons.close_rounded),
                      style: IconButton.styleFrom(
                        hoverColor: colorScheme.error.withValues(alpha: 0.1),
                      ),
                    ),
                  ],
                ),
              ),

              // Scrollable body
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Redo Reason Textfield
                        CustomTextField(
                          controller: _redoReasonController,
                          title: 'Redo Reason',
                          hintText: 'Enter reason for redo',
                          validate: true,
                          isRequired: true,
                          capitalization: TextCapitalization.sentences,
                          autocorrect: true,
                          enableSuggestions: true,
                          minLines: 3,
                          maxLines: 6,
                          fillColor: colorScheme.outline.withValues(alpha: 0.8),
                        ),
                        const SizedBox(height: 16),

                        // Submission Date & Time
                        InkWell(
                          onTap: () => _pickSubmissionDateTime(context),
                          borderRadius: BorderRadius.circular(12),
                          mouseCursor: SystemMouseCursors.click,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              color: colorScheme.outline.withValues(alpha: 0.8),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: colorScheme.outline.withValues(
                                  alpha: 0.5,
                                ),
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.event_note_rounded,
                                  color: colorScheme.primary,
                                  size: 20,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      RichText(
                                        text: TextSpan(
                                          text: 'New Submission Date & Time',
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                fontWeight: FontWeight.bold,
                                                color: colorScheme.onSurface
                                                    .withValues(alpha: 0.7),
                                              ),
                                          children: [
                                            TextSpan(
                                              text: ' *',
                                              style: TextStyle(
                                                color: colorScheme.error,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        _submissionDateTime != null
                                            ? DateFormat(
                                                'EEEE, MMM d, y - h:mm a',
                                              ).format(_submissionDateTime!)
                                            : 'Select submission date and time',
                                        style: theme.textTheme.bodyMedium
                                            ?.copyWith(
                                              color: _submissionDateTime == null
                                                  ? colorScheme.onSurface
                                                        .withValues(alpha: 0.5)
                                                  : colorScheme.onSurface,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (_submissionDateTime != null) ...[
                                  const SizedBox(width: 8),
                                  IconButton(
                                    onPressed: () {
                                      setState(() {
                                        _submissionDateTime = null;
                                      });
                                    },
                                    icon: Icon(
                                      Icons.clear_rounded,
                                      size: 18,
                                      color: colorScheme.error,
                                    ),
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Footer
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 16,
                ),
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
                      elevation: 0,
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
                            'Submit Redo Request',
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
