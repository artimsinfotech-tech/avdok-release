import 'dart:async';
import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:avdok/models/firm_model.dart';

import '../../Constants/tab_bar_values.dart';
import '../../theme/app_colors.dart';
import '../../widgets/file_viewer.dart';
import '../../../database/database.dart';
import '../../../services/globals.dart';
import '../../../services/google_drive_service.dart';
import 'single_tabbar.dart';

import '../../functions/user_permission.dart';
import '../permission_revoked_dialog.dart';
import '../../../database/sync_to_drift_and_subscribe.dart';
import '../../../all_pages_and_component_tree/File_Manager/Web/file_manager_web.dart';
import 'package:rxdart/rxdart.dart';

class AppSidebar extends StatefulWidget {
  final bool showLogo;
  const AppSidebar({super.key, this.showLogo = false});

  @override
  State<AppSidebar> createState() => _AppSidebarState();
}

class _AppSidebarState extends State<AppSidebar> {
  late Set<String> _visibleIds;
  Set<String>? _previousVisibleIds;
  Set<String>? _previousManagedIds;
  Set<String> _managedApprovalIds = {};
  final Set<String> _expandedIds = {};
  ({Set<String> create, Set<String> update, Set<String> delete})?
  _previousActionPerms;
  ({Set<String> create, Set<String> update, Set<String> delete})?
  _currentActionPerms;
  String? _previousEffectivePermHash;
  String? _previousCanViewAllHash;
  StreamSubscription? _permissionSub;
  StreamSubscription? _pendingLoansSub;
  StreamSubscription? _pendingLeavesSub;
  StreamSubscription? _pendingReceivedTasksSub;
  StreamSubscription? _pendingCreatedTasksSub;
  int _pendingLoanCount = 0;
  int _pendingLeaveCount = 0;
  int _pendingReceivedTasksCount = 0;
  int _pendingCreatedTasksCount = 0;
  bool _isRevocationDialogOpen = false;

  /// Computes the initial visible-tab set synchronously so the sidebar
  /// renders without a loader on the very first frame.
  Set<String> _computeInitialVisibleIds() {
    final user = Globals.userDetails;
    if (user == null) return {};

    final dsgId = user.designationId;
    if (dsgId == null) {
      if (user.admin == true || user.adminAdvocate == true) {
        return tabBarValues.map((t) => t.id).toSet();
      }
      return tabBarValues
          .where((t) => !t.showInPermission)
          .map((t) => t.id)
          .toSet();
    }

    // Designation-based users: start with non-permissioned tabs visible,
    // the stream will immediately refine this with actual DB permissions.
    return tabBarValues
        .where((t) => !t.showInPermission)
        .map((t) => t.id)
        .toSet();
  }

  @override
  void initState() {
    super.initState();
    _visibleIds = _computeInitialVisibleIds();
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

            setState(() {
              _visibleIds = ids;
              _managedApprovalIds = managed;
              _currentActionPerms = action;
            });

            // Update the baseline AFTER the comparison so we compare emission-to-emission.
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
              _checkCurrentTabPermission();
            }
          }
        });

    selectedTabId.addListener(_checkCurrentTabPermission);

    _initLoanStream();
    _initLeaveStream();
    _initTaskStream();
    Globals.firmDetailsListenable.addListener(_initLoanStream);
    Globals.firmDetailsListenable.addListener(_initLeaveStream);
    Globals.firmDetailsListenable.addListener(_initTaskStream);

    // Load the firm's Drive connections once so the storage card can show
    // its "Connected" tag without opening the File Manager first. Further
    // updates arrive via [GoogleDriveService.instance.accountsRevision].
    // Skipped while the Drive feature is switched off for this release.
    if (GoogleDriveService.featureEnabled) {
      unawaited(GoogleDriveService.instance.loadSavedAccounts());
    }
  }

  @override
  void dispose() {
    _pendingLoansSub?.cancel();
    _pendingLeavesSub?.cancel();
    _pendingReceivedTasksSub?.cancel();
    _pendingCreatedTasksSub?.cancel();
    Globals.firmDetailsListenable.removeListener(_initLoanStream);
    Globals.firmDetailsListenable.removeListener(_initLeaveStream);
    Globals.firmDetailsListenable.removeListener(_initTaskStream);
    _permissionSub?.cancel();
    selectedTabId.removeListener(_checkCurrentTabPermission);
    super.dispose();
  }

  void _initLoanStream() {
    _pendingLoansSub?.cancel();
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) {
      if (mounted && _pendingLoanCount != 0) {
        setState(() => _pendingLoanCount = 0);
      }
      return;
    }

    final db = AppDatabase.instance;
    _pendingLoansSub =
        (db.select(db.loans)..where(
              (l) =>
                  l.firmId.equals(firmId) &
                  l.status.equals('Pending') &
                  l.rowDeleted.equals(false),
            ))
            .watch()
            .listen((pendingLoans) {
              if (mounted) {
                setState(() {
                  _pendingLoanCount = pendingLoans.length;
                });
              }
            });
  }

  void _initLeaveStream() {
    _pendingLeavesSub?.cancel();
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) {
      if (mounted && _pendingLeaveCount != 0) {
        setState(() => _pendingLeaveCount = 0);
      }
      return;
    }

    final db = AppDatabase.instance;
    _pendingLeavesSub =
        (db.select(db.leaves)..where(
              (l) =>
                  l.firmId.equals(firmId) &
                  (l.status.equals('Pending') | l.status.equals('Submitted')) &
                  l.rowDeleted.equals(false),
            ))
            .watch()
            .listen((pendingLeaves) {
              if (mounted) {
                setState(() {
                  _pendingLeaveCount = pendingLeaves.length;
                });
              }
            });
  }

  void _initTaskStream() {
    _pendingReceivedTasksSub?.cancel();
    _pendingCreatedTasksSub?.cancel();
    final firmId = Globals.firmDetails?.id;
    final userId = Globals.userDetails?.id;
    if (firmId == null || userId == null) {
      if (mounted &&
          (_pendingReceivedTasksCount != 0 || _pendingCreatedTasksCount != 0)) {
        setState(() {
          _pendingReceivedTasksCount = 0;
          _pendingCreatedTasksCount = 0;
        });
      }
      return;
    }

    final db = AppDatabase.instance;

    // Tasks assigned to me that are still pending (the "received" side).
    _pendingReceivedTasksSub =
        (db.select(db.assignedTasks)..where(
              (a) =>
                  a.firmId.equals(firmId) &
                  a.rowDeleted.equals(false) &
                  a.pending.equals(true) &
                  a.assignedTo.equals(userId),
            ))
            .watch()
            .listen((rows) {
              if (mounted) {
                setState(() {
                  _pendingReceivedTasksCount = rows.length;
                });
              }
            });

    // Tasks I created that are not yet completed (the "created" side).
    // Mirrors the status logic of the Tasks page: a task with no assignees
    // counts as pending, and a task is completed only when every assigned
    // row has been submitted.
    _pendingCreatedTasksSub = db
        .customSelect(
          '''
          SELECT COUNT(*) AS c FROM tasks t
          WHERE t.firm_id = ? AND t.row_deleted = 0 AND t.task_created_by = ?
            AND (
              NOT EXISTS (
                SELECT 1 FROM assigned_task a
                WHERE a.task_id = t.id AND a.row_deleted = 0
              )
              OR EXISTS (
                SELECT 1 FROM assigned_task a
                WHERE a.task_id = t.id AND a.row_deleted = 0 AND a.submitted = 0
              )
            )
          ''',
          variables: [Variable.withString(firmId), Variable.withString(userId)],
          readsFrom: {db.appTasks, db.assignedTasks},
        )
        .watch()
        .listen((rows) {
          if (mounted) {
            setState(() {
              _pendingCreatedTasksCount = rows.isEmpty
                  ? 0
                  : rows.first.read<int>('c');
            });
          }
        });
  }

  void _checkCurrentTabPermission() {
    if (_visibleIds.isEmpty) return;

    final currentId = selectedTabId.value;
    // We don't restrict dashboard.
    if (currentId == 'dashboard') return;

    if (!_visibleIds.contains(currentId)) {
      _showRevocationDialog();
    }
  }

  void _showRevocationDialog() {
    if (_isRevocationDialogOpen) return;
    _isRevocationDialogOpen = true;

    PermissionRevokedDialog.show(
      context,
      onReload: () {
        _isRevocationDialogOpen = false;
        selectedTabId.value = 'dashboard';
      },
    );
  }

  bool _hasSelectedDescendant(String itemId, String? selectedId) {
    if (selectedId == null) return false;
    return tabBarValues.any(
      (e) =>
          e.parentId == itemId &&
          (e.id == selectedId || _hasSelectedDescendant(e.id, selectedId)),
    );
  }

  String _formatBytes(double bytes) {
    if (bytes <= 0) return '0 B';
    const suffixes = ['B', 'KB', 'MB', 'GB', 'TB'];
    var i = 0;
    var doubleBytes = bytes;
    while (doubleBytes >= 1024 && i < suffixes.length - 1) {
      doubleBytes /= 1024;
      i++;
    }
    return '${doubleBytes.toStringAsFixed(doubleBytes >= 10 ? 0 : 1)} ${suffixes[i]}';
  }

  int _badgeCountForTab(String tabId, Set<String> visibleIds) {
    final showLoan =
        visibleIds.contains('loan') && _managedApprovalIds.contains('loan');
    final showLeave =
        visibleIds.contains('leave') && _managedApprovalIds.contains('leave');

    final loanCount = showLoan ? _pendingLoanCount : 0;
    final leaveCount = showLeave ? _pendingLeaveCount : 0;

    // Show approval counts only when the current user can manage that
    // feature. Administrators receive both permissions automatically.
    if (tabId == 'loan') return loanCount;
    if (tabId == 'leave') return leaveCount;
    if (tabId == 'people') return loanCount + leaveCount;
    return 0;
  }

  /// Directional pending badges for the Tasks tab: received pending shows a
  /// down-arrow, created pending shows an up-arrow. Arrows are drawn only
  /// when BOTH badges are rendered; a single badge shows just the number.
  /// Visibility mirrors the Tasks page tab bar: admins only get the
  /// "Created Tasks" tab, and the created badge requires can_create for
  /// regular users.
  List<({int count, IconData? icon})> _taskIconBadgesForTab(
    Set<String> visibleIds,
  ) {
    if (!visibleIds.contains('tasks')) return const [];

    final isAdmin =
        Globals.userDetails?.admin == true ||
        Globals.userDetails?.adminAdvocate == true;

    // Mirror the Tasks page's tab visibility:
    //  - "Recived Task" is hidden for admins.
    //  - "Created Tasks" is hidden when the user lacks can_create
    //    (admins always have it).
    final showReceived = !isAdmin;
    final showCreated =
        isAdmin || (_currentActionPerms?.create.contains('tasks') ?? false);

    final receivedVisible = showReceived && _pendingReceivedTasksCount > 0;
    final createdVisible = showCreated && _pendingCreatedTasksCount > 0;

    // Arrows are only meaningful when both badges appear side by side;
    // a lone badge renders as a plain count pill.
    final showArrows = receivedVisible && createdVisible;

    return [
      if (receivedVisible)
        (
          count: _pendingReceivedTasksCount,
          icon: showArrows ? Icons.arrow_downward_rounded : null,
        ),
      if (createdVisible)
        (
          count: _pendingCreatedTasksCount,
          icon: showArrows ? Icons.arrow_upward_rounded : null,
        ),
    ];
  }

  List<Widget> _buildSidebarItem(
    SideNavBarConstant item,
    Set<String> visibleIds,
    String selectedId,
    ColorScheme colorScheme,
  ) {
    final children = tabBarValues
        .where(
          (e) =>
              e.parentId == item.id &&
              e.showInSideBar &&
              visibleIds.contains(e.id),
        )
        .toList();
    final hasChildren = children.isNotEmpty;
    final isSelected = selectedId == item.id;
    final isParentSelected =
        isSelected || _hasSelectedDescendant(item.id, selectedId);
    final isExpanded = _expandedIds.contains(item.id);

    final widgets = <Widget>[
      SingleTabBar(
        title: item.name,
        icon: item.icon,
        isSelected: isSelected,
        isParentSelected: isParentSelected,
        isSidebarHovered: true,
        hasChildren: hasChildren,
        isExpanded: isExpanded,
        isSubTab: item.isSubTab,
        badgeCount: _badgeCountForTab(item.id, visibleIds),
        iconBadges: item.id == 'tasks'
            ? _taskIconBadgesForTab(visibleIds)
            : const [],
        onTap: hasChildren
            ? () => setState(() {
                if (_expandedIds.contains(item.id)) {
                  _expandedIds.remove(item.id);
                } else {
                  _expandedIds
                    ..clear()
                    ..add(item.id);
                }
              })
            : () {
                selectedTabId.value = item.id;
              },
      ),
    ];

    if (hasChildren) {
      final childWidgets = <Widget>[];
      for (final child in children) {
        childWidgets.addAll(
          _buildSidebarItem(child, visibleIds, selectedId, colorScheme),
        );
      }

      widgets.add(
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeInOut,
          alignment: Alignment.topCenter,
          child: isExpanded
              ? Padding(
                  padding: const EdgeInsets.only(left: 34),
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border(
                        left: BorderSide(
                          color: colorScheme.outline.withValues(alpha: 0.8),
                          width: 1,
                        ),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: childWidgets,
                    ),
                  ),
                )
              : const SizedBox(width: double.infinity, height: 0),
        ),
      );
    }

    return widgets;
  }

  String _firmAddress(FirmModel? firm) {
    if (firm == null) return '';
    final parts = [
      if (firm.landmark != null && firm.landmark!.isNotEmpty) firm.landmark,
      if (firm.city != null && firm.city!.isNotEmpty) firm.city,
      if (firm.state != null && firm.state!.isNotEmpty) firm.state,
      if (firm.pincode != null && firm.pincode!.isNotEmpty) firm.pincode,
    ];
    return parts.join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final visibleIds = _visibleIds;

    final isAdmin =
        Globals.userDetails?.admin == true ||
        Globals.userDetails?.adminAdvocate == true;

    final rootItems = tabBarValues
        .where(
          (item) =>
              !item.isSubTab &&
              item.showInSideBar &&
              visibleIds.contains(item.id) &&
              !(isAdmin && item.id == 'my_hr'),
        )
        .toList();

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardColor = (isDark ? const Color(0xFF181818) : Colors.white)
        .withValues(alpha: isDark ? 0.88 : 0.90);
    final accentColor = isDark ? AppColors.darkAccent : AppColors.lightAccent;

    return Container(
      width: 250,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: isDark
                ? Colors.black.withValues(alpha: 0.35)
                : Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
          BoxShadow(
            color: accentColor.withValues(alpha: isDark ? 0.04 : 0.03),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      // No BackdropFilter: the card is ~90% opaque, so the blur was
      // invisible but re-ran on every frame (very slow on Windows).
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Container(
          decoration: BoxDecoration(
            color: cardColor,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.10)
                  : colorScheme.outline.withValues(alpha: 0.45),
              width: 1,
            ),
          ),
          child: Material(
            color: Colors.transparent,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // App Logo and Name (optional, shown if showLogo is true)
                if (widget.showLogo) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 28, 7.5),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Image.asset(
                          Theme.of(context).brightness == Brightness.dark
                              ? 'lib/logo/Avdok_dark_mode.png'
                              : 'lib/logo/Avdok_light_mode.png',
                          height: 40,
                        ),

                        Text(
                          'AVDOK',
                          style: Theme.of(context).textTheme.titleLarge
                              ?.copyWith(
                                fontWeight: FontWeight.bold,
                                letterSpacing: 1.2,
                              ),
                        ),
                      ],
                    ),
                  ),

                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 0),
                    child: Divider(
                      color: colorScheme.outline.withValues(alpha: 0.3),
                      thickness: 1,
                    ),
                  ),
                ],

                // Navigation Items
                Expanded(
                  child: ValueListenableBuilder<String>(
                    valueListenable: selectedTabId,
                    builder: (context, selectedId, child) {
                      return ListView.builder(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        itemCount: rootItems.length,
                        itemBuilder: (context, index) {
                          final item = rootItems[index];
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: _buildSidebarItem(
                              item,
                              visibleIds,
                              selectedId,
                              colorScheme,
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),

                Divider(
                  color: colorScheme.outline.withValues(alpha: 0.3),
                  thickness: 1,
                ),

                ValueListenableBuilder<FirmModel?>(
                  valueListenable: Globals.firmDetailsListenable,
                  builder: (context, firm, child) {
                    final firmAddress = _firmAddress(firm);

                    return Column(
                      children: [
                        // Firm Detail / Dropdown (above the card)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 15,
                            vertical: 8,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 8,
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 32,
                                  height: 32,
                                  decoration: BoxDecoration(
                                    color: firm?.firmLogo != null
                                        ? colorScheme.surface
                                        : Theme.of(context).brightness ==
                                              Brightness.light
                                        ? Colors.black
                                        : Colors.white,
                                    shape: BoxShape.circle,
                                    image: firm?.firmLogo != null
                                        ? DecorationImage(
                                            image: storageImageProvider(
                                              firm!.firmLogo!,
                                            ),
                                            fit: BoxFit.cover,
                                          )
                                        : null,
                                  ),
                                  alignment: Alignment.center,
                                  child: firm?.firmLogo == null
                                      ? Icon(
                                          Icons.apartment_rounded,
                                          color:
                                              Theme.of(context).brightness ==
                                                  Brightness.light
                                              ? Colors.white
                                              : Colors.black,
                                          size: 16,
                                        )
                                      : null,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        firm?.firmName ?? 'Create a Firm',
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleSmall
                                            ?.copyWith(
                                              fontWeight: FontWeight.w600,
                                              color: colorScheme.onSurface,
                                            ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      if (firmAddress.isNotEmpty) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          firmAddress,
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall
                                              ?.copyWith(
                                                color: colorScheme.onSurface
                                                    .withValues(alpha: 0.5),
                                                fontSize: 11,
                                              ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),

                        // Storage card
                        if (firm != null)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(15, 0, 15, 20),
                            child: InkWell(
                              onTap: () => showFileManagerDialog(
                                context,
                              ), // Open file manager dialog
                              mouseCursor: SystemMouseCursors.click,
                              borderRadius: BorderRadius.circular(12),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 12,
                                ),
                                decoration: BoxDecoration(
                                  color: colorScheme.outline.withValues(
                                    alpha: 0.4,
                                  ),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Builder(
                                  builder: (context) {
                                    final double usedBytes =
                                        firm.usedStorage ?? 0.0;
                                    final double allocatedBytes =
                                        firm.allocatedStorage ?? 0.0;
                                    final double percentage = allocatedBytes > 0
                                        ? (usedBytes / allocatedBytes).clamp(
                                            0.0,
                                            1.0,
                                          )
                                        : 0.0;

                                    return Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.spaceBetween,
                                          children: [
                                            Row(
                                              children: [
                                                Icon(
                                                  Icons.cloud_outlined,
                                                  size: 13,
                                                  color: colorScheme.onSurface
                                                      .withValues(alpha: 0.6),
                                                ),
                                                const SizedBox(width: 4),
                                                Text(
                                                  'Storage',
                                                  style: Theme.of(context)
                                                      .textTheme
                                                      .bodySmall
                                                      ?.copyWith(
                                                        color: colorScheme
                                                            .onSurface
                                                            .withValues(
                                                              alpha: 0.6,
                                                            ),
                                                        fontWeight:
                                                            FontWeight.w500,
                                                        fontSize: 11,
                                                      ),
                                                ),
                                              ],
                                            ),
                                            Text(
                                              '${_formatBytes(usedBytes)} / ${_formatBytes(allocatedBytes)}',
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodySmall
                                                  ?.copyWith(
                                                    color: colorScheme.onSurface
                                                        .withValues(alpha: 0.6),
                                                    fontSize: 10,
                                                  ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 8),
                                        Container(
                                          height: 6,
                                          width: double.infinity,
                                          decoration: BoxDecoration(
                                            color: colorScheme.outline
                                                .withValues(alpha: 0.5),
                                            borderRadius: BorderRadius.circular(
                                              3,
                                            ),
                                          ),
                                          child: LayoutBuilder(
                                            builder: (context, constraints) {
                                              return Align(
                                                alignment: Alignment.centerLeft,
                                                child: Container(
                                                  width:
                                                      constraints.maxWidth *
                                                      percentage,
                                                  height: 6,
                                                  decoration: BoxDecoration(
                                                    gradient: LinearGradient(
                                                      colors: percentage > 0.9
                                                          ? [
                                                              Colors.redAccent,
                                                              Colors.red,
                                                            ]
                                                          : percentage > 0.75
                                                          ? [
                                                              Colors
                                                                  .orangeAccent,
                                                              Colors.orange,
                                                            ]
                                                          : [
                                                              colorScheme
                                                                  .primary
                                                                  .withValues(
                                                                    alpha: 0.7,
                                                                  ),
                                                              colorScheme
                                                                  .primary,
                                                            ],
                                                    ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          3,
                                                        ),
                                                    boxShadow: [
                                                      BoxShadow(
                                                        color:
                                                            (percentage > 0.9
                                                                    ? Colors.red
                                                                    : percentage >
                                                                          0.75
                                                                    ? Colors
                                                                          .orange
                                                                    : colorScheme
                                                                          .primary)
                                                                .withValues(
                                                                  alpha: 0.3,
                                                                ),
                                                        blurRadius: 4,
                                                        offset: const Offset(
                                                          0,
                                                          1,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              );
                                            },
                                          ),
                                        ),
                                        ValueListenableBuilder<int>(
                                          valueListenable: GoogleDriveService
                                              .instance
                                              .accountsRevision,
                                          builder: (context, _, _) {
                                            final driveAccounts =
                                                GoogleDriveService
                                                    .instance
                                                    .accounts;
                                            if (!GoogleDriveService
                                                    .featureEnabled ||
                                                driveAccounts.isEmpty) {
                                              return const SizedBox.shrink();
                                            }
                                            return Column(
                                              mainAxisSize: MainAxisSize.min,
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        vertical: 8,
                                                      ),
                                                  child: Divider(
                                                    height: 1,
                                                    thickness: 1,
                                                    color: colorScheme.outline
                                                        .withValues(alpha: 0.4),
                                                  ),
                                                ),
                                                Row(
                                                  children: [
                                                    Image.asset(
                                                      'assets/google_drive_logo.png',
                                                      width: 14,
                                                      height: 14,
                                                      errorBuilder: (_, _, _) =>
                                                          Icon(
                                                            Icons
                                                                .add_to_drive_rounded,
                                                            size: 14,
                                                            color: colorScheme
                                                                .onSurface
                                                                .withValues(
                                                                  alpha: 0.6,
                                                                ),
                                                          ),
                                                    ),
                                                    const SizedBox(width: 6),
                                                    Expanded(
                                                      child: Text(
                                                        'Google Drive',
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: Theme.of(context)
                                                            .textTheme
                                                            .bodySmall
                                                            ?.copyWith(
                                                              color: colorScheme
                                                                  .onSurface
                                                                  .withValues(
                                                                    alpha: 0.55,
                                                                  ),
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w500,
                                                              fontSize: 11,
                                                            ),
                                                      ),
                                                    ),
                                                    Tooltip(
                                                      message: driveAccounts
                                                          .map((a) => a.email)
                                                          .join(', '),
                                                      child: Container(
                                                        padding:
                                                            const EdgeInsets.symmetric(
                                                              horizontal: 7,
                                                              vertical: 2,
                                                            ),
                                                        decoration: BoxDecoration(
                                                          color:
                                                              const Color(
                                                                0xFF22C55E,
                                                              ).withValues(
                                                                alpha: 0.15,
                                                              ),
                                                          borderRadius:
                                                              BorderRadius.circular(
                                                                999,
                                                              ),
                                                        ),
                                                        child: Row(
                                                          mainAxisSize:
                                                              MainAxisSize.min,
                                                          children: [
                                                            Container(
                                                              width: 5,
                                                              height: 5,
                                                              decoration:
                                                                  const BoxDecoration(
                                                                    color: Color(
                                                                      0xFF16A34A,
                                                                    ),
                                                                    shape: BoxShape
                                                                        .circle,
                                                                  ),
                                                            ),
                                                            const SizedBox(
                                                              width: 4,
                                                            ),
                                                            Text(
                                                              'Connected',
                                                              style: Theme.of(context)
                                                                  .textTheme
                                                                  .bodySmall
                                                                  ?.copyWith(
                                                                    color: const Color(
                                                                      0xFF16A34A,
                                                                    ),
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .w600,
                                                                    fontSize: 9,
                                                                  ),
                                                            ),
                                                          ],
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ],
                                            );
                                          },
                                        ),
                                      ],
                                    );
                                  },
                                ),
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
