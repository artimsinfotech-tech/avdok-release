import 'dart:convert';
import '../../../Global/functions/case_picker_sync.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import '../../../Global/Components/adaptive_profile_avatar.dart';
import '../../../Global/functions/task_assignees.dart';
import '../../../Global/toast/toast_service.dart';
import '../../../Global/widgets/custom_dropdown.dart';
import '../../../Global/widgets/custom_textfield.dart';
import '../../../Global/widgets/multiselect_dropdown.dart';
import '../../../services/globals.dart';
import '../../../database/local_to_cloud.dart';
import '../../../database/database.dart';
import '../../../Global/Components/confirmation_dialog.dart';
import '../../../Global/Components/section_card.dart';
import '../../../Global/Constants/task_types.dart';

class AddTask extends StatefulWidget {
  final VoidCallback? onCreated;

  const AddTask({super.key, this.onCreated});

  @override
  State<AddTask> createState() => _AddTaskState();
}

class _AddTaskState extends State<AddTask> {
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
    _loadCases().then((_) => _caseSync.start());
    _loadAssignees();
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
        // Load cases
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

        // Load clients for name resolution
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

  Future<void> _loadAssignees() async {
    setState(() => _loadingAssignees = true);
    try {
      final db = AppDatabase.instance;
      final firmId = Globals.firmDetails?.id;
      final currentUserId = Globals.userDetails?.id;

      if (firmId != null && currentUserId != null) {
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

        if (mounted) {
          setState(() => _availableAssignees = childEmployees);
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

  bool _checkHasChanges() {
    return _selectedTaskType != null ||
        _selectedCaseId != null ||
        _taskDetailsController.text.isNotEmpty ||
        _selectedAssigneeIds.isNotEmpty ||
        _selectedPriority != null;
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
              'Are you sure you want to discard this task form? All entered data will be lost.',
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
                            Icons.task_alt_rounded,
                            color: colorScheme.primary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          'New Task',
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
                              'Are you sure you want to discard this task form? All entered data will be lost.',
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
                        // Task Details Card
                        SectionCard(
                          title: 'Task Information',
                          icon: CupertinoIcons.checkmark_seal_fill,
                          children: [
                            // Task Type Dropdown
                            CustomDropdown<String>(
                              value: _selectedTaskType,
                              title: 'Task Type',
                              hintText: 'Select task type',
                              isRequired: true,
                              showSearch: true,
                              searchHintText: 'Search task types...',
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                              menuMaxHeight: 400,
                              items: kTaskTypes.map((taskType) {
                                return DropdownMenuItem<String>(
                                  value: taskType,
                                  child: Text(taskType),
                                );
                              }).toList(),
                              onChanged: (val) {
                                setState(() => _selectedTaskType = val);
                              },
                            ),
                            const SizedBox(height: 16),

                            // Select Case Dropdown
                            if (_loadingCases)
                              const Center(
                                child: Padding(
                                  padding: EdgeInsets.all(16),
                                  child: CircularProgressIndicator(),
                                ),
                              )
                            else
                              CustomDropdown<String>(
                                value: _selectedCaseId,
                                title: 'Select Case',
                                hintText: 'Select a case',
                                isRequired: false,
                                showSearch: true,
                                searchHintText: 'Search cases...',
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                                menuMaxHeight: 400,
                                onSearchChanged: _caseSync.onSearch,
                                items: _availableCases.map((caseItem) {
                                  return DropdownMenuItem<String>(
                                    value: caseItem.id,
                                    child: _buildCaseMenuItemText(caseItem),
                                  );
                                }).toList(),
                                onChanged: (val) {
                                  setState(() {
                                    _selectedCaseId = val;
                                  });
                                },
                              ),
                            const SizedBox(height: 16),

                            // Task Details Textfield
                            CustomTextField(
                              controller: _taskDetailsController,
                              title: 'Task Details',
                              hintText: 'Enter task details',
                              validate: true,
                              isRequired: true,
                              capitalization: TextCapitalization.sentences,
                              minLines: 4,
                              maxLines: 8,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 24),

                        // Assignment & Priority Card
                        SectionCard(
                          title: 'Assignment & Priority',
                          icon: CupertinoIcons.flag_fill,
                          children: [
                            // Assign Task To (Multi-Select Dropdown)
                            if (_loadingAssignees)
                              const Center(
                                child: Padding(
                                  padding: EdgeInsets.all(16),
                                  child: CircularProgressIndicator(),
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
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color:
                                                colorScheme.onPrimaryContainer,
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
                                    backgroundColor:
                                        colorScheme.primaryContainer,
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

                            // Task Priority
                            _buildPriorityChips(context, colorScheme, theme),
                            const SizedBox(height: 16),

                            // Submission Date & Time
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
                                          Text(
                                            'Submission Date & Time',
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(
                                                  fontWeight: FontWeight.bold,
                                                  color: colorScheme.onSurface
                                                      .withValues(alpha: 0.7),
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
                                                      _submissionDateTime ==
                                                          null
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
                            'Create Task',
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

  /// Resolve case names similar to _getCaseNames in add_or_edit_hearing_date.dart
  Map<String, String?> _getCaseNames(Case caseItem) {
    final courtProceeding = caseItem.courtProceeding;
    String? applicantName;
    String? respondentName;

    if (courtProceeding == 'Applicant') {
      // Resolve applicant client ID to name
      if (caseItem.applicantClientId != null) {
        final client = _availableClients.firstWhere(
          (c) => c.id == caseItem.applicantClientId,
          orElse: () => Client(
            id: '',
            createdAt: DateTime.now(),
            org: false,
            rowDeleted: false,
          ),
        );
        applicantName = client.name;
      }
      // Use raw respondent name
      respondentName = caseItem.respondentName;
    } else if (courtProceeding == 'Respondent') {
      // Use raw applicant name
      applicantName = caseItem.applicantName;
      // Resolve respondent client ID to name
      if (caseItem.respondentClientId != null) {
        final client = _availableClients.firstWhere(
          (c) => c.id == caseItem.respondentClientId,
          orElse: () => Client(
            id: '',
            createdAt: DateTime.now(),
            org: false,
            rowDeleted: false,
          ),
        );
        respondentName = client.name;
      }
    } else {
      // Use raw names
      applicantName = caseItem.applicantName;
      respondentName = caseItem.respondentName;
    }

    return {'applicant': applicantName, 'respondent': respondentName};
  }

  /// Build case menu item text with proper name resolution
  Widget _buildCaseMenuItemText(Case caseItem) {
    final names = _getCaseNames(caseItem);
    final applicantName = names['applicant'] ?? 'N/A';
    final respondentName = names['respondent'] ?? 'N/A';
    final caseNumber = caseItem.caseNumber ?? 'No Case Number';

    // Build display text with star indicator
    final displayText = StringBuffer();
    displayText.write(applicantName);
    if (caseItem.courtProceeding == 'Applicant') {
      displayText.write(' ★');
    }
    displayText.write(' vs ');
    displayText.write(respondentName);
    if (caseItem.courtProceeding == 'Respondent') {
      displayText.write(' ★');
    }
    displayText.write(' ($caseNumber)');

    return Text(
      displayText.toString(),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }

  /// Get initials from name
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

    // Pick time - use this.context with mounted check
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

  /// Build priority chips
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

  /// Build individual priority chip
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

    // Validate required dropdowns
    if (_selectedTaskType == null) {
      ToastService.show('Please select a task type', type: ToastType.error);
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
      if (firmId == null) {
        throw Exception('Firm ID not found');
      }

      final user = Globals.userDetails;
      if (user == null) {
        throw Exception('User not found');
      }

      if (!mounted) return;
      final taskId = const Uuid().v4();
      final expectedSubmissionDateUtc = _submissionDateTime!.toUtc();

      final ops = <SyncOp>[
        SyncOp(
          tableName: 'tasks',
          type: SyncType.insert,
          description: 'Created new task',
          data: {
            'id': taskId,
            'firm_id': firmId,
            'case_id': _selectedCaseId,
            'task_type': _selectedTaskType,
            'task_created_by': user.id,
            'task_details': _taskDetailsController.text.trim(),
            'task_priority': _selectedPriority,
            'due_date': expectedSubmissionDateUtc.toIso8601String(),
            'pending': false,
            'row_deleted': false,
          },
        ),
      ];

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
            description: 'Assigned task to user',
            data: {
              'id': const Uuid().v4(),
              'firm_id': firmId,
              'task_id': taskId,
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

      // Create notification for assigned users (resolving their auth user_id)
      final db = AppDatabase.instance;
      final assignedUsers =
          await (db.select(db.appUsers)..where(
                (t) =>
                    t.id.isIn(_selectedAssigneeIds) &
                    t.rowDeleted.equals(false),
              ))
              .get();

      final notificationRecipients = assignedUsers
          .where((u) => u.isUser == true)
          .map((u) => u.userId)
          .whereType<String>()
          .where((uid) => uid.isNotEmpty)
          .toSet()
          .toList();

      if (notificationRecipients.isNotEmpty) {
        final taskLabel = ' "$_selectedTaskType"';
        final creatorName = user.name ?? 'A colleague';

        ops.add(
          SyncOp(
            tableName: 'notifications',
            type: SyncType.insert,
            description: 'Created task assignment notification',
            data: {
              'id': const Uuid().v4(),
              'title': 'New Task Assigned',
              'text':
                  'You have been assigned a new task$taskLabel by $creatorName.',
              'route_page': 'tasks',
              'send_to': notificationRecipients,
            },
          ),
        );
      }

      if (!mounted) return;
      await LocalToCloud.syncData(
        context: context,
        ops: ops,
        onPop: () {
          ToastService.show(
            'Task created successfully',
            type: ToastType.success,
          );
          widget.onCreated?.call();
        },
      );
    } catch (e) {
      if (!mounted) return;
      ToastService.show('Failed to save task: $e', type: ToastType.error);
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }
}
