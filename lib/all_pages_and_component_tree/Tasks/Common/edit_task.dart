import 'package:cupertino_ui/cupertino_ui.dart';
import '../../../Global/functions/case_picker_sync.dart';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';
import '../../../Global/toast/toast_service.dart';
import '../../../Global/widgets/custom_dropdown.dart';
import '../../../Global/widgets/custom_textfield.dart';
import '../../../services/globals.dart';
import '../../../database/local_to_cloud.dart';
import '../../../database/database.dart';
import 'package:drift/drift.dart' hide Column;
import '../../../Global/Components/confirmation_dialog.dart';
import '../../../Global/Components/section_card.dart';
import '../../../Global/Constants/task_types.dart';
import 'assigned_employee_card.dart'; // For AssignedEmployeeEntry

class EditTask extends StatefulWidget {
  final AppTask task;
  final List<AssignedEmployeeEntry> assignees;
  final VoidCallback? onUpdated;

  const EditTask({
    super.key,
    required this.task,
    required this.assignees,
    this.onUpdated,
  });

  @override
  State<EditTask> createState() => _EditTaskState();
}

class _EditTaskState extends State<EditTask> {
  final _formKey = GlobalKey<FormState>();

  // Task Type
  String? _selectedTaskType;

  // Case Selection
  String? _selectedCaseId;
  List<Case> _availableCases = [];
  // Only part of a firm's cases is on the device (partial sync): completes
  // the list for a small firm, searches the server for a large one.
  late final _caseSync = CasePickerSync(() {
    if (mounted) _loadCases(quiet: true);
  });
  List<Client> _availableClients = [];
  bool _loadingCases = false;

  // Task Details
  final _taskDetailsController = TextEditingController();

  // Task Priority
  String? _selectedPriority;

  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _selectedTaskType = widget.task.taskType;
    _selectedCaseId = widget.task.caseId;
    _taskDetailsController.text = widget.task.taskDetails ?? '';
    _selectedPriority = widget.task.taskPriority;

    _loadCases().then((_) => _caseSync.start());
  }

  @override
  void dispose() {
    _taskDetailsController.dispose();
    _caseSync.dispose();
    super.dispose();
  }

  Future<void> _loadCases({bool quiet = false}) async {
    if (!quiet) setState(() => _loadingCases = true);
    try {
      final db = AppDatabase.instance;
      final firmId = Globals.firmDetails?.id;
      if (firmId != null) {
        final cases =
            await (db.select(db.cases)
                  ..where(
                    (t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false),
                  )
                  ..orderBy([
                    (t) => OrderingTerm(
                      expression: t.caseFillingDate,
                      mode: OrderingMode.desc,
                    ),
                  ]))
                .get();

        final clients =
            await (db.select(db.clients)..where(
                  (t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false),
                ))
                .get();

        if (mounted) {
          setState(() {
            _availableCases = cases;
            _availableClients = clients;
          });
        }
      }
    } catch (e) {
      debugPrint('Error loading cases: $e');
    } finally {
      if (mounted) {
        setState(() => _loadingCases = false);
      }
    }
  }

  bool _checkHasChanges() {
    return _selectedTaskType != widget.task.taskType ||
        _selectedCaseId != widget.task.caseId ||
        _taskDetailsController.text.trim() !=
            (widget.task.taskDetails ?? '').trim() ||
        _selectedPriority != widget.task.taskPriority;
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
              'Are you sure you want to discard your changes? All unsaved data will be lost.',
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
                            Icons.edit_note_rounded,
                            color: colorScheme.primary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          'Edit Task',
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
                              'Are you sure you want to discard your changes? All unsaved data will be lost.',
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
                        SectionCard(
                          title: 'Task Information',
                          icon: CupertinoIcons.info_circle_fill,
                          children: [
                            // Task Type
                            CustomDropdown<String>(
                              value: _selectedTaskType,
                              title: 'Task Type',
                              hintText: 'Select task type',
                              isRequired: true,
                              showSearch: true,
                              searchHintText: 'Search task types...',
                              items: [
                                // Keep a legacy value (no longer in the static
                                // list) selectable so the dropdown stays valid.
                                for (final t in [
                                  if (_selectedTaskType != null &&
                                      !kTaskTypes.contains(_selectedTaskType))
                                    _selectedTaskType!,
                                  ...kTaskTypes,
                                ])
                                  DropdownMenuItem(value: t, child: Text(t)),
                              ],
                              onChanged: (val) =>
                                  setState(() => _selectedTaskType = val),
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                            ),
                            const SizedBox(height: 16),

                            // Case
                            if (_loadingCases)
                              const Center(child: CircularProgressIndicator())
                            else
                              CustomDropdown<String>(
                                value: _selectedCaseId,
                                title: 'Select Case',
                                hintText: 'Select a case',
                                isRequired: false,
                                showSearch: true,
                                onSearchChanged: _caseSync.onSearch,
                                items: _availableCases.map((c) {
                                  return DropdownMenuItem(
                                    value: c.id,
                                    child: _buildCaseMenuItemText(c),
                                  );
                                }).toList(),
                                onChanged: (val) =>
                                    setState(() => _selectedCaseId = val),
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                              ),
                            const SizedBox(height: 16),

                            // Details
                            CustomTextField(
                              controller: _taskDetailsController,
                              title: 'Task Details',
                              hintText: 'Enter task details',
                              isRequired: true,
                              validate: true,
                              minLines: 4,
                              maxLines: 8,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                              onChanged: (_) => setState(() {}),
                            ),
                          ],
                        ),
                        const SizedBox(height: 24),

                        SectionCard(
                          title: 'Priority',
                          icon: CupertinoIcons.flag_fill,
                          children: [
                            _buildPriorityChips(context, colorScheme, theme),
                          ],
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
                    onPressed: (_isSaving || !_checkHasChanges())
                        ? null
                        : _handleSave,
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
                            'Update Task',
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

  Widget _buildCaseMenuItemText(Case caseItem) {
    final courtProceeding = caseItem.courtProceeding;
    String applicantName = caseItem.applicantName ?? '';
    String respondentName = caseItem.respondentName ?? '';

    if (courtProceeding == 'Applicant' && caseItem.applicantClientId != null) {
      final client = _availableClients.firstWhere(
        (c) => c.id == caseItem.applicantClientId,
        orElse: () => _emptyClient(),
      );
      applicantName = client.name ?? '';
    } else if (courtProceeding == 'Respondent' &&
        caseItem.respondentClientId != null) {
      final client = _availableClients.firstWhere(
        (c) => c.id == caseItem.respondentClientId,
        orElse: () => _emptyClient(),
      );
      respondentName = client.name ?? '';
    }

    return Text(
      '$applicantName vs $respondentName (${caseItem.caseNumber ?? "N/A"})',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }

  Client _emptyClient() =>
      Client(id: '', createdAt: DateTime.now(), org: false, rowDeleted: false);

  Widget _buildPriorityChips(
    BuildContext context,
    ColorScheme colorScheme,
    ThemeData theme,
  ) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        _priorityChip(
          context,
          colorScheme,
          theme,
          'Routine',
          Icons.schedule_outlined,
          Colors.blue,
        ),
        _priorityChip(
          context,
          colorScheme,
          theme,
          'Standard',
          Icons.work_outline,
          Colors.teal,
        ),
        _priorityChip(
          context,
          colorScheme,
          theme,
          'Urgent',
          Icons.priority_high_outlined,
          Colors.orange,
        ),
        _priorityChip(
          context,
          colorScheme,
          theme,
          'Critical',
          Icons.error_outline,
          Colors.red,
        ),
      ],
    );
  }

  Widget _priorityChip(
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
      onSelected: (selected) =>
          setState(() => _selectedPriority = selected ? priority : null),
      selectedColor: color.withValues(alpha: 0.2),
      checkmarkColor: color,
      side: BorderSide(
        color: isSelected ? color : colorScheme.outline.withValues(alpha: 0.5),
      ),
    );
  }

  Future<void> _handleSave() async {
    if (!Globals.checkInternetWithToast()) return;
    if (!_formKey.currentState!.validate()) return;
    if (_selectedTaskType == null || _selectedPriority == null) {
      ToastService.show(
        'Please fill all required fields',
        type: ToastType.error,
      );
      return;
    }

    setState(() => _isSaving = true);

    try {
      final changes = <String>[];
      if (_selectedTaskType != widget.task.taskType) {
        changes.add('Task Type: ${widget.task.taskType} -> $_selectedTaskType');
      }
      if (_selectedCaseId != widget.task.caseId) {
        changes.add('Case associated with the task has been updated');
      }
      if (_taskDetailsController.text.trim() !=
          (widget.task.taskDetails ?? '').trim()) {
        changes.add('Task details have been updated');
      }
      if (_selectedPriority != widget.task.taskPriority) {
        changes.add(
          'Priority: ${widget.task.taskPriority} -> $_selectedPriority',
        );
      }

      if (changes.isEmpty) {
        Navigator.pop(context);
        return;
      }

      final ops = <SyncOp>[
        SyncOp(
          tableName: 'tasks',
          type: SyncType.update,
          description: 'Updated task details',
          data: {
            'id': widget.task.id,
            'task_type': _selectedTaskType,
            'case_id': _selectedCaseId,
            'task_details': _taskDetailsController.text.trim(),
            'task_priority': _selectedPriority,
          },
        ),
      ];

      final recipients = widget.assignees
          .map((e) => e.userId)
          .whereType<String>()
          .toList();
      if (recipients.isNotEmpty) {
        ops.add(
          SyncOp(
            tableName: 'notifications',
            type: SyncType.insert,
            description: 'Task updated notification',
            data: {
              'id': const Uuid().v4(),
              'title': 'Task Updated',
              'text':
                  'The task "${widget.task.taskDetails}" has been updated. Changes: ${changes.join(", ")}',
              'route_page': 'tasks',
              'send_to': recipients,
            },
          ),
        );
      }

      await LocalToCloud.syncData(
        context: context,
        ops: ops,
        onPop: () {
          ToastService.show(
            'Task updated successfully',
            type: ToastType.success,
          );
          widget.onUpdated?.call();
        },
      );
    } catch (e) {
      ToastService.show('Failed to update task: $e', type: ToastType.error);
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }
}
