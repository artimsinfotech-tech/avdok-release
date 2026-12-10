import 'package:avdok/Global/widgets/app_back_button.dart';
import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'dart:async';

import 'package:drift/drift.dart' hide Column;
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../Global/Components/permission_revoked_dialog.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../database/database.dart';
import '../../../../database/sync_to_drift_and_subscribe.dart';
import '../../../../services/globals.dart';
import '../../Users_employee/Common/employee_list_user_card.dart';
import '../Common/leave_config.dart' show showLeaveConfigurationSheet;
import '../Common/leave_details_panel.dart' show showLeaveDetailsSheet;

/// Phone layout for People › Leave.
///
/// Mirrors the data layer of [LeaveWeb] (same Drift streams and filtering) but
/// renders the single-column phone chrome used by the other phone pages: a
/// search field, a right-aligned configuration button, then the employee list.
/// Tapping an employee opens the leave details panel as a bottom sheet.
class LeavePhone extends StatefulWidget {
  const LeavePhone({super.key});

  @override
  State<LeavePhone> createState() => _LeavePhoneState();
}

class _LeavePhoneState extends State<LeavePhone> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  bool _isLoading = true;

  static const String _statusFilter = 'Pending';

  List<GlobalApproval> _approvals = [];
  List<AppUser> _employees = [];
  List<AppUser> _allUsers = [];
  List<DesignationData> _designations = [];

  // employeeId → number of pending leave applications (web parity).
  Map<String, int> _pendingLeavesByEmp = {};

  StreamSubscription? _approvalsSub;
  StreamSubscription? _usersSub;
  StreamSubscription? _allUsersSub;
  StreamSubscription? _designationsSub;
  StreamSubscription? _leavesSub;
  StreamSubscription? _permissionSub;

  String? _previousPermHash;
  bool _canManageApproval = false;
  bool _isRevocationDialogOpen = false;

  bool get _isAdmin {
    final user = Globals.userDetails;
    return user?.admin == true || user?.adminAdvocate == true;
  }

  @override
  void initState() {
    super.initState();
    _initStreams();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _approvalsSub?.cancel();
    _usersSub?.cancel();
    _allUsersSub?.cancel();
    _designationsSub?.cancel();
    _leavesSub?.cancel();
    _permissionSub?.cancel();
    super.dispose();
  }

  void _showRevocationDialog() {
    if (_isRevocationDialogOpen) return;
    _isRevocationDialogOpen = true;

    PermissionRevokedDialog.show(
      context,
      onReload: () {
        _isRevocationDialogOpen = false;
        // The leave tab is no longer usable — leave the page, mirroring how
        // the web shell jumps back to the dashboard on revocation.
        if (mounted && Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      },
    );
  }

  void _initStreams() {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) {
      setState(() => _isLoading = false);
      return;
    }

    final db = AppDatabase.instance;

    _approvalsSub?.cancel();
    _approvalsSub =
        (db.select(db.globalApprovals)
              ..where(
                (t) =>
                    t.firmId.equals(firmId) &
                    t.rowDeleted.equals(false) &
                    t.approvalType.equals('leave'),
              )
              ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
            .watch()
            .listen((approvals) {
              if (mounted) {
                setState(() {
                  _approvals = approvals;
                  _isLoading = false;
                });
              }
            });

    _usersSub?.cancel();
    _usersSub =
        (db.select(db.appUsers)..where(
              (u) =>
                  u.firmId.equals(firmId) &
                  u.rowDeleted.equals(false) &
                  u.terminated.equals(false) &
                  (u.admin.equals(false) | u.admin.isNull()),
            ))
            .watch()
            .listen((users) {
              if (mounted) {
                setState(() => _employees = users);
              }
            });

    _allUsersSub?.cancel();
    _allUsersSub =
        (db.select(db.appUsers)..where(
              (u) => u.firmId.equals(firmId) & u.rowDeleted.equals(false),
            ))
            .watch()
            .listen((users) {
              if (mounted) {
                setState(() => _allUsers = users);
              }
            });

    _designationsSub?.cancel();
    _designationsSub =
        (db.select(db.designation)..where((d) => d.firmId.equals(firmId)))
            .watch()
            .listen((designations) {
              if (mounted) {
                setState(() => _designations = designations);
              }
            });

    _permissionSub?.cancel();
    _permissionSub = watchUserPermission('leave').listen((perm) {
      if (!mounted) return;
      final canManageApproval = perm.hasManagesApproval;
      final currentHash =
          '${perm.canView}|${perm.canViewAll}|${perm.canCreate}|'
          '${perm.canUpdate}|${perm.canDelete}|${perm.managesApproval}';
      final prevHash = _previousPermHash;
      _previousPermHash = currentHash;

      if (_canManageApproval != canManageApproval) {
        setState(() => _canManageApproval = canManageApproval);
      }

      // Ignore sync-driven re-emissions and emissions that arrive before the
      // user details are ready — only react to a real permission change.
      if (SyncToDriftAndSubscribe.isSyncing) return;
      if (Globals.userDetails == null) return;
      if (prevHash != null && prevHash != currentHash) {
        _showRevocationDialog();
      }
    });

    _leavesSub?.cancel();
    _leavesSub =
        (db.select(db.leaves)..where(
              (l) =>
                  l.firmId.equals(firmId) &
                  (l.status.equals('Pending') | l.status.equals('Submitted')) &
                  l.rowDeleted.equals(false),
            ))
            .watch()
            .listen((leaves) {
              if (!mounted) return;
              final counts = <String, int>{};
              for (final l in leaves) {
                final empId = l.appliedById;
                if (empId != null) {
                  counts[empId] = (counts[empId] ?? 0) + 1;
                }
              }
              setState(() => _pendingLeavesByEmp = counts);
            });
  }

  List<GlobalApproval> _getLeavesForEmployee(AppUser employee) {
    return _approvals.where((leave) {
      if (leave.actionBy != employee.id) return false;
      final status = leave.status ?? 'Pending';
      if (_statusFilter == 'Approved') return status == 'Approved';
      if (_statusFilter == 'Denied') return status == 'Denied';
      return status == 'Pending' || status == 'Submitted';
    }).toList();
  }

  void _openDetails(AppUser employee) {
    showLeaveDetailsSheet(
      context,
      selectedEmp: employee,
      employeeLeaves: _getLeavesForEmployee(employee),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    final currentUserId = Globals.userDetails?.id;
    final filteredEmployees = _employees.where((e) {
      if (e.id == currentUserId) return false;
      final name = (e.name ?? '').toLowerCase();
      final email = (e.email ?? '').toLowerCase();
      return _searchQuery.isEmpty ||
          name.contains(_searchQuery) ||
          email.contains(_searchQuery);
    }).toList();

    return PhoneScaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        leading: const AppBackButton(),
        backgroundColor: colorScheme.surface,
        elevation: 0,
        title: Align(
          alignment: Alignment.centerRight,
          child: Text(
            'Leave',
            style: textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurface,
            ),
          ),
        ),
      ),
      // Leave configuration is admin-only — surfaced as the page FAB.
      floatingActionButton: _isAdmin
          ? FloatingActionButton.extended(
              onPressed: () {
                FocusManager.instance.primaryFocus?.unfocus();
                showLeaveConfigurationSheet(context);
              },
              backgroundColor: colorScheme.primary,
              foregroundColor: colorScheme.onPrimary,
              icon: const Icon(Icons.settings_rounded, size: 20),
              label: const Text(
                'Configuration',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            )
          : null,
      body: ListView(
        // Extra bottom room when the FAB is visible so it never covers the
        // last employee card (same convention as My Leave).
        padding: EdgeInsets.fromLTRB(20, 10, 20, _isAdmin ? 96 : 40),
        children: [
          CustomTextField(
            controller: _searchController,
            hintText: 'Search employees...',
            showLeadingIcon: true,
            leadingIcon: CupertinoIcons.search,
            fillColor: colorScheme.primary.withValues(alpha: 0.05),
            onChanged: (value) {
              setState(() => _searchQuery = value.trim().toLowerCase());
            },
          ),
          const SizedBox(height: 20),
          if (_isLoading)
            const Center(
              child: Padding(
                padding: EdgeInsets.only(top: 40),
                child: CircularProgressIndicator(),
              ),
            )
          else if (filteredEmployees.isEmpty)
            Center(
              child: Padding(
                padding: const EdgeInsets.only(top: 40),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.people_outline_rounded,
                      size: 48,
                      color: colorScheme.primary.withValues(alpha: 0.3),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      _searchQuery.isEmpty
                          ? 'No employees found'
                          : 'No results for "$_searchQuery"',
                      style: textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            ListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: filteredEmployees.length,
              itemBuilder: (context, index) {
                final emp = filteredEmployees[index];
                // Pending badge matches the web page: the leaves-based count
                // when present, otherwise the pending approvals count — and
                // only for users holding the leave "manages approval"
                // permission.
                final pendingFromLeaves = _pendingLeavesByEmp[emp.id] ?? 0;
                final pendingFromApprovals = _approvals.where((a) {
                  if (a.actionBy != emp.id) return false;
                  final s = a.status ?? 'Pending';
                  return s == 'Pending' || s == 'Submitted';
                }).length;
                final rawPendingCount = pendingFromLeaves > 0
                    ? pendingFromLeaves
                    : pendingFromApprovals;
                final pendingCount = _canManageApproval ? rawPendingCount : 0;
                return InkWell(
                  onTap: () => _openDetails(emp),
                  hoverColor: Colors.transparent,
                  splashColor: Colors.transparent,
                  highlightColor: Colors.transparent,
                  borderRadius: BorderRadius.circular(16),
                  child: EmployeeListUserCard(
                    user: emp,
                    colorScheme: colorScheme,
                    textTheme: textTheme,
                    isLoading: false,
                    allUsers: _allUsers,
                    designations: _designations,
                    isSelected: false,
                    showAssignedTo: false,
                    hasPendingLeave: pendingCount > 0,
                    pendingCount: pendingCount,
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}
