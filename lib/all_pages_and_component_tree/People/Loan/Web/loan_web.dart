import 'dart:async';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:drift/drift.dart' hide Column;

import '../../../../database/database.dart';
import '../../../../services/globals.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/Components/permission_revoked_dialog.dart';
import '../../../../database/sync_to_drift_and_subscribe.dart';
import '../../Users_employee/Common/employee_list_user_card.dart';
import '../Common/loan_configuration.dart';
import '../Common/loan_details_panel.dart';

class LoanWeb extends StatefulWidget {
  const LoanWeb({super.key});

  @override
  State<LoanWeb> createState() => _LoanWebState();
}

class _LoanWebState extends State<LoanWeb> {
  final _searchController = TextEditingController();
  late FocusNode _searchFocusNode;

  AppUser? _selectedEmp;
  bool _isLoading = true;

  String _statusFilter = 'Active';

  List<AppUser> _employees = [];
  List<AppUser> _allUsers = [];
  List<DesignationData> _designations = [];

  StreamSubscription? _usersSub;
  StreamSubscription? _allUsersSub;
  StreamSubscription? _designationsSub;
  StreamSubscription? _permissionSub;
  StreamSubscription? _loansSub;

  Map<String, int> _pendingLoanCounts = {};

  String? _previousPermHash;
  bool _canManageApproval = false;
  bool _isRevocationDialogOpen = false;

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

  @override
  void initState() {
    super.initState();
    _searchFocusNode = FocusNode();
    selectedTabId.addListener(_handleTabChange);
    _initStreams();

    if (selectedTabId.value == 'loan') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _searchFocusNode.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    selectedTabId.removeListener(_handleTabChange);
    _searchController.dispose();
    _searchFocusNode.dispose();
    _usersSub?.cancel();
    _allUsersSub?.cancel();
    _designationsSub?.cancel();
    _permissionSub?.cancel();
    _loansSub?.cancel();
    super.dispose();
  }

  void _handleTabChange() {
    if (selectedTabId.value == 'loan' && mounted) {
      // Re-entering the tab should always land on the first matching
      // employee in the current status/search filter, not the previous pick.
      setState(() {
        _selectedEmp = _firstVisibleEmployee;
      });
      Future.delayed(const Duration(milliseconds: 100), () {
        if (mounted && selectedTabId.value == 'loan') {
          FocusScope.of(context).requestFocus(_searchFocusNode);
        }
      });
    }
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
                  _selectedEmp ??= _firstVisibleEmployee;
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
    _permissionSub = watchUserPermission('loan').listen((perm) {
      if (mounted) {
        final canManageApproval = perm.hasManagesApproval;
        final currentHash =
            '${perm.canView}|${perm.canViewAll}|${perm.canCreate}|${perm.canUpdate}|${perm.canDelete}|${perm.managesApproval}';
        final prevHash = _previousPermHash;
        _previousPermHash = currentHash;

        if (_canManageApproval != canManageApproval) {
          setState(() {
            _canManageApproval = canManageApproval;
          });
        }

        if (SyncToDriftAndSubscribe.isSyncing) return;
        if (Globals.userDetails == null) return;

        if (prevHash != null && prevHash != currentHash) {
          _showRevocationDialog();
        }
      }
    });

    _loansSub?.cancel();
    _loansSub =
        (db.select(db.loans)..where(
              (l) =>
                  l.firmId.equals(firmId) &
                  l.status.equals('Pending') &
                  l.rowDeleted.equals(false),
            ))
            .watch()
            .listen((pendingLoans) {
              if (mounted) {
                final Map<String, int> counts = {};
                for (final loan in pendingLoans) {
                  final empId = loan.employeeId;
                  if (empId != null) {
                    counts[empId] = (counts[empId] ?? 0) + 1;
                  }
                }
                setState(() {
                  _pendingLoanCounts = counts;
                });
              }
            });
  }

  bool get _isAdmin {
    final user = Globals.userDetails;
    return user?.admin == true || user?.adminAdvocate == true;
  }

  bool _matchesFilters(AppUser e, String statusFilter, String search) {
    final isTerminated = e.terminated;
    final matchesStatus = statusFilter == 'Active'
        ? !isTerminated
        : isTerminated;
    final name = (e.name ?? '').toLowerCase();
    return matchesStatus && (search.isEmpty || name.contains(search));
  }

  /// First employee matching the current status filter + search text,
  /// excluding the logged-in user.
  AppUser? get _firstVisibleEmployee {
    final search = _searchController.text.trim().toLowerCase();
    final currentUserId = Globals.userDetails?.id;
    for (final e in _employees) {
      if (e.id == currentUserId) continue;
      if (_matchesFilters(e, _statusFilter, search)) {
        return e;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final search = _searchController.text.trim().toLowerCase();
    final currentUserId = Globals.userDetails?.id;
    final filteredEmployees = _employees.where((e) {
      if (e.id == currentUserId) return false;
      return _matchesFilters(e, _statusFilter, search);
    }).toList();

    if (_selectedEmp != null &&
        !filteredEmployees.any((e) => e.id == _selectedEmp!.id)) {
      _selectedEmp = null;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.credit_card_rounded,
                    size: 28,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'Loan',
                    style: textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ],
              ),
              if (_isAdmin)
                ElevatedButton.icon(
                  onPressed: () => showLoanConfiguration(context),
                  icon: Icon(
                    Icons.settings_rounded,
                    size: 18,
                    color: colorScheme.brightness == Brightness.light
                        ? Colors.white
                        : Colors.black,
                  ),
                  label: Text(
                    'Configuration',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: colorScheme.brightness == Brightness.light
                          ? Colors.white
                          : Colors.black,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: colorScheme.brightness == Brightness.light
                        ? Colors.black
                        : Colors.white,
                    foregroundColor: colorScheme.brightness == Brightness.light
                        ? Colors.white
                        : Colors.black,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 14,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 18),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  flex: 1,
                  child: Container(
                    decoration: BoxDecoration(
                      color: colorScheme.outline.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: colorScheme.outline.withValues(alpha: 0.8),
                      ),
                    ),
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(16),
                          child: Row(
                            children: [
                              Expanded(
                                child: CustomTextField(
                                  controller: _searchController,
                                  hintText: 'Search employees...',
                                  showLeadingIcon: true,
                                  leadingIcon: CupertinoIcons.search,
                                  focusNode: _searchFocusNode,
                                  onChanged: (_) => setState(() {}),
                                  fillColor: colorScheme.primary.withValues(
                                    alpha: 0.05,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              SizedBox(
                                width: 150,
                                child: CustomDropdown<String>(
                                  value: _statusFilter,
                                  hintText: 'Status',
                                  items: <String>['Active', 'Terminated']
                                      .map<DropdownMenuItem<String>>(
                                        (String value) =>
                                            DropdownMenuItem<String>(
                                              value: value,
                                              child: Text(value),
                                            ),
                                      )
                                      .toList(),
                                  onChanged: (String? newValue) {
                                    if (newValue != null) {
                                      setState(() {
                                        _statusFilter = newValue;
                                        _selectedEmp = _firstVisibleEmployee;
                                      });
                                    }
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: _isLoading
                              ? const Center(child: CircularProgressIndicator())
                              : filteredEmployees.isEmpty
                              ? Center(
                                  child: Padding(
                                    padding: const EdgeInsets.only(top: 40),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.people_outline_rounded,
                                          size: 48,
                                          color: colorScheme.primary.withValues(
                                            alpha: 0.3,
                                          ),
                                        ),
                                        const SizedBox(height: 16),
                                        Text(
                                          'No employees found',
                                          style: textTheme.bodyMedium?.copyWith(
                                            color: colorScheme.primary
                                                .withValues(alpha: 0.3),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                )
                              : ListView.builder(
                                  padding: const EdgeInsets.only(
                                    left: 16,
                                    right: 16,
                                    bottom: 16,
                                  ),
                                  itemCount: filteredEmployees.length,
                                  itemBuilder: (context, index) {
                                    final emp = filteredEmployees[index];
                                    final isSelected =
                                        _selectedEmp?.id == emp.id;
                                    final pendingCount = _canManageApproval
                                        ? _pendingLoanCounts[emp.id] ?? 0
                                        : 0;

                                    return InkWell(
                                      onTap: () {
                                        setState(() {
                                          _selectedEmp = emp;
                                        });
                                      },
                                      borderRadius: BorderRadius.circular(16),
                                      hoverColor: Colors.transparent,
                                      splashColor: Colors.transparent,
                                      highlightColor: Colors.transparent,
                                      mouseCursor: SystemMouseCursors.click,
                                      child: EmployeeListUserCard(
                                        user: emp,
                                        colorScheme: colorScheme,
                                        textTheme: textTheme,
                                        isLoading: false,
                                        allUsers: _allUsers,
                                        designations: _designations,
                                        isSelected: isSelected,
                                        showAssignedTo: false,
                                        hasPendingLeave: false,
                                        pendingCount: pendingCount,
                                      ),
                                    );
                                  },
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 24),
                Expanded(
                  flex: 2,
                  child: Container(
                    decoration: BoxDecoration(
                      color: colorScheme.outline.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: colorScheme.outline.withValues(alpha: 0.8),
                      ),
                    ),
                    child: _selectedEmp == null
                        ? Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.ads_click_outlined,
                                  size: 48,
                                  color: colorScheme.primary.withValues(
                                    alpha: 0.3,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                Text(
                                  'Select an employee',
                                  style: textTheme.bodyLarge?.copyWith(
                                    color: colorScheme.primary.withValues(
                                      alpha: 0.3,
                                    ),
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          )
                        : LoanDetailsPanel(selectedEmp: _selectedEmp!),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
