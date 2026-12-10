import 'package:avdok/Global/functions/financial_year.dart';
import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' hide Column;
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/functions/notification_recipients.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../services/approval_service.dart';
import '../../../../services/globals.dart';
import '../Common/add_holiday_list.dart';
import '../Common/edit_holiday_list.dart';
import '../Common/holiday_list_shared.dart';

class HolidayListWeb extends StatefulWidget {
  const HolidayListWeb({super.key});

  @override
  State<HolidayListWeb> createState() => _HolidayListWebState();
}

class _HolidayListWebState extends State<HolidayListWeb> {
  static const String _tabId = 'holiday_list';

  static final DateFormat _dateFormat = DateFormat('dd MMM yyyy');
  static final DateFormat _isoDateFormat = DateFormat('yyyy-MM-dd');

  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  bool _isAdmin = false;
  Permission? _holidayPermission;
  StreamSubscription<Permission>? _permissionSub;

  late List<String> _financialYears;
  late String _selectedFy;

  /// Holidays for [_selectedFy], kept live by [_setupHolidayStream].
  List<HolidayEntry> _holidays = <HolidayEntry>[];
  StreamSubscription<List<HolidayList>>? _holidaySub;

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
    selectedTabId.addListener(_handleTabChange);
    if (selectedTabId.value == _tabId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocusNode.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _permissionSub?.cancel();
    _holidaySub?.cancel();
    _pendingSub?.cancel();
    selectedTabId.removeListener(_handleTabChange);
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  /// Mirrors the Designation page: when the user navigates to this tab via the
  /// sidebar, the search field grabs focus so they can start typing right away.
  void _handleTabChange() {
    if (selectedTabId.value == _tabId && mounted) {
      Future.delayed(const Duration(milliseconds: 100), () {
        if (mounted && selectedTabId.value == _tabId) {
          _searchFocusNode.requestFocus();
        }
      });
    }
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
      setState(() => _holidays = <HolidayEntry>[]);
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

  void _setupPermissionStream() {
    _permissionSub?.cancel();
    _permissionSub = watchUserPermission(_tabId).listen((perm) {
      if (!mounted) return;
      setState(() => _holidayPermission = perm);
    });
  }

  int get _fyStartYear => financialYearStart(_selectedFy);

  List<DateTime> get _fyMonths => financialYearMonths(_fyStartYear);

  void _onFyChanged(String fy) {
    if (fy == _selectedFy) return;
    setState(() => _selectedFy = fy);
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

  void _showAddHolidayDrawer(BuildContext context) {
    _showRightDrawer(
      context,
      (drawerContext) => AddHolidayList(
        financialYear: _selectedFy,
        onCreated: () => Navigator.pop(drawerContext),
      ),
    );
  }

  void _showEditHolidayDrawer(BuildContext context, HolidayEntry holiday) {
    _showRightDrawer(
      context,
      (drawerContext) => EditHolidayList(
        holidayId: holiday.id,
        holidayDate: holiday.date,
        holidayDetails: holiday.name,
        financialYear: _selectedFy,
        onUpdated: () => Navigator.pop(drawerContext),
      ),
    );
  }

  /// Slides [builder]'s panel in from the right, matching the district pages.
  void _showRightDrawer(BuildContext context, WidgetBuilder builder) {
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: 0.5),
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (context, animation, secondaryAnimation) {
        return Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: Colors.transparent,
            child: SizedBox(
              width: 500,
              height: double.infinity,
              child: builder(context),
            ),
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        return SlideTransition(
          position: Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero)
              .animate(
                CurvedAnimation(
                  parent: animation,
                  curve: Curves.easeInOutCubic,
                ),
              ),
          child: child,
        );
      },
    );
  }

  // ── Row actions ──────────────────────────────────────────────────────────

  void _handleEditHoliday(HolidayEntry holiday) {
    if (!Globals.checkInternetWithToast()) return;
    if (_isPendingApproval(holiday)) return;
    _showEditHolidayDrawer(context, holiday);
  }

  Future<void> _handleDeleteHoliday(HolidayEntry holiday) async {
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

  List<HolidayEntry> _holidaysIn(DateTime month) {
    final list = _holidays
        .where((h) => h.date.year == month.year && h.date.month == month.month)
        .where((h) {
          if (_searchQuery.trim().isEmpty) return true;
          final q = _searchQuery.trim().toLowerCase();
          final nameMatches = h.name.toLowerCase().contains(q);
          final typeMatches = (h.type ?? '').toLowerCase().contains(q);
          final dateMatches =
              _dateFormat.format(h.date).toLowerCase().contains(q);
          return nameMatches || typeMatches || dateMatches;
        })
        .toList();
    list.sort((a, b) => a.date.compareTo(b.date));
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final textTheme = theme.textTheme;

    final today = _today;
    final total = _holidays.length;
    final upcoming = _holidays.where(_isUpcoming).length;
    final completed = total - upcoming;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildHeader(cs, textTheme),
          const SizedBox(height: 20),

          // Three standalone stat cards.
          Row(
            children: [
              Expanded(
                child: HolidayStatCard(
                  icon: Icons.event_available_rounded,
                  label: 'Total Holidays',
                  value: '$total',
                  color: cs.primary,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: HolidayStatCard(
                  icon: Icons.upcoming_rounded,
                  label: 'Upcoming',
                  value: '$upcoming',
                  color: cs.tertiary,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: HolidayStatCard(
                  icon: Icons.history_rounded,
                  label: 'Completed',
                  value: '$completed',
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),

          // Search and Filters Container
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: cs.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: cs.outline.withValues(alpha: 0.5),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: SizedBox(
                    child: CustomTextField(
                      controller: _searchController,
                      focusNode: _searchFocusNode,
                      hintText: 'Search holidays...',
                      showLeadingIcon: true,
                      leadingIcon: CupertinoIcons.search,
                      fillColor: cs.primary.withValues(alpha: 0.05),
                      onChanged: (value) {
                        setState(() {
                          _searchQuery = value;
                        });
                      },
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                SizedBox(
                  width: 250,
                  child: CustomDropdown<String>(
                    value: _selectedFy,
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
                    hintText: 'Financial Year',
                    fillColor: cs.primary.withValues(alpha: 0.05),
                    menuWidth: 250,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 32),

          if (total == 0) ...[
            HolidayEmptyNotice(
              canCreate: _canCreate,
              financialYear: _selectedFy,
            ),
            const SizedBox(height: 20),
          ],

          // Only the grid view list is scrollable vertically
          Expanded(
            child: SingleChildScrollView(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  int crossAxisCount = (constraints.maxWidth / 380).floor();
                  if (crossAxisCount < 1) crossAxisCount = 1;

                  final displayMonths = _searchQuery.isEmpty
                      ? _fyMonths
                      : _fyMonths
                          .where((m) => _holidaysIn(m).isNotEmpty)
                          .toList();

                  if (displayMonths.isEmpty && _searchQuery.isNotEmpty) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 64),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.search_off_rounded,
                              size: 48,
                              color: cs.onSurfaceVariant.withValues(
                                alpha: 0.5,
                              ),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              'No holidays match your search',
                              style: textTheme.titleMedium?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }

                  final List<Widget> rows = [];
                  for (
                    int i = 0;
                    i < displayMonths.length;
                    i += crossAxisCount
                  ) {
                    final int end = (i + crossAxisCount < displayMonths.length)
                        ? i + crossAxisCount
                        : displayMonths.length;
                    final List<DateTime> rowMonths = displayMonths.sublist(
                      i,
                      end,
                    );

                    rows.add(
                      Padding(
                        padding: const EdgeInsets.only(bottom: 24),
                        child: IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (int j = 0; j < rowMonths.length; j++) ...[
                                Expanded(
                                  child: HolidayMonthCard(
                                    month: rowMonths[j],
                                    holidays: _holidaysIn(rowMonths[j]),
                                    today: today,
                                    showEdit: _canUpdate,
                                    showDelete: _canDelete,
                                    pendingApprovalIds: _pendingApprovalIds,
                                    onEdit: _handleEditHoliday,
                                    onDelete: _handleDeleteHoliday,
                                  ),
                                ),
                                if (j < rowMonths.length - 1)
                                  const SizedBox(width: 24),
                              ],
                              for (
                                int k = 0;
                                k < crossAxisCount - rowMonths.length;
                                k++
                              ) ...[
                                const SizedBox(width: 24),
                                const Expanded(child: SizedBox()),
                              ],
                            ],
                          ),
                        ),
                      ),
                    );
                  }

                  return Column(children: rows);
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(ColorScheme cs, TextTheme textTheme) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Row(
          children: [
            Icon(
              Icons.celebration_rounded,
              size: 28,
              color: cs.primary,
            ),
            const SizedBox(width: 12),
            Text(
              'Holiday List',
              style: textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.bold,
                color: cs.onSurface,
                letterSpacing: -0.5,
              ),
            ),
          ],
        ),
        if (_canCreate)
          ElevatedButton.icon(
            onPressed: () {
              if (!Globals.checkInternetWithToast()) return;
              _showAddHolidayDrawer(context);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: cs.primary,
              foregroundColor: cs.onPrimary,
              padding: const EdgeInsets.symmetric(
                horizontal: 24,
                vertical: 16,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            icon: const Icon(Icons.add_rounded, size: 20),
            label: const Text(
              'New Holiday',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
      ],
    );
  }
}
