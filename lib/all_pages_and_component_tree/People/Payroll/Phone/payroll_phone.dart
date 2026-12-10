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
import '../Common/payroll_configuration.dart';
import '../Common/payroll_details_panel.dart';

class PayrollPhone extends StatefulWidget {
  const PayrollPhone({super.key});

  @override
  State<PayrollPhone> createState() => _PayrollPhoneState();
}

class _PayrollPhoneState extends State<PayrollPhone> {
  final _searchController = TextEditingController();
  String _searchQuery = '';
  bool _isLoading = true;

  List<AppUser> _employees = [];
  List<AppUser> _allUsers = [];
  List<DesignationData> _designations = [];

  StreamSubscription? _usersSub;
  StreamSubscription? _allUsersSub;
  StreamSubscription? _designationsSub;
  StreamSubscription? _permissionSub;

  String? _previousPermHash;
  bool _isRevocationDialogOpen = false;

  void _showRevocationDialog() {
    if (_isRevocationDialogOpen) return;
    _isRevocationDialogOpen = true;

    PermissionRevokedDialog.show(
      context,
      onReload: () {
        _isRevocationDialogOpen = false;
        Navigator.of(context).pop();
      },
    );
  }

  @override
  void initState() {
    super.initState();
    _initStreams();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _usersSub?.cancel();
    _allUsersSub?.cancel();
    _designationsSub?.cancel();
    _permissionSub?.cancel();
    super.dispose();
  }

  bool get _isAdmin {
    final user = Globals.userDetails;
    return user?.admin == true || user?.adminAdvocate == true;
  }

  void _initStreams() {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;

    final db = AppDatabase.instance;

    _usersSub?.cancel();
    _usersSub =
        (db.select(db.appUsers)..where(
              (u) =>
                  u.firmId.equals(firmId) &
                  u.rowDeleted.equals(false) &
                  (u.admin.equals(false) | u.admin.isNull()),
            ))
            .watch()
            .listen((users) {
              if (mounted) {
                setState(() {
                  _employees = users;
                  _isLoading = false;
                });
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
                setState(() {
                  _allUsers = users;
                });
              }
            });

    _designationsSub?.cancel();
    _designationsSub =
        (db.select(db.designation)..where((d) => d.firmId.equals(firmId)))
            .watch()
            .listen((designations) {
              if (mounted) {
                setState(() {
                  _designations = designations;
                });
              }
            });

    _permissionSub?.cancel();
    _permissionSub = watchUserPermission('payroll').listen((perm) {
      if (!mounted) return;

      final currentHash =
          '${perm.canView}|${perm.canViewAll}|${perm.canCreate}|'
          '${perm.canUpdate}|${perm.canDelete}|${perm.managesApproval}';
      final prevHash = _previousPermHash;
      _previousPermHash = currentHash;

      // Ignore sync-driven re-emissions and emissions that arrive before the
      // user details are ready — only react to a real permission change.
      if (SyncToDriftAndSubscribe.isSyncing) return;
      if (Globals.userDetails == null) return;
      if (prevHash != null && prevHash != currentHash) {
        _showRevocationDialog();
      }
    });
  }

  void _openDetails(AppUser employee) {
    FocusManager.instance.primaryFocus?.unfocus();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final cs = Theme.of(sheetContext).colorScheme;
        return FractionallySizedBox(
          heightFactor: 1,
          child: Container(
            decoration: BoxDecoration(
              color: cs.surface,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(20),
                topRight: Radius.circular(20),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: SafeArea(
              child: PayrollDetailsPanel(
                selectedEmp: employee,
                asBottomSheet: true,
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    final currentUserId = Globals.userDetails?.id;
    final filteredEmployees = _employees.where((e) {
      if (e.terminated) return false;
      // Hide the logged-in user from the payroll employee list.
      if (e.id == currentUserId) return false;
      return _searchQuery.isEmpty ||
          (e.name ?? '').toLowerCase().contains(_searchQuery);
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
            'Payroll',
            style: textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurface,
            ),
          ),
        ),
      ),
      // Payroll configuration is admin-only — surfaced as the page FAB.
      floatingActionButton: _isAdmin
          ? FloatingActionButton.extended(
              onPressed: () {
                FocusManager.instance.primaryFocus?.unfocus();
                showPayrollConfigurationSheet(context);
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
        // last employee card.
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
                    hasPendingLeave: false,
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}
