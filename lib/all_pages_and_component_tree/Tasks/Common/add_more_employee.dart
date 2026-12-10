import 'dart:convert';
import 'package:drift/drift.dart' hide Column;

import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../../Global/Components/adaptive_profile_avatar.dart';
import '../../../Global/functions/task_assignees.dart';
import '../../../Global/toast/toast_service.dart';
import '../../../Global/widgets/multiselect_dropdown.dart';
import '../../../services/globals.dart';
import '../../../database/local_to_cloud.dart';
import '../../../database/database.dart';
import '../../../Global/Components/confirmation_dialog.dart';

class AddMoreEmployee extends StatefulWidget {
  final AppTask task;
  final VoidCallback? onCreated;

  const AddMoreEmployee({super.key, required this.task, this.onCreated});

  @override
  State<AddMoreEmployee> createState() => _AddMoreEmployeeState();
}

class _AddMoreEmployeeState extends State<AddMoreEmployee> {
  final _formKey = GlobalKey<FormState>();

  // Assignees (Multiple)
  List<String> _selectedAssigneeIds = [];
  List<AppUser> _availableAssignees = [];
  bool _loadingAssignees = false;

  // Task Priority
  String? _selectedPriority;

  // Submission Date & Time
  DateTime? _submissionDateTime;

  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _selectedPriority = widget.task.taskPriority;
    if (widget.task.dueDate != null) {
      _submissionDateTime = widget.task.dueDate?.toLocal();
    }
    _loadAssignees();
  }

  Future<void> _loadAssignees() async {
    setState(() => _loadingAssignees = true);
    try {
      final db = AppDatabase.instance;
      final firmId = Globals.firmDetails?.id;
      final currentUserId = Globals.userDetails?.id;

      if (firmId != null && currentUserId != null) {
        // Get existing assignees for this task
        final existingAssignments =
            await (db.select(db.assignedTasks)..where(
                  (t) =>
                      t.taskId.equals(widget.task.id) &
                      t.rowDeleted.equals(false),
                ))
                .get();
        final existingAssigneeIds = existingAssignments
            .map((e) => e.assignedTo)
            .toSet();

        // Get current user to check their hierarchy
        final currentUser =
            await (db.select(db.appUsers)
                  ..where(
                    (t) =>
                        t.id.equals(currentUserId) & t.rowDeleted.equals(false),
                  )
                  ..limit(1))
                .getSingleOrNull();

        // Every firm member (even without a login / terminated): they keep
        // the hierarchy connected; resolveAssignableUsers filters them out.
        final allUsers =
            await (db.select(db.appUsers)..where(
                  (t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false),
                ))
                .get();

        // Everyone below the current user in the hierarchy who can take a task.
        final List<AppUser> childEmployees = currentUser == null
            ? []
            : resolveAssignableUsers(
                firmUsers: allUsers,
                currentUser: currentUser,
              );

        // Filter out already assigned users
        final filteredEmployees = childEmployees
            .where((u) => !existingAssigneeIds.contains(u.id))
            .toList();

        if (mounted) {
          setState(() => _availableAssignees = filteredEmployees);
        }
      }
    } catch (e) {
      debugPrint('Error loading assignees: $e');
    } finally {
      if (mounted) {
        setState(() => _loadingAssignees = false);
      }
    }
  }

  Future<void> _pickSubmissionDateTime(BuildContext context) async {
    final DateTime? pickedDate = await showDatePicker(
      context: context,
      initialDate: _submissionDateTime ?? DateTime.now(),
      firstDate: DateTime.now().subtract(const Duration(days: 1)),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );

    if (pickedDate == null || !mounted) return;

    final TimeOfDay? pickedTime = await showTimePicker(
      context: this.context,
      initialTime: TimeOfDay.fromDateTime(
        _submissionDateTime ?? DateTime.now(),
      ),
    );

    if (pickedTime == null || !mounted) return;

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

  bool _checkHasChanges() {
    return _selectedAssigneeIds.isNotEmpty ||
        _selectedPriority != widget.task.taskPriority ||
        (_submissionDateTime != null &&
            _submissionDateTime!.toUtc() != widget.task.dueDate?.toUtc());
  }

  Future<void> _handleSave() async {
    if (!Globals.checkInternetWithToast()) return;

    final isValid = _formKey.currentState?.validate() ?? false;
    setState(() {});

    if (!isValid) {
      ToastService.show(
        'Please fill all required fields correctly',
        type: ToastType.error,
      );
      return;
    }

    if (_selectedAssigneeIds.isEmpty) {
      ToastService.show(
        'Please assign the task to at least one person',
        type: ToastType.error,
      );
      return;
    }
    if (_selectedPriority == null) {
      ToastService.show('Please select a task priority', type: ToastType.error);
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
      final firmId = Globals.firmDetails?.id;
      if (firmId == null) throw Exception('Firm ID not found');

      final user = Globals.userDetails;
      if (user == null) throw Exception('User not found');

      if (!mounted) return;
      final expectedSubmissionDateUtc = _submissionDateTime!.toUtc();

      final ops = <SyncOp>[];

      // Update task priority and due date if changed
      if (_selectedPriority != widget.task.taskPriority ||
          expectedSubmissionDateUtc != widget.task.dueDate?.toUtc()) {
        ops.add(
          SyncOp(
            tableName: 'tasks',
            type: SyncType.update,
            description: 'Updated task priority and due date',
            data: {
              'id': widget.task.id,
              'task_priority': _selectedPriority,
              'due_date': expectedSubmissionDateUtc.toIso8601String(),
            },
          ),
        );
      }

      for (final assigneeId in _selectedAssigneeIds) {
        final initialLog = jsonEncode([
          {
            'status': 'pending',
            'redo': false,
            'actual_submitted_date': null,
            'expected_submission_date': expectedSubmissionDateUtc
                .toIso8601String(),
            'redo_reason': null,
            'submission_message': null,
            'log_action_date': DateTime.now().toUtc().toIso8601String(),
          },
        ]);
        ops.add(
          SyncOp(
            tableName: 'assigned_task',
            type: SyncType.insert,
            description: 'Assigned task to new user',
            data: {
              'id': const Uuid().v4(),
              'firm_id': firmId,
              'task_id': widget.task.id,
              'assigned_to': assigneeId,
              'expected_submission_date': expectedSubmissionDateUtc
                  .toIso8601String(),
              'pending': true,
              'submitted': false,
              'redo': false,
              'row_deleted': false,
              'logs': initialLog,
            },
          ),
        );
      }

      final notificationRecipients = _selectedAssigneeIds
          .map((id) {
            final assignee = _availableAssignees.firstWhere((u) => u.id == id);
            return assignee.userId;
          })
          .whereType<String>()
          .toList();

      if (notificationRecipients.isNotEmpty) {
        ops.add(
          SyncOp(
            tableName: 'notifications',
            type: SyncType.insert,
            description: 'Created task assignment notification',
            data: {
              'id': const Uuid().v4(),
              'title': 'New Task Assigned',
              'text':
                  'You have been assigned a task by ${user.name ?? 'Employee'}.',
              'route_page': 'tasks',
              'send_to': notificationRecipients,
            },
          ),
        );
      }

      await LocalToCloud.syncData(
        context: context,
        ops: ops,
        onPop: () {
          Navigator.of(context).pop();
          ToastService.show(
            'Employees added successfully',
            type: ToastType.success,
          );
          widget.onCreated?.call();
        },
      );
    } catch (e) {
      if (!mounted) return;
      ToastService.show('Failed to add employees: $e', type: ToastType.error);
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Widget _buildPriorityChips(
    BuildContext context,
    ColorScheme colorScheme,
    ThemeData theme,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RichText(
          text: TextSpan(
            text: 'Task Priority',
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurface.withValues(alpha: 0.7),
            ),
            children: const [
              TextSpan(
                text: ' *',
                style: TextStyle(color: Colors.red),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _buildPriorityChip(
              context,
              colorScheme,
              theme,
              'Routine',
              Icons.schedule_outlined,
              Colors.blue,
            ),
            _buildPriorityChip(
              context,
              colorScheme,
              theme,
              'Standard',
              Icons.work_outline,
              Colors.teal,
            ),
            _buildPriorityChip(
              context,
              colorScheme,
              theme,
              'Urgent',
              Icons.priority_high_outlined,
              Colors.orange,
            ),
            _buildPriorityChip(
              context,
              colorScheme,
              theme,
              'Critical',
              Icons.error_outline,
              Colors.red,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildPriorityChip(
    BuildContext context,
    ColorScheme colorScheme,
    ThemeData theme,
    String priority,
    IconData icon,
    Color color,
  ) {
    final isSelected = _selectedPriority == priority;
    return FilterChip(
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 16,
            color: isSelected ? color : colorScheme.onSurface,
          ),
          const SizedBox(width: 4),
          Text(priority, style: TextStyle(color: isSelected ? color : null)),
        ],
      ),
      selected: isSelected,
      onSelected: (selected) {
        setState(() {
          _selectedPriority = selected ? priority : null;
        });
      },
      selectedColor: color.withValues(alpha: 0.2),
      checkmarkColor: color,
      side: BorderSide(
        color: isSelected ? color : colorScheme.outline.withValues(alpha: 0.5),
      ),
    );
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
                            Icons.person_add_rounded,
                            color: colorScheme.primary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          'Add More Employees',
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

              // Body
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Assignment & Priority Section
                        ...[
                          if (_loadingAssignees)
                            const Center(
                              child: Padding(
                                padding: EdgeInsets.all(16),
                                child: CircularProgressIndicator(),
                              ),
                            )
                          else if (_availableAssignees.isEmpty)
                            const Center(
                              child: Padding(
                                padding: EdgeInsets.all(16),
                                child: Text(
                                  'No more employees available to assign.',
                                ),
                              ),
                            )
                          else
                            MultiSelectDropdown<String>(
                              selectedValues: _selectedAssigneeIds,
                              title: 'Assign Task To',
                              hintText: 'Select assignees',
                              isRequired: true,
                              showSearch: true,
                              searchHintText: 'Search assignees...',
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                              menuMaxHeight: 400,
                              displayStringForOption: (userId) {
                                final user = _availableAssignees.firstWhere(
                                  (u) => u.id == userId,
                                  orElse: () => AppUser(
                                    id: '',
                                    createdAt: DateTime.now(),
                                    rowDeleted: false,
                                    terminated: false,
                                    hasEnrolementNo: false,
                                    adminAdvocate: false,
                                    firmCreated: false,
                                    userDetailsCreated: false,
                                    employeeFirstLogin: false,
                                    emailVerifiedForEmp: false,
                                  ),
                                );
                                return user.name ?? 'Unknown';
                              },
                              chipBuilder: (userId) {
                                final user = _availableAssignees.firstWhere(
                                  (u) => u.id == userId,
                                  orElse: () => AppUser(
                                    id: '',
                                    createdAt: DateTime.now(),
                                    rowDeleted: false,
                                    terminated: false,
                                    hasEnrolementNo: false,
                                    adminAdvocate: false,
                                    firmCreated: false,
                                    userDetailsCreated: false,
                                    employeeFirstLogin: false,
                                    emailVerifiedForEmp: false,
                                  ),
                                );
                                return Chip(
                                  avatar: AdaptiveProfileAvatar(
                                    imageUrl: user.userImage,
                                    name: user.name ?? 'User',
                                    radius: 11,
                                    borderWidth: 1,
                                  ),
                                  label: Text(
                                    user.name ?? 'Unknown',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colorScheme.onPrimaryContainer,
                                    ),
                                  ),
                                  deleteIcon: Icon(
                                    Icons.close,
                                    size: 16,
                                    color: colorScheme.onPrimaryContainer,
                                  ),
                                  onDeleted: () {
                                    setState(() {
                                      _selectedAssigneeIds.remove(userId);
                                    });
                                  },
                                  backgroundColor: colorScheme.primaryContainer,
                                  padding: EdgeInsets.zero,
                                  materialTapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  visualDensity: VisualDensity.compact,
                                );
                              },
                              items: _availableAssignees.map((user) {
                                return DropdownMenuItem<String>(
                                  value: user.id,
                                  child: Row(
                                    children: [
                                      AdaptiveProfileAvatar(
                                        imageUrl: user.userImage,
                                        name: user.name ?? 'User',
                                        radius: 14,
                                        borderWidth: 1,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          user.name ?? 'Unknown',
                                          style: theme.textTheme.bodyMedium
                                              ?.copyWith(
                                                fontWeight: FontWeight.w500,
                                              ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }).toList(),
                              onChanged: (newSelection) {
                                setState(() {
                                  _selectedAssigneeIds = newSelection;
                                });
                              },
                            ),
                          const SizedBox(height: 16),

                          _buildPriorityChips(context, colorScheme, theme),
                          const SizedBox(height: 16),

                          InkWell(
                            onTap: () => _pickSubmissionDateTime(context),
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                              decoration: BoxDecoration(
                                color: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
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
                                            text: 'Submission Date & Time',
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
                                                color:
                                                    _submissionDateTime == null
                                                    ? colorScheme.onSurface
                                                          .withValues(
                                                            alpha: 0.5,
                                                          )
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
                            'Assign',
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
