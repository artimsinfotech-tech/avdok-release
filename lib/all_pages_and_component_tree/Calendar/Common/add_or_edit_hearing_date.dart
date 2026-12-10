import 'dart:convert';
import '../../../Global/functions/case_picker_sync.dart';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../services/globals.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../database/database.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/functions/notification_recipients.dart';
import '../../../../Global/Components/section_card.dart';

class AddOrEditHearingDate extends StatefulWidget {
  final VoidCallback? onCreated;
  final HearingDate? hearingDate;
  final bool edit;
  final String? predefinedCaseId;

  const AddOrEditHearingDate({
    super.key,
    this.onCreated,
    this.hearingDate,
    this.edit = false,
    this.predefinedCaseId,
  });

  @override
  State<AddOrEditHearingDate> createState() => AddOrEditHearingDateState();
}

/// Public state class to expose canPop() method
class AddOrEditHearingDateState extends State<AddOrEditHearingDate> {
  final _formKey = GlobalKey<FormState>();

  // Case Selection
  String? _selectedCaseId;
  Case? _selectedCase;
  List<Case> _availableCases = [];
  // Only part of a firm's cases is on the device (partial sync): completes
  // the list for a small firm, searches the server for a large one.
  late final _caseSync = CasePickerSync(() {
    if (mounted) _loadCases(quiet: true);
  });
  List<Client> _availableClients = [];
  bool _loadingCases = false;

  // Hearing Date
  DateTime? _selectedHearingDate;
  final _hearingDateController = TextEditingController();

  // Hearing Mode
  String? _selectedHearingMode;

  // Assignee
  String? _selectedAssigneeId;
  List<AppUser> _availableAssignees = [];
  bool _loadingAssignees = false;

  /// Users eligible for proxy assignment, excluding the selected case's own advocates
  List<AppUser> get _assignableUsers {
    if (_selectedCase == null) return _availableAssignees;
    final excludedIds = <String>{
      if (_selectedCase!.applicantAdvocateId != null)
        _selectedCase!.applicantAdvocateId!,
      if (_selectedCase!.respondentAdvocateId != null)
        _selectedCase!.respondentAdvocateId!,
    };
    if (excludedIds.isEmpty) return _availableAssignees;
    return _availableAssignees
        .where((u) => !excludedIds.contains(u.id))
        .toList();
  }

  // Last Hearing Information
  HearingDate? _lastHearingDate;
  final _lastHearingSummaryController = TextEditingController();
  final _hearingSummaryController = TextEditingController();

  bool _isSaving = false;
  bool _isDatePickerShowing = false;

  /// Public method to check if the form can be popped
  Future<bool> canPop() async {
    if (!_checkHasChanges()) {
      return true;
    }

    if (!mounted) return true;

    // Show discard confirmation using the static show method
    // which returns true/false from the dialog's own pop
    final shouldDiscard = await ConfirmationDialog.show(
      context: context,
      title: 'Discard Changes?',
      message:
          'Are you sure you want to discard this hearing date form? All entered data will be lost.',
      confirmText: 'Discard',
      isDestructive: true,
      icon: Icons.delete_outline_rounded,
      onConfirm: () {}, // Required but dialog pops itself
    );

    return shouldDiscard == true;
  }

  @override
  void initState() {
    super.initState();
    _loadCases().then((_) => _caseSync.start());
    _loadAssignees();

    // If a predefined case ID is provided, set it
    if (widget.predefinedCaseId != null) {
      _selectedCaseId = widget.predefinedCaseId;
    }

    if (widget.edit && widget.hearingDate != null) {
      debugPrint('=== EDIT MODE: Populating hearing date data ===');
      debugPrint('Hearing Date ID: ${widget.hearingDate!.id}');
      debugPrint('Case ID: ${widget.hearingDate!.caseId}');
      debugPrint('Date: ${widget.hearingDate!.date}');
      debugPrint('Hearing Mode: ${widget.hearingDate!.hearingMode}');
      debugPrint('Assigned To: ${widget.hearingDate!.assignedTo}');
      debugPrint('Summary: ${widget.hearingDate!.summary}');

      // Populate form with existing data
      _selectedCaseId = widget.hearingDate!.caseId;
      _selectedHearingDate = widget.hearingDate!.date;
      if (_selectedHearingDate != null) {
        _hearingDateController.text =
            '${_selectedHearingDate!.day.toString().padLeft(2, '0')}/${_selectedHearingDate!.month.toString().padLeft(2, '0')}/${_selectedHearingDate!.year}';
      }
      _selectedHearingMode = widget.hearingDate!.hearingMode;
      _selectedAssigneeId = widget.hearingDate!.assignedTo;
      // Populate the last hearing summary controller with the current hearing's summary
      _lastHearingSummaryController.text = widget.hearingDate!.summary ?? '';
      _hearingSummaryController.text = widget.hearingDate!.summary ?? '';

      debugPrint('Selected Case ID: $_selectedCaseId');
      debugPrint('Selected Hearing Date: $_selectedHearingDate');
      debugPrint('Selected Hearing Mode: $_selectedHearingMode');
      debugPrint('Selected Assignee ID: $_selectedAssigneeId');
      debugPrint('Last Hearing Summary: ${_lastHearingSummaryController.text}');
      debugPrint('=========================================');
    }

    // Rebuild on text edits so the Update/Create button (which depends on
    // _checkHasChanges) reflects typed changes immediately.
    _lastHearingSummaryController.addListener(_onTextChanged);
    _hearingSummaryController.addListener(_onTextChanged);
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
            // If editing, find the selected case
            if (widget.edit && widget.hearingDate?.caseId != null) {
              _selectedCase = cases.firstWhere(
                (c) => c.id == widget.hearingDate!.caseId,
                orElse: () => cases.first,
              );
            }
            // If predefined case ID is set, find and select that case
            if (widget.predefinedCaseId != null) {
              _selectedCase = cases.firstWhere(
                (c) => c.id == widget.predefinedCaseId,
                orElse: () => cases.isNotEmpty
                    ? cases.first
                    : Case(
                        id: '',
                        createdAt: DateTime.now(),
                        rowDeleted: false,
                      ),
              );
              // Load last hearing date for the predefined case
              if (_selectedCase!.id.isNotEmpty) {
                _loadLastHearingDate(widget.predefinedCaseId!);
              }
            }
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
      if (firmId != null) {
        final users =
            await (db.select(db.appUsers)
                  ..where(
                    (t) =>
                        t.firmId.equals(firmId) &
                        t.hasEnrolementNo.equals(true) &
                        t.terminated.equals(false) &
                        t.rowDeleted.equals(false) &
                        t.isUser.equals(true),
                  )
                  ..orderBy([(t) => OrderingTerm(expression: t.name)]))
                .get();
        if (mounted) {
          setState(() => _availableAssignees = users);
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

  /// Load the last hearing date for the selected case
  Future<void> _loadLastHearingDate(String caseId) async {
    try {
      final db = AppDatabase.instance;
      final hearingDates =
          await (db.select(db.hearingDates)
                ..where(
                  (t) => t.caseId.equals(caseId) & t.rowDeleted.equals(false),
                )
                ..orderBy([
                  (t) =>
                      OrderingTerm(expression: t.date, mode: OrderingMode.desc),
                ])
                ..limit(1))
              .get();

      if (mounted) {
        setState(() {
          _lastHearingDate = hearingDates.isNotEmpty
              ? hearingDates.first
              : null;
          // Update the summary controller with the last hearing summary
          _lastHearingSummaryController.text = _lastHearingDate?.summary ?? '';
        });
      }
    } catch (e) {
      debugPrint('Error loading last hearing date: $e');
      if (mounted) {
        setState(() => _lastHearingDate = null);
      }
    }
  }

  /// Check if the last hearing date is in the future
  bool get _isLastHearingPending {
    if (_lastHearingDate == null || _lastHearingDate!.date == null) {
      return false;
    }
    final today = DateTime.now();
    final lastDate = DateTime(
      _lastHearingDate!.date!.year,
      _lastHearingDate!.date!.month,
      _lastHearingDate!.date!.day,
    );
    final todayDate = DateTime(today.year, today.month, today.day);
    return lastDate.isAfter(todayDate);
  }

  /// Check if the selected hearing date is in the past
  bool get _isSelectedHearingDateInPast {
    if (_selectedHearingDate == null) return false;
    final today = DateTime.now();
    final selectedDate = DateTime(
      _selectedHearingDate!.year,
      _selectedHearingDate!.month,
      _selectedHearingDate!.day,
    );
    final todayDate = DateTime(today.year, today.month, today.day);
    return selectedDate.isBefore(todayDate) ||
        selectedDate.isAtSameMomentAs(todayDate);
  }

  void _onTextChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _lastHearingSummaryController.removeListener(_onTextChanged);
    _hearingSummaryController.removeListener(_onTextChanged);
    _hearingDateController.dispose();
    _lastHearingSummaryController.dispose();
    _hearingSummaryController.dispose();
    _caseSync.dispose();
    super.dispose();
  }

  bool _checkHasChanges() {
    if (!widget.edit) {
      return _selectedCaseId != null ||
          _selectedHearingDate != null ||
          _selectedHearingMode != null ||
          _selectedAssigneeId != null ||
          _lastHearingSummaryController.text.isNotEmpty;
    }

    if (_selectedCaseId != widget.hearingDate!.caseId) return true;
    if (_selectedHearingDate != widget.hearingDate!.date) return true;
    if (_selectedHearingMode != widget.hearingDate!.hearingMode) return true;
    if (_selectedAssigneeId != widget.hearingDate!.assignedTo) return true;
    if (_lastHearingSummaryController.text.trim() !=
        (widget.hearingDate!.summary ?? '')) {
      return true;
    }
    if (_hearingSummaryController.text.trim() !=
        (widget.hearingDate!.summary ?? '')) {
      return true;
    }

    return false;
  }

  Future<void> _selectHearingDate() async {
    if (!mounted || _isDatePickerShowing) return;

    setState(() => _isDatePickerShowing = true);

    try {
      // Calculate minimum date
      DateTime? minDate;
      if (_selectedCase != null && _selectedCase!.caseFillingDate != null) {
        // Find the preceding hearing date for this case
        final db = AppDatabase.instance;
        var query = db.select(db.hearingDates)
          ..where(
            (t) =>
                t.caseId.equals(_selectedCase!.id) & t.rowDeleted.equals(false),
          );

        if (widget.edit && widget.hearingDate != null) {
          // If editing, we want the date of the hearing immediately BEFORE this one.
          // We exclude later hearings and the current one to find the floor.
          query.where(
            (t) => t.date.isSmallerThanValue(widget.hearingDate!.date!),
          );
        }

        final hearingDates =
            await (query
                  ..orderBy([
                    (t) => OrderingTerm(
                      expression: t.date,
                      mode: OrderingMode.desc,
                    ),
                  ])
                  ..limit(1))
                .get();

        if (hearingDates.isNotEmpty && hearingDates.first.date != null) {
          minDate = hearingDates.first.date!;
        } else {
          minDate = _selectedCase!.caseFillingDate;
        }
      }

      if (!mounted) return;

      // Unfocus any current focus to ensure date picker shows properly
      FocusScope.of(context).unfocus();

      // Small delay to ensure focus is cleared
      await Future.delayed(const Duration(milliseconds: 100));

      if (!mounted) return;

      final firstDate = minDate ?? DateTime(2000);
      final lastDate = DateTime(2100);

      // Clamp initialDate to be within [firstDate, lastDate]
      DateTime initialDate = _selectedHearingDate ?? DateTime.now();
      if (initialDate.isBefore(firstDate)) {
        initialDate = firstDate;
      } else if (initialDate.isAfter(lastDate)) {
        initialDate = lastDate;
      }

      final DateTime? picked = await showDatePicker(
        context: context,
        initialDate: initialDate,
        firstDate: firstDate,
        lastDate: lastDate,
      );

      if (picked != null && mounted) {
        setState(() {
          _selectedHearingDate = picked;
          _hearingDateController.text =
              '${picked.day.toString().padLeft(2, '0')}/${picked.month.toString().padLeft(2, '0')}/${picked.year}';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _isDatePickerShowing = false);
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
              'Are you sure you want to discard this hearing date form? All entered data will be lost.',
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
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(12),
              topRight: isCompact ? const Radius.circular(12) : Radius.zero,
              bottomLeft: const Radius.circular(12),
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
                            Icons.gavel_rounded,
                            color: colorScheme.primary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          widget.edit
                              ? 'Edit Hearing Date'
                              : 'New Hearing Date',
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
                              'Are you sure you want to discard this hearing date form? All entered data will be lost.',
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
                        // Case Selection Card
                        SectionCard(
                          title: 'Case Details',
                          icon: CupertinoIcons.doc_text_fill,
                          children: [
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
                                isRequired: true,
                                showSearch: true,
                                searchHintText: 'Search cases...',
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                                menuMaxHeight: 400,
                                readOnly:
                                    widget.predefinedCaseId != null ||
                                    widget.edit,
                                onSearchChanged: _caseSync.onSearch,
                                items: _availableCases.map((caseItem) {
                                  return DropdownMenuItem<String>(
                                    value: caseItem.id,
                                    child: _buildCaseMenuItemText(caseItem),
                                  );
                                }).toList(),
                                onChanged:
                                    (widget.predefinedCaseId != null ||
                                        widget.edit)
                                    ? null
                                    : (val) {
                                        setState(() {
                                          _selectedCaseId = val;
                                          _selectedCase = _availableCases
                                              .firstWhere(
                                                (c) => c.id == val,
                                                orElse: () =>
                                                    _availableCases.first,
                                              );
                                          // Reset assignee if they are no longer in the filtered list
                                          if (_selectedAssigneeId != null &&
                                              _assignableUsers.every(
                                                (u) =>
                                                    u.id != _selectedAssigneeId,
                                              )) {
                                            _selectedAssigneeId = null;
                                          }
                                        });
                                        // Load last hearing date for the selected case
                                        if (val != null) {
                                          _loadLastHearingDate(val);
                                        } else {
                                          setState(
                                            () => _lastHearingDate = null,
                                          );
                                        }
                                      },
                              ),
                          ],
                        ),
                        const SizedBox(height: 24),

                        // Last Hearing Information Card (only shown if there's a last hearing date and it's in the past)
                        if (_lastHearingDate != null &&
                            !_isLastHearingPending) ...[
                          SectionCard(
                            title: 'Last Hearing Information',
                            icon: CupertinoIcons.clock,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  // Field name
                                  Expanded(
                                    flex: 2,
                                    child: RichText(
                                      text: TextSpan(
                                        text: 'Last Hearing Summary',
                                        style: theme.textTheme.bodyMedium
                                            ?.copyWith(
                                              fontWeight: FontWeight.w600,
                                              color: colorScheme.onSurface
                                                  .withValues(alpha: 0.7),
                                            ),
                                        children: const [
                                          TextSpan(
                                            text: ' *',
                                            style: TextStyle(color: Colors.red),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 16),
                                  // Date
                                  Expanded(
                                    flex: 1,
                                    child: Text(
                                      _lastHearingDate!.date != null
                                          ? '${_lastHearingDate!.date!.day.toString().padLeft(2, '0')}/${_lastHearingDate!.date!.month.toString().padLeft(2, '0')}/${_lastHearingDate!.date!.year}'
                                          : 'N/A',
                                      textAlign: TextAlign.end,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w500,
                                            color: colorScheme.primary,
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              // Summary text field for last hearing
                              CustomTextField(
                                controller: _lastHearingSummaryController,
                                hintText: 'Last hearing summary',
                                readOnly: false,
                                isRequired: true,
                                minLines: 3,
                                maxLines: 5,
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.4,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 24),
                        ],

                        // Pending Hearing Message Card (shown if last hearing date is in the future)
                        if (_lastHearingDate != null &&
                            _isLastHearingPending) ...[
                          SectionCard(
                            title: 'Hearing Status',
                            icon: CupertinoIcons.info_circle_fill,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    Icons.schedule_outlined,
                                    color: colorScheme.primary,
                                    size: 24,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Last Hearing Date',
                                          style: theme.textTheme.bodyMedium
                                              ?.copyWith(
                                                fontWeight: FontWeight.w600,
                                                color: colorScheme.onSurface
                                                    .withValues(alpha: 0.7),
                                              ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          'This hearing has not been attended yet',
                                          style: theme.textTheme.bodyMedium
                                              ?.copyWith(
                                                color: colorScheme.primary,
                                                fontWeight: FontWeight.w500,
                                              ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          _lastHearingDate!.date != null
                                              ? '${_lastHearingDate!.date!.day.toString().padLeft(2, '0')}/${_lastHearingDate!.date!.month.toString().padLeft(2, '0')}/${_lastHearingDate!.date!.year}'
                                              : 'N/A',
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: colorScheme.onSurface
                                                    .withValues(alpha: 0.6),
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                          const SizedBox(height: 24),
                        ],

                        // Hearing Date Card (only shown if last hearing date is not pending)
                        if (!_isLastHearingPending) ...[
                          SectionCard(
                            title: widget.edit
                                ? 'Hearing Information'
                                : 'Next Hearing Information',
                            icon: CupertinoIcons.calendar,
                            children: [
                              CustomTextField(
                                controller: _hearingDateController,
                                title: 'Hearing Date',
                                hintText: 'Select hearing date',
                                validate: true,
                                isRequired: true,
                                readOnly: true,
                                onTap: _selectHearingDate,
                                suffix: Padding(
                                  padding: const EdgeInsets.only(right: 12),
                                  child: Icon(
                                    CupertinoIcons.calendar,
                                    color: colorScheme.onSurface.withValues(
                                      alpha: 0.6,
                                    ),
                                    size: 18,
                                  ),
                                ),
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                              ),
                              const SizedBox(height: 16),
                              CustomDropdown<String>(
                                value: _selectedHearingMode,
                                title: 'Hearing Mode',
                                hintText: 'Select hearing mode',
                                isRequired: true,
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                                items: const [
                                  DropdownMenuItem(
                                    value: 'Onsite',
                                    child: Text('Onsite'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'Virtual',
                                    child: Text('Virtual'),
                                  ),
                                ],
                                onChanged: (val) {
                                  setState(() => _selectedHearingMode = val);
                                },
                              ),
                              const SizedBox(height: 16),
                              // Show summary field if selected date is in the past
                              if (_isSelectedHearingDateInPast) ...[
                                CustomTextField(
                                  controller: _hearingSummaryController,
                                  title: 'Hearing Summary',
                                  hintText: 'Enter hearing summary',
                                  isRequired: true,
                                  minLines: 3,
                                  maxLines: 5,
                                  fillColor: colorScheme.outline.withValues(
                                    alpha: 0.4,
                                  ),
                                ),
                                const SizedBox(height: 16),
                              ],
                              if (_loadingAssignees)
                                const Center(
                                  child: Padding(
                                    padding: EdgeInsets.all(16),
                                    child: CircularProgressIndicator(),
                                  ),
                                )
                              else
                                CustomDropdown<String>(
                                  value: _selectedAssigneeId,
                                  title: 'Assign Proxy Advocate',
                                  hintText: 'Select user to assign',
                                  isRequired: false,
                                  allowClear: true,
                                  fillColor: colorScheme.outline.withValues(
                                    alpha: 0.8,
                                  ),
                                  items: _assignableUsers.map((user) {
                                    return DropdownMenuItem<String>(
                                      value: user.id,
                                      child: Row(
                                        children: [
                                          CircleAvatar(
                                            radius: 14,
                                            backgroundColor:
                                                colorScheme.primaryContainer,
                                            child: Text(
                                              _getInitials(user.name ?? 'User'),
                                              style: theme.textTheme.labelSmall
                                                  ?.copyWith(
                                                    color: colorScheme
                                                        .onPrimaryContainer,
                                                    fontWeight: FontWeight.bold,
                                                  ),
                                            ),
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
                                          // Enrollment number display removed per requirements
                                        ],
                                      ),
                                    );
                                  }).toList(),
                                  onChanged: (val) {
                                    setState(() => _selectedAssigneeId = val);
                                  },
                                ),
                            ],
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
                  child: _isLastHearingPending
                      ? ElevatedButton.icon(
                          onPressed: null,
                          icon: Icon(
                            CupertinoIcons.clock_solid,
                            size: 20,
                            color: colorScheme.onSurface.withValues(alpha: 0.5),
                          ),
                          label: const Text('Last Hearing Date Pending'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: colorScheme.outline.withValues(
                              alpha: 0.3,
                            ),
                            foregroundColor: colorScheme.onSurface.withValues(
                              alpha: 0.5,
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            elevation: 0,
                          ),
                        )
                      : ElevatedButton(
                          onPressed:
                              (_isSaving ||
                                  (widget.edit && !_checkHasChanges()))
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
                              : Text(
                                  widget.edit
                                      ? 'Update Hearing Date'
                                      : 'Create Hearing Date',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                  ),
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

  /// Resolve case names similar to _getCaseNames in cases_page.dart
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

  /// Build compact text representation for case dropdown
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

  String _getInitials(String name) {
    final parts = name.trim().split(' ');
    if (parts.isEmpty) return 'U';
    if (parts.length == 1) return parts[0][0].toUpperCase();
    return '${parts[0][0]}${parts[parts.length - 1][0]}'.toUpperCase();
  }

  /// True if the selected case already has another (non-deleted) hearing on
  /// the selected calendar day. In edit mode the hearing being edited is
  /// ignored, and the check is skipped when the date itself isn't changed.
  Future<bool> _hasDuplicateHearingDate() async {
    final caseId = _selectedCaseId;
    final selected = _selectedHearingDate;
    if (caseId == null || selected == null) return false;

    bool sameDay(DateTime a, DateTime b) =>
        a.year == b.year && a.month == b.month && a.day == b.day;

    final original = widget.hearingDate?.date;
    if (widget.edit && original != null && sameDay(original, selected)) {
      return false;
    }

    try {
      final db = AppDatabase.instance;
      final existing =
          await (db.select(db.hearingDates)..where(
                (t) => t.caseId.equals(caseId) & t.rowDeleted.equals(false),
              ))
              .get();
      return existing.any(
        (h) =>
            h.id != widget.hearingDate?.id &&
            h.date != null &&
            sameDay(h.date!, selected),
      );
    } catch (e) {
      debugPrint('Error checking duplicate hearing date: $e');
      return false;
    }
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
    if (_selectedCaseId == null) {
      ToastService.show('Please select a case', type: ToastType.error);
      return;
    }
    if (_selectedHearingDate == null) {
      ToastService.show('Please select a hearing date', type: ToastType.error);
      return;
    }
    if (_selectedHearingMode == null) {
      ToastService.show('Please select a hearing mode', type: ToastType.error);
      return;
    }
    // Assignee is optional - no validation needed

    // No changes in edit mode
    if (widget.edit && !_checkHasChanges()) {
      Navigator.pop(context);
      return;
    }

    setState(() => _isSaving = true);

    // Block a second hearing on a date the case already has one for
    if (await _hasDuplicateHearingDate()) {
      if (mounted) {
        ToastService.show(
          'A hearing date for ${_hearingDateController.text} already exists for this case. '
          'Duplicate hearing dates cannot be added.',
          type: ToastType.error,
        );
        setState(() => _isSaving = false);
      }
      return;
    }

    try {
      final firmId = Globals.firmDetails?.id;
      if (firmId == null) {
        throw Exception('Firm ID not found');
      }

      final id = widget.hearingDate?.id ?? const Uuid().v4();

      // Permission Check
      final permission = await userPermission('calender_hearing_date');
      final user = Globals.userDetails;
      final isAdmin =
          user?.admin == true ||
          user?.adminAdvocate == true ||
          user?.designationId == null;

      if (!mounted) return;

      SyncOp op;

      if (widget.edit) {
        final bool canUpdate = permission.hasCanUpdate;
        final bool updateNeedsApproval = permission.hasUpdateNeedsApproval;

        // Non-admin users without canUpdate permission cannot update
        if (!isAdmin && !canUpdate) {
          ToastService.show(
            'You do not have permission to update hearing dates',
            type: ToastType.error,
          );
          setState(() => _isSaving = false);
          return;
        }

        if (isAdmin || (canUpdate && !updateNeedsApproval)) {
          // Direct update - include summary field when date is in the past
          debugPrint('=== DIRECT UPDATE: Syncing hearing date ===');
          op = SyncOp(
            tableName: 'hearing_date',
            type: SyncType.update,
            description: 'Updated hearing date for case',
            data: {
              'id': id,
              'date': _selectedHearingDate,
              'case_id': _selectedCaseId,
              'hearing_mode': _selectedHearingMode,
              'assigned_to': _selectedAssigneeId,
              // Include summary only when selected date is in the past or today
              if (_isSelectedHearingDateInPast)
                'summary': _hearingSummaryController.text.trim(),
              'firm_id': firmId,
            },
          );
          debugPrint('SyncOp data: ${op.data}');

          // Create notifications for proxy advocate changes and date changes
          final syncOps = [op];
          final previousAssigneeId = widget.hearingDate?.assignedTo;
          final previousHearingDate = widget.hearingDate?.date;
          final caseNumber = _selectedCase!.caseNumber ?? 'N/A';
          final hearingDateStr = _selectedHearingDate != null
              ? '${_selectedHearingDate!.day.toString().padLeft(2, '0')}/${_selectedHearingDate!.month.toString().padLeft(2, '0')}/${_selectedHearingDate!.year}'
              : 'N/A';
          final previousHearingDateStr = previousHearingDate != null
              ? '${previousHearingDate.day.toString().padLeft(2, '0')}/${previousHearingDate.month.toString().padLeft(2, '0')}/${previousHearingDate.year}'
              : 'N/A';

          // Check if hearing date has changed
          if (_selectedHearingDate != previousHearingDate) {
            final currentUser = Globals.userDetails;
            final currentUserId = currentUser?.id;
            final applicantAdvocateId = _selectedCase!.applicantAdvocateId;
            final respondentAdvocateId = _selectedCase!.respondentAdvocateId;

            // Notification IDs to avoid duplicates
            final notifiedUserIds = <String>{};

            // Send notification to applicant advocate (if not the person making the change)
            if (applicantAdvocateId != null &&
                applicantAdvocateId != currentUserId) {
              syncOps.add(
                SyncOp(
                  tableName: 'notifications',
                  type: SyncType.insert,
                  description:
                      'Created hearing date change notification for applicant advocate',
                  data: {
                    'id': const Uuid().v4(),
                    'title': 'Hearing Date Changed',
                    'text':
                        'The hearing date for case $caseNumber has been changed from $previousHearingDateStr to $hearingDateStr.',
                    'route_page': 'notifications',
                    'send_to': jsonEncode([applicantAdvocateId]),
                  },
                ),
              );
              notifiedUserIds.add(applicantAdvocateId);
            }

            // Send notification to respondent advocate (if not the person making the change)
            if (respondentAdvocateId != null &&
                respondentAdvocateId != currentUserId) {
              syncOps.add(
                SyncOp(
                  tableName: 'notifications',
                  type: SyncType.insert,
                  description:
                      'Created hearing date change notification for respondent advocate',
                  data: {
                    'id': const Uuid().v4(),
                    'title': 'Hearing Date Changed',
                    'text':
                        'The hearing date for case $caseNumber has been changed from $previousHearingDateStr to $hearingDateStr.',
                    'route_page': 'notifications',
                    'send_to': jsonEncode([respondentAdvocateId]),
                  },
                ),
              );
              notifiedUserIds.add(respondentAdvocateId);
            }

            // Send notification to assigned proxy advocate (if exists and not already notified)
            if (_selectedAssigneeId != null &&
                !notifiedUserIds.contains(_selectedAssigneeId)) {
              syncOps.add(
                SyncOp(
                  tableName: 'notifications',
                  type: SyncType.insert,
                  description:
                      'Created hearing date change notification for proxy advocate',
                  data: {
                    'id': const Uuid().v4(),
                    'title': 'Hearing Date Changed',
                    'text':
                        'The hearing date for case $caseNumber has been changed from $previousHearingDateStr to $hearingDateStr.',
                    'route_page': 'notifications',
                    'send_to': jsonEncode([_selectedAssigneeId]),
                  },
                ),
              );
            }
          }

          // Check if assignee has changed (only if date hasn't changed to avoid duplicate notifications)
          if (_selectedHearingDate == previousHearingDate &&
              previousAssigneeId != _selectedAssigneeId) {
            // Send unassignment notification to previous assignee (if existed)
            if (previousAssigneeId != null) {
              final unassignNotificationOp = SyncOp(
                tableName: 'notifications',
                type: SyncType.insert,
                description:
                    'Created unassignment notification for hearing date',
                data: {
                  'id': const Uuid().v4(),
                  'title': 'Proxy Advocate Unassigned',
                  'text':
                      'You have been unassigned as proxy advocate for hearing date of case $caseNumber on $hearingDateStr.',
                  'route_page':
                      'calendar_hearings:${_selectedHearingDate?.toIso8601String().split('T').first ?? ''}',
                  'send_to': jsonEncode([previousAssigneeId]),
                },
              );
              syncOps.add(unassignNotificationOp);
            }

            // Send assignment notification to new assignee (if exists)
            if (_selectedAssigneeId != null) {
              final assignNotificationOp = SyncOp(
                tableName: 'notifications',
                type: SyncType.insert,
                description:
                    'Created proxy assignment notification for hearing date',
                data: {
                  'id': const Uuid().v4(),
                  'title': 'Proxy Advocate Assignment',
                  'text':
                      'You have been assigned as proxy advocate for hearing date of case $caseNumber on $hearingDateStr.',
                  'route_page':
                      'calendar_hearings:${_selectedHearingDate?.toIso8601String().split('T').first ?? ''}',
                  'send_to': jsonEncode([_selectedAssigneeId]),
                },
              );
              syncOps.add(assignNotificationOp);
            }
          } else if (_selectedHearingDate == previousHearingDate &&
              _selectedAssigneeId != null) {
            // If date hasn't changed and assignee hasn't changed but still assigned, send assignment notification
            final assignNotificationOp = SyncOp(
              tableName: 'notifications',
              type: SyncType.insert,
              description:
                  'Created proxy assignment notification for hearing date',
              data: {
                'id': const Uuid().v4(),
                'title': 'Proxy Advocate Assignment',
                'text':
                    'You have been assigned as proxy advocate for hearing date of case $caseNumber on $hearingDateStr.',
                'route_page':
                    'calendar_hearings:${_selectedHearingDate?.toIso8601String().split('T').first ?? ''}',
                'send_to': jsonEncode([_selectedAssigneeId]),
              },
            );
            syncOps.add(assignNotificationOp);
          }

          await LocalToCloud.syncData(
            context: context,
            ops: syncOps,
            onPop: () {
              ToastService.show(
                'Hearing date updated successfully',
                type: ToastType.success,
              );
              widget.onCreated?.call();
              // Close the drawer/dialog if still open
              if (mounted && Navigator.canPop(context)) {
                Navigator.pop(context);
              }
            },
          );
        } else if (canUpdate && updateNeedsApproval) {
          // Send for approval
          final approvalId = const Uuid().v4();

          op = SyncOp(
            tableName: 'global_approval',
            type: SyncType.insert,
            description: 'Sent hearing date update request for approval',
            data: {
              'id': approvalId,
              'description': 'Hearing Date Update Request',
              'approval_type': 'Update',
              'status': 'Pending',
              'action_by': user!.id,
              'firm_id': firmId,
              'table_name': 'hearing_date',
              'update_or_delete_row_id': id,
              'new_data': jsonEncode({
                'id': id,
                'date': _selectedHearingDate?.toIso8601String(),
                'case_id': _selectedCaseId,
                'case_number': _selectedCase?.caseNumber,
                'court_proceeding': _selectedCase?.courtProceeding,
                'applicant_name': _selectedCase?.applicantName,
                'applicant_client_id': _selectedCase?.applicantClientId,
                'respondent_name': _selectedCase?.respondentName,
                'respondent_client_id': _selectedCase?.respondentClientId,
                'hearing_mode': _selectedHearingMode,
                'assigned_to': _selectedAssigneeId,
                // Include summary only when selected date is in the past or today
                if (_isSelectedHearingDateInPast)
                  'summary': _hearingSummaryController.text.trim(),
                'firm_id': firmId,
                'last_hearing_date_id': _lastHearingDate?.id,
              }),
              'old_data': jsonEncode({
                'id': widget.hearingDate?.id,
                'date': widget.hearingDate?.date?.toIso8601String(),
                'case_id': widget.hearingDate?.caseId,
                'hearing_mode': widget.hearingDate?.hearingMode,
                'assigned_to': widget.hearingDate?.assignedTo,
                'summary': widget.hearingDate?.summary,
                'firm_id': widget.hearingDate?.firmId,
                'last_hearing_date_id': _lastHearingDate?.id,
              }),
            },
          );

          final recipientIds = await getApprovalRecipients(
            'calender_hearing_date',
          );
          if (recipientIds.isNotEmpty) {
            final notificationOp = SyncOp(
              tableName: 'notifications',
              type: SyncType.insert,
              description:
                  'Created approval notification for hearing date update',
              data: {
                'id': const Uuid().v4(),
                'title': 'Hearing Date Update Request',
                'text':
                    'A request to update hearing date has been submitted by ${user.name ?? 'Employee'}.',
                'route_page': 'global_approval_phone',
                'send_to': jsonEncode(recipientIds),
              },
            );

            if (mounted) {
              await LocalToCloud.syncData(
                context: context,
                ops: [op, notificationOp],
                onPop: () {
                  ToastService.show(
                    'Update request sent for approval',
                    type: ToastType.success,
                  );
                  widget.onCreated?.call();
                  // Close the drawer/dialog if still open
                  if (mounted && Navigator.canPop(context)) {
                    Navigator.pop(context);
                  }
                },
              );
            }
            return;
          }

          if (mounted) {
            await LocalToCloud.syncData(
              context: context,
              ops: [op],
              onPop: () {
                ToastService.show(
                  'Update request sent for approval',
                  type: ToastType.success,
                );
                widget.onCreated?.call();
                // Close the drawer/dialog if still open
                if (mounted && Navigator.canPop(context)) {
                  Navigator.pop(context);
                }
              },
            );
          }
        }
      } else {
        // INSERT flow
        final bool canCreate = permission.hasCanCreate;
        final bool createNeedsApproval = permission.hasCreateNeedsApproval;

        // Non-admin users without canCreate permission cannot create
        if (!isAdmin && !canCreate) {
          ToastService.show(
            'You do not have permission to create hearing dates',
            type: ToastType.error,
          );
          setState(() => _isSaving = false);
          return;
        }

        bool needsApproval = false;
        if (!isAdmin && canCreate && createNeedsApproval) {
          needsApproval = true;
        }

        if (needsApproval) {
          final approvalId = const Uuid().v4();
          op = SyncOp(
            tableName: 'global_approval',
            type: SyncType.insert,
            description: 'Sent new hearing date request for approval',
            data: {
              'id': approvalId,
              'description': 'New Hearing Date Request',
              'approval_type': 'Insert',
              'status': 'Pending',
              'action_by': user!.id,
              'firm_id': firmId,
              'table_name': 'hearing_date',
              'new_data': jsonEncode({
                'id': id,
                'date': _selectedHearingDate?.toIso8601String(),
                'case_id': _selectedCaseId,
                'case_number': _selectedCase?.caseNumber,
                'court_proceeding': _selectedCase?.courtProceeding,
                'applicant_name': _selectedCase?.applicantName,
                'applicant_client_id': _selectedCase?.applicantClientId,
                'respondent_name': _selectedCase?.respondentName,
                'respondent_client_id': _selectedCase?.respondentClientId,
                'hearing_mode': _selectedHearingMode,
                'assigned_to': _selectedAssigneeId,
                'summary': _hearingSummaryController.text.trim(),
                'firm_id': firmId,
                'last_hearing_date_id': _lastHearingDate?.id,
              }),
            },
          );

          final recipientIds = await getApprovalRecipients(
            'calender_hearing_date',
          );
          if (recipientIds.isNotEmpty) {
            final notificationOp = SyncOp(
              tableName: 'notifications',
              type: SyncType.insert,
              description: 'Created approval notification for hearing date',
              data: {
                'id': const Uuid().v4(),
                'title': 'New Hearing Date Request',
                'text':
                    'A new hearing date request has been initiated by ${user.name ?? 'Employee'}.',
                'route_page': 'global_approval_phone',
                'send_to': jsonEncode(recipientIds),
              },
            );

            if (mounted) {
              await LocalToCloud.syncData(
                context: context,
                ops: [op, notificationOp],
                onPop: () {
                  ToastService.show(
                    'Approval request sent successfully',
                    type: ToastType.success,
                  );
                  widget.onCreated?.call();
                  // Close the drawer/dialog if still open
                  if (mounted && Navigator.canPop(context)) {
                    Navigator.pop(context);
                  }
                },
              );
            }
            return;
          }

          // Fallback: Sync approval without notification if no recipients
          if (mounted) {
            await LocalToCloud.syncData(
              context: context,
              ops: [op],
              onPop: () {
                ToastService.show(
                  'Approval request sent successfully',
                  type: ToastType.success,
                );
                widget.onCreated?.call();
                // Close the drawer/dialog if still open
                if (mounted && Navigator.canPop(context)) {
                  Navigator.pop(context);
                }
              },
            );
          }
          return;
        } else {
          op = SyncOp(
            tableName: 'hearing_date',
            type: SyncType.insert,
            description: 'Created new hearing date',
            data: {
              'id': id,
              'date': _selectedHearingDate,
              'case_id': _selectedCaseId,
              'hearing_mode': _selectedHearingMode,
              'assigned_to': _selectedAssigneeId,
              'summary': _hearingSummaryController.text.trim(),
              'firm_id': firmId,
            },
          );
        }

        // Create notification for proxy advocate if assigned
        final syncOps = [op];
        if (_selectedAssigneeId != null && _selectedCase != null) {
          final caseNumber = _selectedCase!.caseNumber ?? 'N/A';
          final hearingDateStr = _selectedHearingDate != null
              ? '${_selectedHearingDate!.day.toString().padLeft(2, '0')}/${_selectedHearingDate!.month.toString().padLeft(2, '0')}/${_selectedHearingDate!.year}'
              : 'N/A';

          final proxyNotificationOp = SyncOp(
            tableName: 'notifications',
            type: SyncType.insert,
            description:
                'Created proxy assignment notification for hearing date',
            data: {
              'id': const Uuid().v4(),
              'title': 'Proxy Advocate Assignment',
              'text':
                  'You have been assigned as proxy advocate for hearing date of case $caseNumber on $hearingDateStr.',
              'route_page':
                  'calendar_hearings:${_selectedHearingDate?.toIso8601String().split('T').first ?? ''}',
              'send_to': jsonEncode([_selectedAssigneeId]),
            },
          );
          syncOps.add(proxyNotificationOp);
        }

        if (!mounted) return;
        await LocalToCloud.syncData(
          context: context,
          ops: syncOps,
          onPop: () {
            ToastService.show(
              needsApproval
                  ? 'Approval request sent successfully'
                  : 'Hearing date added successfully',
              type: ToastType.success,
            );
            widget.onCreated?.call();
            // Close the drawer/dialog if still open
            if (mounted && Navigator.canPop(context)) {
              Navigator.pop(context);
            }
          },
        );
      }
    } catch (e) {
      if (!mounted) return;
      ToastService.show(
        'Failed to save hearing date: $e',
        type: ToastType.error,
      );
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }
}
