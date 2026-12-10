import 'package:avdok/Global/functions/financial_year.dart';
import 'dart:convert';
import 'package:avdok/Global/layout/responsive_layout.dart';

import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/functions/notification_recipients.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../services/globals.dart';

/// Editable state for one holiday row inside [AddHolidayList].
class _HolidayRowData {
  final String key;
  final TextEditingController dateController;
  final TextEditingController toDateController;
  final TextEditingController detailsController;
  DateTime? date;

  /// When true the row covers `date` → `toDate` (inclusive), one holiday/day.
  bool isRange = false;
  DateTime? toDate;

  _HolidayRowData()
    : key = const Uuid().v4(),
      dateController = TextEditingController(),
      toDateController = TextEditingController(),
      detailsController = TextEditingController();

  bool get isEmpty =>
      date == null &&
      toDate == null &&
      detailsController.text.trim().isEmpty;

  /// Every day this row stands for (just `date` unless it is a range).
  List<DateTime> get expandedDates {
    final start = date;
    if (start == null) return const [];
    final from = DateTime(start.year, start.month, start.day);
    final end = isRange ? toDate : null;
    if (end == null) return [from];
    final last = DateTime(end.year, end.month, end.day);
    final days = <DateTime>[];
    for (
      var d = from;
      !d.isAfter(last);
      d = DateTime(d.year, d.month, d.day + 1)
    ) {
      days.add(d);
    }
    return days;
  }

  void dispose() {
    dateController.dispose();
    toDateController.dispose();
    detailsController.dispose();
  }
}

/// Side panel for adding holidays for a financial year.
///
/// Every row is saved as its own `holiday_list` row. Duplicate dates — both
/// within the panel and against what is already stored — are rejected before
/// anything is written. Editing an existing holiday lives in
/// `edit_holiday_list.dart`.
class AddHolidayList extends StatefulWidget {
  final VoidCallback? onCreated;

  /// Financial year label (e.g. `2025-26`) used for the date picker bounds.
  final String? financialYear;

  const AddHolidayList({super.key, this.onCreated, this.financialYear});

  @override
  State<AddHolidayList> createState() => _AddHolidayListState();
}

class _AddHolidayListState extends State<AddHolidayList> {
  final _formKey = GlobalKey<FormState>();
  final DateFormat _dateFormat = DateFormat('dd MMM yyyy');

  final List<_HolidayRowData> _rows = [];

  static const String _tabId = 'holiday_list';

  final DateFormat _isoDateFormat = DateFormat('yyyy-MM-dd');

  bool _isSaving = false;

  bool get _isDesktop => !AppBreakpoints.isCompact(context);

  @override
  void initState() {
    super.initState();
    _rows.add(_HolidayRowData());
  }

  @override
  void dispose() {
    for (final row in _rows) {
      row.dispose();
    }
    super.dispose();
  }

  // ── Current financial year bounds (organization FY) ───────────────────────

  /// Start year of the *current* financial year, derived from today's date.
  /// The picker is always limited to this year regardless of which financial
  /// year the list page happens to be showing.
  int get _fyStartYear {
    if (widget.financialYear != null && widget.financialYear!.contains('-')) {
      final parts = widget.financialYear!.split('-');
      final parsed = int.tryParse(parts[0]);
      if (parsed != null) return parsed;
    }
    final now = DateTime.now();
    return FinancialYear.current.startYearOf(now);
  }

  DateTime get _fyFirstDate => FinancialYear.current.firstDay(_fyStartYear);
  DateTime get _fyLastDate => FinancialYear.current.lastDay(_fyStartYear);

  bool _checkHasChanges() => _rows.any((r) => !r.isEmpty);

  void _addRow() {
    setState(() => _rows.add(_HolidayRowData()));
  }

  void _removeRow(int index) {
    setState(() {
      final row = _rows.removeAt(index);
      row.dispose();
      if (_rows.isEmpty) _rows.add(_HolidayRowData());
    });
  }

  Future<void> _pickDate(_HolidayRowData row) async {
    final initial = row.date ?? _initialPickerDate();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: _fyFirstDate,
      lastDate: _fyLastDate,
    );
    if (picked == null) return;
    setState(() {
      row.date = picked;
      row.dateController.text = _dateFormat.format(picked);
      // A "to" date before the new "from" date is no longer valid.
      if (row.toDate != null && row.toDate!.isBefore(picked)) {
        row.toDate = null;
        row.toDateController.clear();
      }
    });
  }

  Future<void> _pickToDate(_HolidayRowData row) async {
    final from = row.date;
    if (from == null) {
      ToastService.show('Select the from date first', type: ToastType.error);
      return;
    }
    final picked = await showDatePicker(
      context: context,
      initialDate: row.toDate ?? from,
      firstDate: from,
      lastDate: _fyLastDate,
    );
    if (picked == null) return;
    setState(() {
      row.toDate = picked;
      row.toDateController.text = _dateFormat.format(picked);
    });
  }

  void _setRange(_HolidayRowData row, bool value) {
    setState(() {
      row.isRange = value;
      if (!value) {
        row.toDate = null;
        row.toDateController.clear();
      }
    });
  }

  DateTime _initialPickerDate() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (today.isBefore(_fyFirstDate)) return _fyFirstDate;
    if (today.isAfter(_fyLastDate)) return _fyLastDate;
    return today;
  }

  void _confirmClose() {
    if (!_checkHasChanges()) {
      Navigator.pop(context);
      return;
    }

    ConfirmationDialog.show(
      context: context,
      title: 'Discard Changes?',
      message:
          'Are you sure you want to discard these holidays? All entered data will be lost.',
      confirmText: 'Discard',
      isDestructive: true,
      icon: Icons.delete_outline_rounded,
      onConfirm: () => Navigator.pop(context),
    );
  }

  Future<void> _handleSave() async {
    if (!Globals.checkInternetWithToast()) return;
    if (!_formKey.currentState!.validate()) return;

    final filled = _rows.where((r) => !r.isEmpty).toList();
    if (filled.isEmpty) return;

    // Every filled row needs both a date and details.
    if (filled.any((r) => r.date == null)) {
      ToastService.show(
        'Select a date for each holiday',
        type: ToastType.error,
      );
      return;
    }

    // A range row needs its "to" date.
    if (filled.any((r) => r.isRange && r.toDate == null)) {
      ToastService.show(
        'Select a to date for each date range',
        type: ToastType.error,
      );
      return;
    }

    // Reject duplicate dates entered inside the panel itself (ranges are
    // expanded so overlapping rows are caught too).
    final seen = <String>{};
    for (final row in filled) {
      for (final d in row.expandedDates) {
        if (!seen.add(_isoDateFormat.format(d))) {
          ToastService.show(
            'Duplicate date in the list: ${_dateFormat.format(d)}',
            type: ToastType.error,
          );
          return;
        }
      }
    }

    setState(() => _isSaving = true);

    try {
      final firmId = Globals.firmDetails?.id;
      if (firmId == null) {
        throw Exception('Firm ID not found');
      }

      // Reject dates that already exist for this firm.
      final db = AppDatabase.instance;
      for (final row in filled) {
        for (final date in row.expandedDates) {
          final existing =
              await (db.select(db.holidayLists)
                    ..where(
                      (t) =>
                          t.firmId.equals(firmId) &
                          t.holidayDate.equals(date) &
                          t.rowDeleted.equals(false),
                    )
                    ..limit(1))
                  .getSingleOrNull();

          if (existing != null) {
            if (mounted) {
              ToastService.show(
                'A holiday on ${_dateFormat.format(date)} already exists',
                type: ToastType.error,
              );
              setState(() => _isSaving = false);
            }
            return;
          }
        }
      }

      final permission = await userPermission(_tabId);
      final user = Globals.userDetails;
      final isAdmin =
          user?.admin == true ||
          user?.adminAdvocate == true ||
          user?.designationId == null;

      if (!mounted) return;

      final needsApproval =
          !isAdmin &&
          permission.hasCanCreate &&
          permission.hasCreateNeedsApproval;

      final ops = <SyncOp>[];

      // One holiday_list row per day; a range becomes several rows that share
      // the same holiday name.
      final entries = <({DateTime date, String details})>[
        for (final row in filled)
          for (final d in row.expandedDates)
            (date: d, details: row.detailsController.text.trim()),
      ];

      for (final entry in entries) {
        final id = const Uuid().v4();
        final date = entry.date;
        final details = entry.details;
        final label = '$details (${_dateFormat.format(date)})';

        final payload = {
          'id': id,
          'firm_id': firmId,
          'holiday_date': _isoDateFormat.format(date),
          'holiday_details': details,
        };

        if (needsApproval) {
          ops.add(
            SyncOp(
              tableName: 'global_approval',
              type: SyncType.insert,
              description: 'Sent new holiday request for approval: $label',
              data: {
                'id': const Uuid().v4(),
                'description': 'New Holiday Request: $label',
                'approval_type': 'Insert',
                'status': 'Pending',
                'action_by': user!.id,
                'firm_id': firmId,
                'table_name': 'holiday_list',
                'new_data': jsonEncode(payload),
              },
            ),
          );
        } else {
          ops.add(
            SyncOp(
              tableName: 'holiday_list',
              type: SyncType.insert,
              description: 'Created new holiday: $label',
              data: payload,
            ),
          );
        }
      }

      if (needsApproval) {
        final recipientIds = await getApprovalRecipients(_tabId);
        if (recipientIds.isNotEmpty) {
          final count = entries.length;
          ops.add(
            SyncOp(
              tableName: 'notifications',
              type: SyncType.insert,
              description: 'Created approval notification for holiday list',
              data: {
                'id': const Uuid().v4(),
                'title': 'New Holiday Request',
                'text':
                    'A request to add $count holiday${count == 1 ? '' : 's'} has been submitted by ${user?.name ?? 'Employee'}.',
                'route_page': 'global_approval_phone',
                'send_to': jsonEncode(recipientIds),
              },
            ),
          );
        }
      }

      if (!mounted) return;
      await LocalToCloud.syncData(
        context: context,
        ops: ops,
        onPop: () {
          ToastService.show(
            needsApproval
                ? 'Approval request sent successfully'
                : 'Holiday added successfully',
            type: ToastType.success,
          );
          widget.onCreated?.call();
        },
      );
    } catch (e) {
      if (!mounted) return;
      ToastService.show('Failed to save holiday: $e', type: ToastType.error);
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

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _confirmClose();
      },
      child: SafeArea(
        child: Container(
          width: _isDesktop ? 500 : double.infinity,
          constraints: BoxConstraints(
            maxWidth: _isDesktop ? 500 : double.infinity,
          ),
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: _isDesktop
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
                            Icons.celebration_outlined,
                            color: colorScheme.primary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'New Holiday',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            if (widget.financialYear != null)
                              Text(
                                'FY ${widget.financialYear}',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                    IconButton(
                      onPressed: _confirmClose,
                      icon: const Icon(Icons.close_rounded),
                      tooltip: 'Close',
                    ),
                  ],
                ),
              ),

              // Body: dynamic holiday rows
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (int i = 0; i < _rows.length; i++)
                          Padding(
                            key: ValueKey(_rows[i].key),
                            padding: EdgeInsets.only(
                              bottom: i == _rows.length - 1 ? 0 : 16,
                            ),
                            child: _buildHolidayCard(
                              index: i,
                              row: _rows[i],
                              colorScheme: colorScheme,
                              theme: theme,
                            ),
                          ),
                        const SizedBox(height: 16),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: _addRow,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: colorScheme.primary,
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              side: BorderSide(
                                color: colorScheme.primary.withValues(
                                  alpha: 0.5,
                                ),
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            icon: const Icon(Icons.add_rounded, size: 20),
                            label: const Text(
                              'Add More',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Action Buttons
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
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text(
                            'Add Holidays',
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

  Widget _buildHolidayCard({
    required int index,
    required _HolidayRowData row,
    required ColorScheme colorScheme,
    required ThemeData theme,
  }) {
    final canDelete = _rows.length > 1;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: colorScheme.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  'Holiday ${index + 1}',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: colorScheme.primary,
                  ),
                ),
              ),
              const Spacer(),
              IconButton(
                onPressed: canDelete ? () => _removeRow(index) : null,
                icon: const Icon(Icons.delete_outline_rounded, size: 20),
                color: colorScheme.error,
                tooltip: 'Remove holiday',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              ),
            ],
          ),
          const SizedBox(height: 12),
          CheckboxListTile(
            value: row.isRange,
            onChanged: (v) => _setRange(row, v ?? false),
            title: const Text('Multiple days (from – to)'),
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
            dense: true,
          ),
          const SizedBox(height: 4),
          if (row.isRange) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: CustomTextField(
                    controller: row.dateController,
                    title: 'From Date',
                    hintText: 'Select date',
                    isRequired: true,
                    readOnly: true,
                    onTap: () => _pickDate(row),
                    showTrailingIcon: true,
                    trailingIcon: Icons.calendar_today_rounded,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: CustomTextField(
                    controller: row.toDateController,
                    title: 'To Date',
                    hintText: 'Select date',
                    isRequired: true,
                    readOnly: true,
                    onTap: () => _pickToDate(row),
                    showTrailingIcon: true,
                    trailingIcon: Icons.calendar_today_rounded,
                  ),
                ),
              ],
            ),
            if (row.expandedDates.length > 1)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '${row.expandedDates.length} days will be added',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
          ] else
            CustomTextField(
              controller: row.dateController,
              title: 'Date',
              hintText: 'Select date',
              isRequired: true,
              readOnly: true,
              onTap: () => _pickDate(row),
              showTrailingIcon: true,
              trailingIcon: Icons.calendar_today_rounded,
            ),
          const SizedBox(height: 12),
          CustomTextField(
            controller: row.detailsController,
            title: 'Holiday Details',
            hintText: 'Enter holiday details',
            isRequired: true,
            capitalization: TextCapitalization.words,
            onChanged: (_) => setState(() {}),
          ),
        ],
      ),
    );
  }
}
