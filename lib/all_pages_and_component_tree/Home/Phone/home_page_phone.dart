import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:rxdart/rxdart.dart';
import 'dart:async';
import 'dart:math' as math;

import '../../../Global/Components/navbar/bottom_nav_bar.dart';
import '../../../Global/Components/permission_revoked_dialog.dart';
import '../../../Global/functions/home_tab_request.dart';
import '../../Calendar/Phone/calendar_page.dart';
import '../../Cases/Phone/cases_page.dart';
import '../../Settings/Phone/more_page.dart';
import '../../Tasks/Phone/tasks_page.dart';
import '../../Dashboard/Phone/dashboard_page.dart';
import '../../../database/sync_to_drift_and_subscribe.dart';
import '../../../services/globals.dart';
import '../../../services/notification_service.dart';
import '../../../Global/functions/user_permission.dart';
import '../../../database/database.dart';
import '../../../database/local_to_cloud.dart';
import '../../../Global/Components/confirmation_dialog.dart';
import '../../../Global/toast/toast_service.dart';
import '../../People/Attendance/Common/employee_attendance_mark.dart';
import '../../People/Attendance/Phone/attendance_qr_scanner_screen.dart';
import '../../../services/attendance_service.dart';
import 'package:uuid/uuid.dart';
import '../../../Global/functions/ist_time.dart';

class HomePagePhone extends StatefulWidget {
  const HomePagePhone({super.key});

  @override
  State<HomePagePhone> createState() => _HomePagePhoneState();
}

class _HomePagePhoneState extends State<HomePagePhone> {
  int _currentIndex = 0;
  Set<String>? _previousVisibleIds;
  Set<String>? _previousManagedIds;
  ({Set<String> create, Set<String> update, Set<String> delete})?
  _previousActionPerms;
  String? _previousEffectivePermHash;
  String? _previousCanViewAllHash;
  StreamSubscription? _permissionSub;
  bool _isRevocationDialogOpen = false;
  bool _attendanceFabLoading = false;

  /// Latest notification-driven request for the calendar tab. Its id keys the
  /// CalendarPage so it rebuilds and re-reads the sub-tab / date it was opened
  /// with (it only reads them once, in initState).
  HomeTabRequest? _calendarRequest;

  /// Maps bottom nav index to tab ID
  static const _tabIds = [
    'dashboard',
    'cases',
    'calendar',
    'tasks',
    'settings',
  ];

  @override
  void initState() {
    super.initState();
    _initPermissionSubscription();
    // A notification may have been tapped before this screen existed (cold
    // start), so apply any pending request now and then keep listening.
    _takePendingTabRequest();
    HomeTabRequest.pending.addListener(_onTabRequest);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      SyncToDriftAndSubscribe.syncAll(
        context: context,
        initialSync: Globals.afterlogin.value,
      );
      // Initialize notifications AFTER the UI is shown so the permission
      // dialog can appear safely (Activity must be fully mounted).
      if (!kIsWeb) {
        NotificationService.initialize();
      }
    });
  }

  void _initPermissionSubscription() {
    _permissionSub =
        Rx.combineLatest4(
          watchVisibleTabIds(),
          watchManagesApprovalIds(),
          watchActionPermissions(),
          watchCurrentUserEffectivePermission(),
          (visible, managed, action, effectivePerm) =>
              (visible, managed, action, effectivePerm),
        ).listen((data) {
          if (mounted) {
            final ids = data.$1;
            final managed = data.$2;
            final action = data.$3;
            final effectivePerm = data.$4;

            // Baseline comparison for visibility, management, and action sets
            final prevVis = _previousVisibleIds;
            final prevMan = _previousManagedIds;
            final prevAction = _previousActionPerms;

            // Update the baseline AFTER the comparison
            _previousVisibleIds = ids;
            _previousManagedIds = managed;
            _previousActionPerms = action;

            // While a sync is running, ignore permission fluctuations.
            if (SyncToDriftAndSubscribe.isSyncing) return;
            if (Globals.userDetails == null) return;

            // Check if THIS USER's effective permission row actually changed
            // by comparing the permission data hash
            final currentHash = effectivePerm != null
                ? '${effectivePerm.canView}|${effectivePerm.canViewAll}|${effectivePerm.canCreate}|${effectivePerm.canUpdate}|${effectivePerm.canDelete}|${effectivePerm.managesApproval}'
                : null;
            final prevHash = _previousEffectivePermHash;

            // Track canViewAll separately for revocation detection
            final currentCanViewAllHash = effectivePerm?.canViewAll;
            final prevCanViewAllHash = _previousCanViewAllHash;
            _previousCanViewAllHash = currentCanViewAllHash;

            // Update the previous hash
            _previousEffectivePermHash = currentHash;

            // Check for action permission revocation (can_create, can_update, can_delete)
            // These are per-tab, so the effective row hash may not change.
            bool actionRevoked = false;
            if (prevAction != null) {
              if (!prevAction.create.every(
                    (id) => action.create.contains(id),
                  ) ||
                  !prevAction.update.every(
                    (id) => action.update.contains(id),
                  ) ||
                  !prevAction.delete.every(
                    (id) => action.delete.contains(id),
                  )) {
                actionRevoked = true;
              }
            }

            // Check for canViewAll permission revocation
            bool viewAllRevoked = false;
            if (prevCanViewAllHash != null &&
                currentCanViewAllHash != null &&
                prevCanViewAllHash != currentCanViewAllHash) {
              viewAllRevoked = true;
            }

            // Check for visibility/management revocation (requires hash change)
            bool visibilityRevoked = false;
            if (prevHash != null &&
                currentHash != null &&
                prevHash != currentHash) {
              // Check for visibility revocation
              if (prevVis != null && !prevVis.every((id) => ids.contains(id))) {
                visibilityRevoked = true;
              }

              // Check for management revocation
              if (!visibilityRevoked &&
                  prevMan != null &&
                  !prevMan.every((id) => managed.contains(id))) {
                visibilityRevoked = true;
              }
            }

            final revoked =
                actionRevoked || viewAllRevoked || visibilityRevoked;

            if (revoked) {
              _showRevocationDialog();
            } else if (currentHash != null) {
              _checkCurrentTabPermission(ids);
            }
          }
        });
  }

  void _checkCurrentTabPermission(Set<String> visibleIds) {
    if (visibleIds.isEmpty) return;

    // Get current tab ID based on currentIndex
    if (_currentIndex < _tabIds.length) {
      final currentTabId = _tabIds[_currentIndex];
      // We don't restrict dashboard.
      if (currentTabId == 'dashboard') return;

      if (!visibleIds.contains(currentTabId)) {
        _showRevocationDialog();
      }
    }
  }

  void _showRevocationDialog() {
    if (_isRevocationDialogOpen) return;
    _isRevocationDialogOpen = true;

    PermissionRevokedDialog.show(
      context,
      onReload: () {
        setState(() {
          _isRevocationDialogOpen = false;
          _currentIndex = 0; // Navigate to DashboardPage
        });
      },
    );
  }

  @override
  void dispose() {
    HomeTabRequest.pending.removeListener(_onTabRequest);
    _permissionSub?.cancel();
    super.dispose();
  }

  /// Consumes the pending request (if any) and returns it after applying it
  /// to the fields. The caller decides whether a setState is needed.
  bool _takePendingTabRequest() {
    final request = HomeTabRequest.pending.value;
    if (request == null) return false;
    HomeTabRequest.consume(request);
    if (request.tabIndex < 0 || request.tabIndex >= _tabIds.length) {
      return false;
    }
    _currentIndex = request.tabIndex;
    if (request.tabIndex == HomeTabRequest.calendarTab) {
      _calendarRequest = request;
    }
    return true;
  }

  /// A notification tap asked for a tab while the home screen is showing.
  void _onTabRequest() {
    if (!mounted) return;
    setState(_takePendingTabRequest);
  }

  late final Widget _dashboardPage = DashboardPage(
    onNavigateToCalendar: () => _navigateToIndex(2),
    onNavigateToTasks: () => _navigateToIndex(3),
    onNavigateToCases: () => _navigateToIndex(HomeTabRequest.casesTab),
  );

  List<Widget> get _pages {
    final calendar = _calendarRequest;
    return [
      _dashboardPage,
      const CasesPage(),
      calendar == null
          ? const CalendarPage()
          : CalendarPage(
              key: ValueKey('calendar-${calendar.id}'),
              openHearingsTab: calendar.openHearingsTab,
              openAppointmentsTab: calendar.openAppointmentsTab,
              preselectedDate: calendar.calendarDate,
            ),
      const TasksPage(),
      const MorePage(),
    ];
  }

  void _navigateToIndex(int index) {
    setState(() {
      _currentIndex = index;
    });
  }

  bool _isSelfServiceOnly(AttendanceConfiguration cfg) =>
      cfg.selfServiceAttendance == true &&
      cfg.useQr == false &&
      cfg.otpAttendance == false &&
      cfg.needLocation == false &&
      cfg.fieldAttendance == false &&
      cfg.setCheckinTimeGlobal == false &&
      cfg.setCheckoutTimeGlobal == false;

  bool _isQrSelfServiceOnly(AttendanceConfiguration cfg) =>
      cfg.selfServiceAttendance == true &&
      cfg.useQr == true &&
      cfg.otpAttendance == false &&
      cfg.needLocation == false &&
      cfg.fieldAttendance == false &&
      cfg.setCheckinTimeGlobal == false &&
      cfg.setCheckoutTimeGlobal == false;

  Future<void> _onAttendanceFabTap() async {
    if (!Globals.checkInternetWithToast()) return;
    final cfg = DashboardCache.attendanceConfig;
    if (cfg == null) return;

    // If already fully marked today — open view-only sheet directly
    final userId = Globals.userDetails?.id;
    if (userId != null) {
      final records = await AttendanceService.streamAttendance(
        date: DateTime.now(),
      ).first;
      final sorted = records.where((r) => r.employeeId == userId).toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      final record = sorted.isNotEmpty ? sorted.first : null;
      final checkedIn = record?.startsAt != null;
      final checkedOut = record?.endsAt != null;
      final needsCheckout = cfg.setCheckoutTimeGlobal;
      final isMarkedByAdmin =
          record?.markedById != null && record?.markedById != userId;
      final isFullyMarked =
          isMarkedByAdmin || (checkedIn && (!needsCheckout || checkedOut));
      if (isFullyMarked) {
        if (!mounted) return;
        showEmployeeAttendanceMark(context);
        return;
      }
    }

    if (!mounted) return;

    // QR mode — open scanner
    if (cfg.useQr == true) {
      final result = await Navigator.push<String>(
        context,
        MaterialPageRoute(builder: (_) => const AttendanceQrScannerScreen()),
      );
      if (result == 'scanned') {
        if (_isQrSelfServiceOnly(cfg)) {
          if (!mounted) return;
          // QR + self-service only — direct check-in with confirmation
          await ConfirmationDialog.show(
            context: context,
            title: 'Mark Attendance',
            message: 'Mark your attendance for today?',
            confirmText: 'Check In',
            icon: Icons.fingerprint_rounded,
            onConfirm: () async {
              if (!Globals.checkInternetWithToast()) return;
              if (mounted) setState(() => _attendanceFabLoading = true);
              try {
                await IstTime.sync();
                if (!mounted) return;
                final nowUtc = IstTime.utcNow;
                final today = IstTime.today;
                final user = Globals.userDetails;
                final firmId = Globals.firmDetails?.id;
                await LocalToCloud.syncData(
                  context: context,
                  ops: [
                    SyncOp(
                      tableName: 'attendance',
                      type: SyncType.insert,
                      description: 'Check-in',
                      data: {
                        'id': const Uuid().v4(),
                        'created_at': nowUtc.toIso8601String(),
                        'employee_id': user?.id,
                        'firm_id': firmId,
                        'date': today.toIso8601String(),
                        'starts_at': nowUtc.toIso8601String(),
                        'check_in_qr_or_code_or_none': 'qr',
                        'row_deleted': false,
                      },
                    ),
                  ],
                  popOnSuccess: false,
                  onPop: () => ToastService.show(
                    'Attendance marked successfully',
                    type: ToastType.success,
                  ),
                );
              } finally {
                if (mounted) setState(() => _attendanceFabLoading = false);
              }
            },
          );
        } else {
          if (!mounted) return;
          showEmployeeAttendanceMark(context, fromQr: true);
        }
      } else if (result == 'manual') {
        if (!mounted) return;
        showEmployeeAttendanceMark(context, fromQr: false);
      }
      return;
    }

    // Self-service-only: direct insert with confirmation
    if (_isSelfServiceOnly(cfg)) {
      await ConfirmationDialog.show(
        context: context,
        title: 'Mark Attendance',
        message: 'Mark your attendance for today?',
        confirmText: 'Check In',
        icon: Icons.fingerprint_rounded,
        onConfirm: () async {
          if (!Globals.checkInternetWithToast()) return;
          if (mounted) setState(() => _attendanceFabLoading = true);
          try {
            await IstTime.sync();
            if (!mounted) return;
            final nowUtc = IstTime.utcNow;
            final today = IstTime.today;
            final user = Globals.userDetails;
            final firmId = Globals.firmDetails?.id;
            await LocalToCloud.syncData(
              context: context,
              ops: [
                SyncOp(
                  tableName: 'attendance',
                  type: SyncType.insert,
                  description: 'Check-in',
                  data: {
                    'id': const Uuid().v4(),
                    'created_at': nowUtc.toIso8601String(),
                    'employee_id': user?.id,
                    'firm_id': firmId,
                    'date': today.toIso8601String(),
                    'starts_at': nowUtc.toIso8601String(),
                    'check_in_qr_or_code_or_none': 'none',
                    'row_deleted': false,
                  },
                ),
              ],
              popOnSuccess: false,
              onPop: () => ToastService.show(
                'Attendance marked successfully',
                type: ToastType.success,
              ),
            );
          } finally {
            if (mounted) setState(() => _attendanceFabLoading = false);
          }
        },
      );
      return;
    }

    // All other configs — open full attendance sheet
    if (!mounted) return;
    showEmployeeAttendanceMark(context);
  }

  @override
  Widget build(BuildContext context) {
    final useSidePill = BottomNavBar.usesSidePill(context);
    final keyboardOpen = MediaQuery.of(context).viewInsets.bottom > 100;
    // The device's status column (time, network) occupies the right inset in
    // landscape. Match its width so the pill is centred under those icons.
    final pillSlot = math.max(
      MediaQuery.paddingOf(context).right,
      BottomNavBar.verticalExtent,
    );

    final pages = IndexedStack(index: _currentIndex, children: _pages);

    return PopScope(
      canPop: false,
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        // In landscape, and on a folded foldable in portrait, the nav moves to
        // a floating pill on the right. Otherwise it is the bottom bar.
        body: useSidePill
            ? Stack(
                children: [
                  // Pages take the full width; the pill floats over them.
                  // Their SafeAreas (and Scaffold FABs) then keep clear of it.
                  Positioned.fill(
                    child: MediaQuery(
                      data: MediaQuery.of(context).copyWith(
                        padding: MediaQuery.paddingOf(
                          context,
                        ).copyWith(right: keyboardOpen ? null : pillSlot),
                        viewPadding: MediaQuery.viewPaddingOf(
                          context,
                        ).copyWith(right: keyboardOpen ? null : pillSlot),
                      ),
                      child: pages,
                    ),
                  ),
                  if (!keyboardOpen)
                    Positioned(
                      right: 0,
                      top: 0,
                      bottom: 0,
                      width: pillSlot,
                      child: BottomNavBar(
                        axis: Axis.vertical,
                        currentIndex: _currentIndex,
                        onTap: (index) => setState(() => _currentIndex = index),
                      ),
                    ),
                ],
              )
            : pages,
        floatingActionButton: Padding(
          padding: EdgeInsets.only(
            right: useSidePill && !keyboardOpen ? pillSlot : 0,
          ),
          child: _buildAttendanceFab(),
        ),
        bottomNavigationBar: useSidePill
            ? null
            : AnimatedSize(
                duration: const Duration(milliseconds: 250),
                curve: Curves.fastOutSlowIn,
                child: keyboardOpen
                    ? const SizedBox(width: double.infinity, height: 0)
                    : BottomNavBar(
                        currentIndex: _currentIndex,
                        onTap: (index) {
                          setState(() {
                            _currentIndex = index;
                          });
                        },
                      ),
              ),
      ),
    );
  }

  Widget _buildAttendanceFab() {
    return ValueListenableBuilder<AttendanceConfiguration?>(
      valueListenable: DashboardCache.attendanceConfigNotifier,
      builder: (context, cfg, _) {
        final user = Globals.userDetails;
        final isNonAdmin =
            user != null && user.admin != true && user.adminAdvocate != true;
        if (_currentIndex != 0 ||
            !isNonAdmin ||
            cfg == null ||
            cfg.selfServiceAttendance != true) {
          return const SizedBox.shrink();
        }
        final useQr = cfg.useQr == true;
        return StreamBuilder<List<AttendanceData>>(
          stream: AttendanceService.streamAttendance(date: DateTime.now()),
          builder: (context, snapshot) {
            final records =
                (snapshot.data ?? [])
                    .where((r) => r.employeeId == user.id)
                    .toList()
                  ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
            final record = records.isNotEmpty ? records.first : null;

            final bool checkedIn = record?.startsAt != null;
            final bool checkedOut = record?.endsAt != null;
            final needsCheckout = cfg.setCheckoutTimeGlobal;
            final bool isMarkedByAdmin =
                record?.markedById != null && record?.markedById != user.id;

            final bool isFullyMarked =
                isMarkedByAdmin ||
                (checkedIn && (!needsCheckout || checkedOut));

            return Stack(
              clipBehavior: Clip.none,
              children: [
                FloatingActionButton(
                  onPressed: _attendanceFabLoading ? null : _onAttendanceFabTap,
                  tooltip: useQr ? 'Scan QR' : 'Mark Attendance',
                  child: _attendanceFabLoading
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.5,
                            color: Colors.white,
                          ),
                        )
                      : Icon(
                          useQr
                              ? Icons.qr_code_scanner_rounded
                              : Icons.fingerprint_rounded,
                        ),
                ),
                if (isFullyMarked)
                  Positioned(
                    right: 4,
                    bottom: 4,
                    child: Container(
                      width: 18,
                      height: 18,
                      decoration: const BoxDecoration(
                        color: Colors.green,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.check_rounded,
                        size: 12,
                        color: Colors.white,
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}
