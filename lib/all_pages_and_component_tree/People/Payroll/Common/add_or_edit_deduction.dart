import 'package:avdok/Global/layout/responsive_layout.dart';

import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../services/globals.dart';
import 'month_year_picker.dart';
import 'recurring_payroll_item.dart';

/// Right-side drawer for adding or editing a recurring payroll deduction
/// (Other Deductions tab of the payroll details panel). Mirrors the drawer
/// style of the Add / Edit District panel.
class AddOrEditDeduction extends StatefulWidget {
  /// Existing deduction when editing; null when adding a new one.
  final RecurringPayrollItem? item;
  final bool edit;

  /// ID of the employee this deduction belongs to.
  final String? employeeId;

  /// Called with the saved item — the caller replaces the existing row when
  /// [edit] is true, prepends a new row otherwise.
  final void Function(RecurringPayrollItem item)? onSaved;

  const AddOrEditDeduction({
    super.key,
    this.item,
    this.edit = false,
    this.employeeId,
    this.onSaved,
  });

  @override
  State<AddOrEditDeduction> createState() => _AddOrEditDeductionState();
}

class _AddOrEditDeductionState extends State<AddOrEditDeduction> {
  static const List<String> _categories = [
    'Advance Recovery',
    'Asset Recovery',
    'Insurance Premium',
    'Loan Recovery',
    'Penalty',
    'Other',
  ];

  final _formKey = GlobalKey<FormState>();
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _descriptionController = TextEditingController();
  final TextEditingController _startMonthController = TextEditingController();
  final TextEditingController _endMonthController = TextEditingController();
  String _selectedCategory = _categories.first;
  DateTime _startMonth = _currentMonthStart();
  DateTime? _endMonth;
  bool _isOngoing = false;
  bool _isSaving = false;

  /// Whether the user has explicitly picked a start month. The End Month
  /// field stays disabled until then.
  bool _startMonthSelected = false;

  @override
  void initState() {
    super.initState();
    final item = widget.item;
    if (widget.edit && item != null) {
      _nameController.text = item.name;
      _amountController.text = item.amount == item.amount.roundToDouble()
          ? item.amount.round().toString()
          : item.amount.toString();
      _descriptionController.text = item.description;
      _selectedCategory = _categories.contains(item.category)
          ? item.category
          : _categories.first;
      _startMonth = item.startMonth;
      _endMonth = item.endMonth;
      _isOngoing = item.endMonth == null;
      _startMonthSelected = true;
      _startMonthController.text = DateFormat(
        'MMM yyyy',
      ).format(item.startMonth);
      if (item.endMonth != null) {
        _endMonthController.text = DateFormat(
          'MMM yyyy',
        ).format(item.endMonth!);
      }
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _amountController.dispose();
    _descriptionController.dispose();
    _startMonthController.dispose();
    _endMonthController.dispose();
    super.dispose();
  }

  /// First day of the running month — the default start month for new items
  /// and the "untouched" baseline for change detection.
  static DateTime _currentMonthStart() {
    final now = DateTime.now();
    return DateTime(now.year, now.month);
  }

  /// Zero-based month index (year * 12 + month) used for month comparisons.
  int _monthIndex(DateTime m) => m.year * 12 + m.month;

  bool _isSameMonth(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month;

  bool _checkHasChanges() {
    final initial = widget.edit ? widget.item : null;

    if (initial == null) {
      return _nameController.text.trim().isNotEmpty ||
          _amountController.text.trim().isNotEmpty ||
          _descriptionController.text.trim().isNotEmpty ||
          _selectedCategory != _categories.first ||
          _startMonthSelected ||
          _endMonth != null;
    }

    if (_nameController.text.trim() != initial.name) return true;
    if ((double.tryParse(_amountController.text.trim()) ?? 0) !=
        initial.amount) {
      return true;
    }
    if (_descriptionController.text.trim() != initial.description) return true;
    if (_selectedCategory != initial.category) return true;
    if (!_isSameMonth(_startMonth, initial.startMonth)) return true;
    if (_isOngoing) return initial.endMonth != null;
    if (initial.endMonth == null) return true;
    return !_isSameMonth(_endMonth!, initial.endMonth!);
  }

  Future<void> _pickStartMonth() async {
    final picked = await showMonthYearPicker(
      context,
      initialMonth: _startMonth,
      // Start month cannot be earlier than the running month.
      firstSelectableMonth: _currentMonthStart(),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _startMonth = picked;
      _startMonthSelected = true;
      _startMonthController.text = DateFormat('MMM yyyy').format(picked);
      // A previously picked end month is dropped when the new start month
      // makes it invalid (end cannot be earlier than start).
      if (_endMonth != null &&
          _monthIndex(_endMonth!) < _monthIndex(_startMonth)) {
        _endMonth = null;
        _endMonthController.text = '';
      }
    });
  }

  Future<void> _pickEndMonth() async {
    final picked = await showMonthYearPicker(
      context,
      initialMonth:
          _endMonth ?? DateTime(_startMonth.year, _startMonth.month + 6),
      // End month cannot be earlier than the selected start month.
      firstSelectableMonth: _startMonth,
    );
    if (picked != null && mounted) {
      setState(() {
        _endMonth = picked;
        _endMonthController.text = DateFormat('MMM yyyy').format(picked);
      });
    }
  }

  Future<void> _handleSave() async {
    if (!_formKey.currentState!.validate()) return;

    if (!_startMonthSelected) {
      ToastService.show('Please select a start month', type: ToastType.error);
      return;
    }

    final amount = double.tryParse(_amountController.text.trim()) ?? 0;
    if (amount <= 0) {
      ToastService.show('Enter a valid amount', type: ToastType.error);
      return;
    }

    if (!_isOngoing) {
      if (_endMonth == null) {
        ToastService.show(
          'Select an end month or mark the deduction as ongoing',
          type: ToastType.error,
        );
        return;
      }
      if (_monthIndex(_endMonth!) < _monthIndex(_startMonth)) {
        ToastService.show(
          'End month cannot be earlier than the start month',
          type: ToastType.error,
        );
        return;
      }
    }

    // ── Edit mode: no changes → just close ──────────────────────────────────
    if (widget.edit && !_checkHasChanges()) {
      Navigator.pop(context);
      return;
    }

    setState(() {
      _isSaving = true;
    });

    try {
      final firmId = Globals.firmDetails?.id ?? Globals.userDetails?.firmId;
      if (firmId == null) {
        throw Exception('Firm ID not found');
      }

      final id = widget.item?.id ?? const Uuid().v4();
      final name = _nameController.text.trim();

      // Check for uniqueness
      final db = AppDatabase.instance;
      final existing =
          await (db.select(db.empPayrollDeductions)
                ..where(
                  (t) =>
                      t.firmId.equals(firmId) &
                      (widget.employeeId != null
                          ? t.employeeId.equals(widget.employeeId!)
                          : const Constant(true)) &
                      t.name.lower().equals(name.toLowerCase()) &
                      t.rowDeleted.equals(false),
                )
                ..limit(1))
              .getSingleOrNull();

      if (existing != null && existing.id != widget.item?.id) {
        if (mounted) {
          ToastService.show(
            'Deduction with this name already exists',
            type: ToastType.error,
          );
          setState(() => _isSaving = false);
        }
        return;
      }

      // Permission Check
      final permission = await userPermission('payroll');
      final user = Globals.userDetails;
      final isAdmin =
          user?.admin == true ||
          user?.adminAdvocate == true ||
          user?.designationId == null;

      if (!isAdmin) {
        if (widget.edit && !permission.hasCanUpdate) {
          if (mounted) {
            ToastService.show(
              'You do not have permission to update payroll',
              type: ToastType.error,
            );
            setState(() => _isSaving = false);
          }
          return;
        }
        // Add is also gated by `canUpdate` on the `payroll` tab (not
        // `canCreate`), to match the panel button visibility.
        if (!widget.edit && !permission.hasCanUpdate) {
          if (mounted) {
            ToastService.show(
              'You do not have permission to add payroll',
              type: ToastType.error,
            );
            setState(() => _isSaving = false);
          }
          return;
        }
      }

      final item = RecurringPayrollItem(
        id: id,
        name: name,
        amount: amount,
        startMonth: _startMonth,
        endMonth: _isOngoing ? null : _endMonth,
        frequency: widget.item?.frequency ?? 'Monthly',
        status: widget.item?.status ?? 'Active',
        category: _selectedCategory,
        description: _descriptionController.text.trim(),
      );

      final ok = await LocalToCloud.saveEmpPayrollDeduction(
        id: item.id,
        firmId: firmId,
        employeeId: widget.employeeId,
        name: item.name,
        amount: item.amount,
        category: item.category,
        frequency: item.frequency,
        startMonth: item.startMonthKey,
        endMonth: item.endMonthKey,
        isOngoing: item.endMonth == null,
        status: item.status,
        description: item.description,
      );

      if (!ok) {
        return;
      }

      if (!mounted) return;
      ToastService.show(
        widget.edit
            ? 'Deduction updated successfully'
            : 'Deduction added successfully',
        type: ToastType.success,
      );
      widget.onSaved?.call(item);
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      ToastService.show('Failed to save deduction: $e', type: ToastType.error);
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

    final isWide = !AppBreakpoints.isCompact(context);

    final endMonthBeforeStart =
        !_isOngoing &&
        _endMonth != null &&
        _monthIndex(_endMonth!) < _monthIndex(_startMonth);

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
              'Are you sure you want to discard this deduction? All entered '
              'data will be lost.',
          confirmText: 'Discard',
          isDestructive: true,
          icon: Icons.delete_outline_rounded,
          onConfirm: () => Navigator.pop(context),
        );
      },
      child: SafeArea(
        child: Container(
          width: isWide ? 500 : double.infinity,
          constraints: BoxConstraints(maxWidth: isWide ? 500 : double.infinity),
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: isWide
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
                            color: colorScheme.error.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Icon(
                            widget.edit
                                ? Icons.edit_outlined
                                : Icons.remove_circle_outline_rounded,
                            color: colorScheme.error,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          widget.edit ? 'Edit Deduction' : 'Add Deduction',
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
                              'Are you sure you want to discard this deduction? '
                              'All entered data will be lost.',
                          confirmText: 'Discard',
                          isDestructive: true,
                          icon: Icons.delete_outline_rounded,
                          onConfirm: () => Navigator.pop(context),
                        );
                      },
                      icon: const Icon(Icons.close_rounded),
                      tooltip: 'Close',
                    ),
                  ],
                ),
              ),

              // Form
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CustomTextField(
                          controller: _nameController,
                          title: 'Deduction Name',
                          hintText: 'e.g. Salary Advance Recovery',
                          isRequired: true,
                          capitalization: TextCapitalization.words,
                          onChanged: (_) => setState(() {}),
                        ),
                        const SizedBox(height: 16),

                        // Amount & Category
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: CustomTextField(
                                controller: _amountController,
                                title: 'Amount (₹)',
                                hintText: 'Monthly amount',
                                isRequired: true,
                                isOnlyNumber: true,
                                onChanged: (_) => setState(() {}),
                              ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: CustomDropdown<String>(
                                value: _selectedCategory,
                                title: 'Category',
                                hintText: 'Select category',
                                items: [
                                  for (final category in _categories)
                                    DropdownMenuItem<String>(
                                      value: category,
                                      child: Text(category),
                                    ),
                                ],
                                onChanged: (value) {
                                  if (value != null) {
                                    setState(() => _selectedCategory = value);
                                  }
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),

                        // Start & End month
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: CustomTextField(
                                controller: _startMonthController,
                                title: 'Start Month',
                                hintText: 'Select month',
                                isRequired: true,
                                readOnly: true,
                                showTrailingIcon: true,
                                trailingIcon: Icons.calendar_today_outlined,
                                onTap: _pickStartMonth,
                              ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: CustomTextField(
                                controller: _endMonthController,
                                title: 'End Month',
                                hintText: _isOngoing
                                    ? 'Ongoing'
                                    : (!_startMonthSelected
                                          ? 'Select start month first'
                                          : 'Select month'),
                                isRequired: !_isOngoing,
                                validate: !_isOngoing,
                                readOnly: true,
                                fillColor: (_isOngoing || !_startMonthSelected)
                                    ? colorScheme.outline.withValues(alpha: 0.4)
                                    : null,
                                showTrailingIcon: true,
                                trailingIcon: Icons.calendar_today_outlined,
                                onTap: () {
                                  if (_isOngoing) {
                                    ToastService.show(
                                      'Uncheck "Ongoing" to specify an end month',
                                      type: ToastType.error,
                                    );
                                    return;
                                  }
                                  if (!_startMonthSelected) {
                                    ToastService.show(
                                      'Please select a start month first',
                                      type: ToastType.error,
                                    );
                                    return;
                                  }
                                  _pickEndMonth();
                                },
                              ),
                            ),
                          ],
                        ),
                        if (endMonthBeforeStart)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              'End month cannot be earlier than the start month',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.error,
                              ),
                            ),
                          ),
                        const SizedBox(height: 4),

                        // Ongoing toggle
                        InkWell(
                          onTap: () {
                            setState(() {
                              _isOngoing = !_isOngoing;
                              if (_isOngoing) {
                                _endMonth = null;
                                _endMonthController.text = '';
                              }
                            });
                          },
                          borderRadius: BorderRadius.circular(8),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              children: [
                                Checkbox(
                                  value: _isOngoing,
                                  onChanged: (value) {
                                    setState(() {
                                      _isOngoing = value ?? false;
                                      if (_isOngoing) {
                                        _endMonth = null;
                                        _endMonthController.text = '';
                                      }
                                    });
                                  },
                                ),
                                Expanded(
                                  child: Text(
                                    'Ongoing (No fixed end date)',
                                    style: theme.textTheme.bodyMedium,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Description
                        CustomTextField(
                          controller: _descriptionController,
                          title: 'Description / Remarks',
                          hintText:
                              'Purpose or details for this recurring deduction…',
                          minLines: 3,
                          maxLines: 3,
                          capitalization: TextCapitalization.sentences,
                          onChanged: (_) => setState(() {}),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Action Button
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
                    onPressed:
                        (_isSaving || (widget.edit && !_checkHasChanges()))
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
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Text(
                            widget.edit ? 'Update Deduction' : 'Add Deduction',
                            style: const TextStyle(fontWeight: FontWeight.bold),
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

/// Opens the Add / Edit Deduction panel: a full-height modal bottom sheet
/// with safe area on phone, the right-side slide-in drawer on web/desktop
/// (same adaptive presentation as the loan panels).
void showAddOrEditDeduction(
  BuildContext context, {
  RecurringPayrollItem? item,
  String? employeeId,
  void Function(RecurringPayrollItem item)? onSaved,
}) {
  final isDesktop = !AppBreakpoints.isCompact(context);
  if (!isDesktop) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => FractionallySizedBox(
        heightFactor: 1,
        child: AddOrEditDeduction(
          item: item,
          edit: item != null,
          employeeId: employeeId,
          onSaved: onSaved,
        ),
      ),
    );
    return;
  }

  showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Add Deduction',
    barrierColor: Colors.black.withValues(alpha: 0.5),
    transitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (context, animation, secondaryAnimation) {
      return Align(
        alignment: Alignment.centerRight,
        child: Material(
          color: Colors.transparent,
          child: AddOrEditDeduction(
            item: item,
            edit: item != null,
            employeeId: employeeId,
            onSaved: onSaved,
          ),
        ),
      );
    },
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      return SlideTransition(
        position: Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero)
            .animate(
              CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
            ),
        child: child,
      );
    },
  );
}
