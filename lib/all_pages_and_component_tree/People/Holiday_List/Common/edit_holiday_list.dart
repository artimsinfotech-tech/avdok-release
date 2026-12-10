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

/// Side panel for editing one existing `holiday_list` row.
///
/// Mirrors the header/footer of the add panel but works on a single holiday.
/// The date is checked against the rest of the firm's holidays (excluding this
/// row) so an unchanged date is still allowed.
class EditHolidayList extends StatefulWidget {
  /// Id of the `holiday_list` row being edited.
  final String holidayId;

  /// Current values, used to prefill the form.
  final DateTime holidayDate;
  final String holidayDetails;

  /// Financial year label (e.g. `2025-26`) used for the date picker bounds.
  final String? financialYear;

  final VoidCallback? onUpdated;

  const EditHolidayList({
    super.key,
    required this.holidayId,
    required this.holidayDate,
    required this.holidayDetails,
    this.financialYear,
    this.onUpdated,
  });

  @override
  State<EditHolidayList> createState() => _EditHolidayListState();
}

class _EditHolidayListState extends State<EditHolidayList> {
  static const String _tabId = 'holiday_list';

  final _formKey = GlobalKey<FormState>();
  final DateFormat _dateFormat = DateFormat('dd MMM yyyy');
  final DateFormat _isoDateFormat = DateFormat('yyyy-MM-dd');

  late final TextEditingController _dateController;
  late final TextEditingController _detailsController;

  DateTime? _date;
  bool _isSaving = false;

  bool get _isDesktop => !AppBreakpoints.isCompact(context);

  @override
  void initState() {
    super.initState();
    _date = widget.holidayDate;
    _dateController = TextEditingController(
      text: _dateFormat.format(widget.holidayDate),
    );
    _detailsController = TextEditingController(text: widget.holidayDetails);
  }

  @override
  void dispose() {
    _dateController.dispose();
    _detailsController.dispose();
    super.dispose();
  }

  // ── Current financial year bounds (organization FY) ───────────────────────

  /// Start year of the *current* financial year, derived from today's date.
  /// The picker is always limited to this year, even when the holiday being
  /// edited falls in an earlier financial year.
  int get _fyStartYear {
    if (widget.financialYear != null && widget.financialYear!.contains('-')) {
      final parts = widget.financialYear!.split('-');
      final parsed = int.tryParse(parts[0]);
      if (parsed != null) return parsed;
    }
    final targetDate = _date ?? widget.holidayDate;
    return FinancialYear.current.startYearOf(targetDate);
  }

  DateTime get _fyFirstDate {
    final start = _fyStartYear;
    final targetDate = _date ?? widget.holidayDate;
    if (targetDate.isBefore(FinancialYear.current.firstDay(start))) {
      return DateTime(targetDate.year, targetDate.month, 1);
    }
    return FinancialYear.current.firstDay(start);
  }

  DateTime get _fyLastDate {
    final start = _fyStartYear;
    final targetDate = _date ?? widget.holidayDate;
    if (targetDate.isAfter(FinancialYear.current.lastDay(start))) {
      return DateTime(targetDate.year, targetDate.month + 1, 0);
    }
    return FinancialYear.current.lastDay(start);
  }

  /// True when either field differs from the value the panel opened with.
  bool _checkHasChanges() {
    final initial = widget.holidayDate;
    final sameDate =
        _date != null &&
        _date!.year == initial.year &&
        _date!.month == initial.month &&
        _date!.day == initial.day;
    final sameDetails =
        _detailsController.text.trim() == widget.holidayDetails.trim();
    return !sameDate || !sameDetails;
  }

  Future<void> _pickDate() async {
    var initial = _date ?? widget.holidayDate;
    if (initial.isBefore(_fyFirstDate)) initial = _fyFirstDate;
    if (initial.isAfter(_fyLastDate)) initial = _fyLastDate;

    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: _fyFirstDate,
      lastDate: _fyLastDate,
    );
    if (picked == null) return;
    setState(() {
      _date = picked;
      _dateController.text = _dateFormat.format(picked);
    });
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
          'Are you sure you want to discard your changes? All edits will be lost.',
      confirmText: 'Discard',
      isDestructive: true,
      icon: Icons.delete_outline_rounded,
      onConfirm: () => Navigator.pop(context),
    );
  }

  Future<void> _handleSave() async {
    if (!Globals.checkInternetWithToast()) return;
    if (!_formKey.currentState!.validate()) return;

    final picked = _date;
    if (picked == null) {
      ToastService.show('Select a date', type: ToastType.error);
      return;
    }

    setState(() => _isSaving = true);

    try {
      final firmId = Globals.firmDetails?.id;
      if (firmId == null) {
        throw Exception('Firm ID not found');
      }

      final date = DateTime(picked.year, picked.month, picked.day);
      final details = _detailsController.text.trim();
      final label = '$details (${_dateFormat.format(date)})';

      // Another holiday already on this date? The edited row is excluded.
      final db = AppDatabase.instance;
      final clash =
          await (db.select(db.holidayLists)
                ..where(
                  (t) =>
                      t.firmId.equals(firmId) &
                      t.holidayDate.equals(date) &
                      t.rowDeleted.equals(false) &
                      t.id.equals(widget.holidayId).not(),
                )
                ..limit(1))
              .getSingleOrNull();

      if (clash != null) {
        if (mounted) {
          ToastService.show(
            'A holiday on ${_dateFormat.format(date)} already exists',
            type: ToastType.error,
          );
          setState(() => _isSaving = false);
        }
        return;
      }

      final permission = await userPermission(_tabId);
      final user = Globals.userDetails;
      final isAdmin =
          user?.admin == true ||
          user?.adminAdvocate == true ||
          user?.designationId == null;

      if (!mounted) return;

      final canUpdate = permission.hasCanUpdate;
      if (!isAdmin && !canUpdate) {
        ToastService.show(
          'You do not have permission to edit holidays',
          type: ToastType.error,
        );
        setState(() => _isSaving = false);
        return;
      }

      final needsApproval =
          !isAdmin && canUpdate && permission.hasUpdateNeedsApproval;

      final payload = {
        'id': widget.holidayId,
        'firm_id': firmId,
        'holiday_date': _isoDateFormat.format(date),
        'holiday_details': details,
      };

      final ops = <SyncOp>[];

      if (needsApproval) {
        ops.add(
          SyncOp(
            tableName: 'global_approval',
            type: SyncType.insert,
            description: 'Sent holiday update request for approval: $label',
            data: {
              'id': const Uuid().v4(),
              'description': 'Holiday Update Request: $label',
              'approval_type': 'Update',
              'status': 'Pending',
              'action_by': user!.id,
              'firm_id': firmId,
              'table_name': 'holiday_list',
              'update_or_delete_row_id': widget.holidayId,
              'new_data': jsonEncode(payload),
              'old_data': jsonEncode({
                'id': widget.holidayId,
                'firm_id': firmId,
                'holiday_date': _isoDateFormat.format(widget.holidayDate),
                'holiday_details': widget.holidayDetails,
              }),
            },
          ),
        );

        final recipientIds = await getApprovalRecipients(_tabId);
        if (recipientIds.isNotEmpty) {
          ops.add(
            SyncOp(
              tableName: 'notifications',
              type: SyncType.insert,
              description: 'Created approval notification for holiday update',
              data: {
                'id': const Uuid().v4(),
                'title': 'Holiday Update Request',
                'text':
                    'A request to update "${widget.holidayDetails}" has been submitted by ${user.name ?? 'Employee'}.',
                'route_page': 'global_approval_phone',
                'send_to': jsonEncode(recipientIds),
              },
            ),
          );
        }
      } else {
        ops.add(
          SyncOp(
            tableName: 'holiday_list',
            type: SyncType.update,
            description: 'Updated holiday: $label',
            data: payload,
          ),
        );
      }

      if (!mounted) return;
      await LocalToCloud.syncData(
        context: context,
        ops: ops,
        onPop: () {
          ToastService.show(
            needsApproval
                ? 'Update request sent for approval'
                : 'Holiday updated successfully',
            type: ToastType.success,
          );
          widget.onUpdated?.call();
        },
      );
    } catch (e) {
      if (!mounted) return;
      ToastService.show('Failed to update holiday: $e', type: ToastType.error);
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
                            Icons.edit_calendar_outlined,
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
                              'Edit Holiday',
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

              // Body
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Form(
                    key: _formKey,
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: colorScheme.surface,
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
                              color: colorScheme.primary.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'Holiday',
                              style: theme.textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: colorScheme.primary,
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          CustomTextField(
                            controller: _dateController,
                            title: 'Date',
                            hintText: 'Select date',
                            isRequired: true,
                            readOnly: true,
                            onTap: _pickDate,
                            showTrailingIcon: true,
                            trailingIcon: Icons.calendar_today_rounded,
                          ),
                          const SizedBox(height: 12),
                          CustomTextField(
                            controller: _detailsController,
                            title: 'Holiday Details',
                            hintText: 'Enter holiday details',
                            isRequired: true,
                            capitalization: TextCapitalization.words,
                            onChanged: (_) => setState(() {}),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              // Action button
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
                            'Update Holiday',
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
