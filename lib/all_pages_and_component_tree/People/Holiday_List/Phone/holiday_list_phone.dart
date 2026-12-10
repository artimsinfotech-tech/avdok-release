import 'package:avdok/Global/functions/financial_year.dart';
import 'package:avdok/Global/widgets/app_back_button.dart';
import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/functions/notification_recipients.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../services/approval_service.dart';
import '../../../../services/globals.dart';
import '../Common/add_holiday_list.dart';
import '../Common/edit_holiday_list.dart';
import '../Common/holiday_list_shared.dart';

/// Phone layout for People ▸ Holiday List.
///
/// Same structure as the web page — financial-year selector on its own row,
/// three standalone stat cards, then every month of the year as a full-width
/// card with its holidays inside — laid out in a single column and with row
/// actions collapsed into an overflow menu.
class HolidayListPhone extends StatefulWidget {
  const HolidayListPhone({super.key});

  @override
  State<HolidayListPhone> createState() => _HolidayListPhoneState();
}

class _HolidayListPhoneState extends State<HolidayListPhone> {
  static const String _tabId = 'holiday_list';

  static final DateFormat _dateFormat = DateFormat('dd MMM yyyy');
  static final DateFormat _isoDateFormat = DateFormat('yyyy-MM-dd');

  bool _isAdmin = false;
  Permission? _holidayPermission;
  StreamSubscription<Permission>? _permissionSub;

  late List<String> _financialYears;
  late String _selectedFy;

  /// Holidays for [_selectedFy], kept live by [_setupHolidayStream].
  List<HolidayEntry> _holidays = <HolidayEntry>[];
  StreamSubscription<List<HolidayList>>? _holidaySub;
  bool _isLoading = true;

  /// Ids with an open `global_approval` request. Those rows are locked so a
  /// second, conflicting request cannot be raised on top of the first.
  Set<String> _pendingApprovalIds = <String>{};
  StreamSubscription<List<String>>? _pendingSub;

  @override
  void initState() {
    super.initState();
    _isAdmin =
        Globals.userDetails?.admin == true ||
        Globals.userDetails?.adminAdvocate == true;
    _financialYears = buildFinancialYears(Globals.firmDetails?.createdAt);
    _selectedFy = currentFinancialYear();
    _setupPermissionStream();
    _setupHolidayStream();
    _setupPendingApprovalStream();
  }

  @override
  void dispose() {
    _permissionSub?.cancel();
    _holidaySub?.cancel();
    _pendingSub?.cancel();
    super.dispose();
  }

  void _setupPermissionStream() {
    _permissionSub?.cancel();
    _permissionSub = watchUserPermission(_tabId).listen((perm) {
      if (!mounted) return;
      setState(() => _holidayPermission = perm);
    });
  }

  void _setupPendingApprovalStream() {
    _pendingSub?.cancel();
    _pendingSub = ApprovalService.watchPendingApprovalIds(_tabId).listen((ids) {
      if (!mounted) return;
      setState(() => _pendingApprovalIds = ids.toSet());
    });
  }

  /// Watches `holiday_list` for the firm, scoped to the selected financial
  /// year (1 Apr → 31 Mar). Re-created whenever the year changes.
  void _setupHolidayStream() {
    _holidaySub?.cancel();

    final firmId = Globals.firmDetails?.id;
    if (firmId == null) {
      setState(() {
        _holidays = <HolidayEntry>[];
        _isLoading = false;
      });
      return;
    }

    final db = AppDatabase.instance;
    final first = FinancialYear.current.firstDay(_fyStartYear);
    final last = FinancialYear.current.lastDay(_fyStartYear);

    final query = db.select(db.holidayLists)
      ..where(
        (t) =>
            t.firmId.equals(firmId) &
            t.rowDeleted.equals(false) &
            t.holidayDate.isBetweenValues(first, last),
      )
      ..orderBy([(t) => OrderingTerm.asc(t.holidayDate)]);

    _holidaySub = query.watch().listen((rows) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _holidays = [
          for (final row in rows)
            if (row.holidayDate != null)
              HolidayEntry(
                id: row.id,
                name: row.holidayDetails ?? '',
                date: row.holidayDate!,
              ),
        ];
      });
    });
  }

  int get _fyStartYear => financialYearStart(_selectedFy);

  List<DateTime> get _fyMonths => financialYearMonths(_fyStartYear);

  void _onFyChanged(String fy) {
    if (fy == _selectedFy) return;
    setState(() {
      _selectedFy = fy;
      _isLoading = true;
    });
    _setupHolidayStream();
  }

  DateTime get _today => holidayDayOf(DateTime.now());

  /// A holiday falling today counts as upcoming, not completed.
  bool _isUpcoming(HolidayEntry h) => !holidayDayOf(h.date).isBefore(_today);

  bool get _canCreate =>
      _isAdmin || (_holidayPermission?.canCreate.contains(_tabId) ?? false);

  bool get _canUpdate =>
      _isAdmin || (_holidayPermission?.canUpdate.contains(_tabId) ?? false);

  bool get _canDelete =>
      _isAdmin || (_holidayPermission?.canDelete.contains(_tabId) ?? false);

  List<HolidayEntry> _holidaysIn(DateTime month) {
    final list = _holidays
        .where((h) => h.date.year == month.year && h.date.month == month.month)
        .toList();
    list.sort((a, b) => a.date.compareTo(b.date));
    return list;
  }

  // ── Sheets ───────────────────────────────────────────────────────────────

  /// Slides a full-height panel up from the bottom, matching the other phone
  /// pages (leave type, district, …).
  void _showSheet(WidgetBuilder builder) {
    FocusManager.instance.primaryFocus?.unfocus();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => Center(child: builder(sheetContext)),
    );
  }

  void _showAddSheet() {
    if (!Globals.checkInternetWithToast()) return;
    _showSheet(
      (sheetContext) => AddHolidayList(
        financialYear: _selectedFy,
        onCreated: () => Navigator.pop(sheetContext),
      ),
    );
  }

  // ── Row actions ──────────────────────────────────────────────────────────

  void _handleEdit(HolidayEntry holiday) {
    if (!Globals.checkInternetWithToast()) return;
    if (_isPendingApproval(holiday)) return;
    _showSheet(
      (sheetContext) => EditHolidayList(
        holidayId: holiday.id,
        holidayDate: holiday.date,
        holidayDetails: holiday.name,
        financialYear: _selectedFy,
        onUpdated: () => Navigator.pop(sheetContext),
      ),
    );
  }

  Future<void> _handleDelete(HolidayEntry holiday) async {
    if (!Globals.checkInternetWithToast()) return;
    if (_isPendingApproval(holiday)) return;

    final label = '${holiday.name} (${_dateFormat.format(holiday.date)})';

    final confirm = await ConfirmationDialog.show(
      context: context,
      title: 'Delete Holiday',
      message: 'Are you sure you want to delete "$label"?',
      confirmText: 'Delete',
      isDestructive: true,
      icon: Icons.delete_outline_rounded,
      onConfirm: () {},
    );

    if (confirm != true || !mounted) return;

    final permission = await userPermission(_tabId);
    final user = Globals.userDetails;
    final isAdmin =
        user?.admin == true ||
        user?.adminAdvocate == true ||
        user?.designationId == null;

    if (!mounted) return;

    final canDelete = permission.hasCanDelete;
    final deleteNeedsApproval = permission.hasDeleteNeedsApproval;

    if (isAdmin || (canDelete && !deleteNeedsApproval)) {
      await LocalToCloud.syncData(
        context: context,
        ops: [
          SyncOp(
            tableName: 'holiday_list',
            type: SyncType.delete,
            description: 'Deleted holiday: $label',
            data: {'id': holiday.id},
          ),
        ],
        popOnSuccess: false,
      );
      if (mounted) {
        ToastService.show('Holiday deleted successfully');
      }
      return;
    }

    if (!canDelete) {
      ToastService.show(
        'You do not have permission to delete holidays',
        type: ToastType.error,
      );
      return;
    }

    // Needs approval before the row can go.
    final firmId = Globals.firmDetails?.id ?? '';
    final ops = <SyncOp>[
      SyncOp(
        tableName: 'global_approval',
        type: SyncType.insert,
        description: 'Sent holiday delete request for approval: $label',
        data: {
          'id': const Uuid().v4(),
          'description': 'Holiday Delete Request: $label',
          'approval_type': 'Delete',
          'status': 'Pending',
          'action_by': user!.id,
          'firm_id': firmId,
          'table_name': 'holiday_list',
          'update_or_delete_row_id': holiday.id,
          'old_data': jsonEncode({
            'id': holiday.id,
            'firm_id': firmId,
            'holiday_date': _isoDateFormat.format(holiday.date),
            'holiday_details': holiday.name,
          }),
        },
      ),
    ];

    final recipientIds = await getApprovalRecipients(_tabId);
    if (!mounted) return;

    if (recipientIds.isNotEmpty) {
      ops.add(
        SyncOp(
          tableName: 'notifications',
          type: SyncType.insert,
          description: 'Created approval notification for holiday delete',
          data: {
            'id': const Uuid().v4(),
            'title': 'Holiday Delete Request',
            'text':
                'A request to delete "${holiday.name}" has been submitted by ${user.name ?? 'Employee'}.',
            'route_page': 'global_approval_phone',
            'send_to': jsonEncode(recipientIds),
          },
        ),
      );
    }

    await LocalToCloud.syncData(
      context: context,
      ops: ops,
      popOnSuccess: false,
    );
    if (mounted) {
      ToastService.show('Delete request sent for approval');
    }
  }

  /// True while [holiday] has an approval request awaiting a decision.
  bool _isPendingApproval(HolidayEntry holiday) {
    if (!_pendingApprovalIds.contains(holiday.id)) return false;
    ToastService.show(
      'This holiday has a pending approval request',
      type: ToastType.error,
    );
    return true;
  }

  // ── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final textTheme = theme.textTheme;

    final today = _today;
    final total = _holidays.length;
    final upcoming = _holidays.where(_isUpcoming).length;
    final completed = total - upcoming;

    return PhoneScaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        backgroundColor: cs.surface,
        elevation: 0,
        leading: const AppBackButton(iconSize: 20),
        // Same header treatment as the Designations page.
        title: Align(
          alignment: Alignment.centerRight,
          child: Text(
            'Holiday List',
            style: textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: cs.onSurface,
            ),
          ),
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: EdgeInsets.fromLTRB(20, 4, 20, _canCreate ? 100 : 24),
              children: [
                // Three standalone stat cards. No `stretch` here: inside a
                // ListView the incoming height is unbounded, and stretching
                // would force an infinite-height constraint on the cards.
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: HolidayStatCard(
                        icon: Icons.event_available_rounded,
                        label: 'Total',
                        value: '$total',
                        color: cs.primary,
                        compact: true,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: HolidayStatCard(
                        icon: Icons.upcoming_rounded,
                        label: 'Upcoming',
                        value: '$upcoming',
                        color: cs.tertiary,
                        compact: true,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: HolidayStatCard(
                        icon: Icons.history_rounded,
                        label: 'Completed',
                        value: '$completed',
                        color: cs.onSurfaceVariant,
                        compact: true,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Financial year selector: fixed width, pinned to the right.
                Align(
                  alignment: Alignment.centerRight,
                  child: SizedBox(
                    width: 170,
                    child: CustomDropdown<String>(
                      value: _selectedFy,
                      hintText: 'Financial Year',
                      validate: false,
                      isRequired: false,
                      items: _financialYears
                          .map(
                            (fy) => DropdownMenuItem<String>(
                              value: fy,
                              child: Text('FY $fy'),
                            ),
                          )
                          .toList(),
                      onChanged: (v) {
                        if (v != null) _onFyChanged(v);
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 16),

                if (total == 0) ...[
                  HolidayEmptyNotice(
                    canCreate: _canCreate,
                    financialYear: _selectedFy,
                    actionVerb: 'Tap',
                  ),
                  const SizedBox(height: 16),
                ],

                // Every month of the financial year, in FY order, as one list.
                for (final month in _fyMonths)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: HolidayMonthCard(
                      month: month,
                      holidays: _holidaysIn(month),
                      today: today,
                      showEdit: _canUpdate,
                      showDelete: _canDelete,
                      pendingApprovalIds: _pendingApprovalIds,
                      onEdit: _handleEdit,
                      onDelete: _handleDelete,
                    ),
                  ),
              ],
            ),
      floatingActionButton: _canCreate
          ? FloatingActionButton.extended(
              onPressed: _showAddSheet,
              backgroundColor: cs.primary,
              foregroundColor: cs.onPrimary,
              icon: const Icon(Icons.add),
              label: const Text('New Holiday'),
            )
          : null,
    );
  }
}
