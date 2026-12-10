import 'dart:async';
import 'package:avdok/Global/widgets/app_back_button.dart';
import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'package:material_ui/material_ui.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:rxdart/rxdart.dart';

import '../../../../database/database.dart';
import '../../../../services/user_service.dart';
import '../../../../services/designation_service.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/widgets/filter_chip_widget.dart';
import '../../../../services/globals.dart';
import '../Common/add_employee.dart';
import '../Common/employee_list_user_card.dart';
import 'user_details_bottomsheet.dart';
import 'package:avdok/services/hierarchy.dart';
import '../../../../Global/Components/hierarchy_canvas.dart';
import '../Common/employee_hierarchy_view.dart';

class UsersOrEmployeePage extends StatefulWidget {
  const UsersOrEmployeePage({super.key});

  @override
  State<UsersOrEmployeePage> createState() => _UsersOrEmployeePageState();
}

class _UsersOrEmployeePageState extends State<UsersOrEmployeePage> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String _statusFilter = 'Active';

  /// Shared by the General list and the Hierarchy chart. A BehaviorSubject
  /// replays the latest value, so the view that mounts after a switch gets
  /// data at once (a plain broadcast stream would leave it loading forever).
  final BehaviorSubject<CombinedUserData> _combinedSubject = BehaviorSubject();
  StreamSubscription<CombinedUserData>? _combinedSub;
  Stream<CombinedUserData> get _combinedStream => _combinedSubject.stream;

  /// General (card list) or Hierarchy (org chart) view.
  bool _hierarchyView = false;

  /// Last person tapped in the org chart (highlighted there).
  String? _hierarchySelectedId;

  @override
  void initState() {
    super.initState();
    _combinedSub = CombineLatestStream.combine3(
      UserService.streamUsers(),
      UserService.streamAllUsers(),
      DesignationService.streamDesignations(),
      (employees, allUsers, designations) => CombinedUserData(
        employees: employees,
        allUsers: allUsers,
        designations: designations,
      ),
    ).listen(_combinedSubject.add, onError: _combinedSubject.addError);
  }

  @override
  void dispose() {
    _combinedSub?.cancel();
    _combinedSubject.close();
    _searchController.dispose();
    super.dispose();
  }

  void _showEmployeeDetails(
    AppUser user,
    List<DesignationData> designations,
    List<AppUser> allUsers,
  ) {
    FocusManager.instance.primaryFocus?.unfocus();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => UserDetailsBottomSheet(
        user: user,
        designations: designations,
        allUsers: allUsers,
      ),
    );
  }

  Widget _buildSearchAndFilters(ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CustomTextField(
          controller: _searchController,
          hintText: 'Search users / employees...',
          showLeadingIcon: true,
          leadingIcon: CupertinoIcons.search,
          fillColor: colorScheme.primary.withValues(alpha: 0.05),
          onChanged: (value) {
            setState(() {
              _searchQuery = value.toLowerCase();
            });
          },
        ),
        const SizedBox(height: 12),
        Row(
          children: ['Active', 'Terminated'].map((s) {
            return FilterChipWidget(
              label: s,
              isSelected: _statusFilter == s,
              onTap: () {
                setState(() => _statusFilter = s);
              },
            );
          }).toList(),
        ),
      ],
    );
  }

  /// Org chart (shared with the web page). Tapping a person opens the same
  /// details sheet as tapping their card; it updates live with the data.
  Widget _buildHierarchyBody(ColorScheme colorScheme) {
    return Padding(
      // Bottom room so the "New Employee" button never covers the chart's
      // zoom controls.
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 88),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildSearchAndFilters(colorScheme),
          const SizedBox(height: 12),
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: colorScheme.outline.withValues(alpha: 0.8),
                ),
              ),
              child: StreamBuilder<CombinedUserData>(
                stream: _combinedStream,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting &&
                      !snapshot.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final data = snapshot.data;
                  final designations = data?.designations ?? const [];
                  final allUsers = data?.allUsers ?? const [];
                  return EmployeeHierarchyView(
                    employees: data?.employees ?? const [],
                    allUsers: allUsers,
                    designations: designations,
                    statusFilter: _statusFilter,
                    searchQuery: _searchQuery,
                    selectedId: _hierarchySelectedId,
                    onSelect: (u) {
                      setState(() => _hierarchySelectedId = u.id);
                      _showEmployeeDetails(u, designations, allUsers);
                    },
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return PhoneScaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        leading: const AppBackButton(),
        backgroundColor: colorScheme.surface,
        elevation: 0,
        title: Align(
          alignment: Alignment.centerRight,
          child: Text(
            'Users / Employees',
            style: textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurface,
            ),
          ),
        ),
      ),
      body: GestureDetector(
        onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
        behavior: HitTestBehavior.opaque,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
              child: HierarchyViewSwitch(
                hierarchy: _hierarchyView,
                onChanged: (v) => setState(() => _hierarchyView = v),
              ),
            ),
            Expanded(
              child: _hierarchyView
                  ? _buildHierarchyBody(colorScheme)
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 80),
                      children: [
                        // Search Bar and Status Filter Row
                        _buildSearchAndFilters(colorScheme),
                        const SizedBox(height: 24),

                        // Employee List
                        StreamBuilder<CombinedUserData>(
                          stream: _combinedStream,
                          builder: (context, snapshot) {
                            if (snapshot.connectionState ==
                                    ConnectionState.waiting &&
                                !snapshot.hasData) {
                              return const Center(
                                child: CircularProgressIndicator(),
                              );
                            }

                            final employees = snapshot.data?.employees ?? [];
                            final allUsers = snapshot.data?.allUsers ?? [];
                            final designations =
                                snapshot.data?.designations ?? [];

                            final filteredList = employees.where((u) {
                              final matchesStatus = _statusFilter == 'Active'
                                  ? !u.terminated
                                  : u.terminated;
                              final matchesSearch =
                                  _searchQuery.isEmpty ||
                                  (u.name ?? '').toLowerCase().contains(
                                    _searchQuery,
                                  ) ||
                                  (u.email ?? '').toLowerCase().contains(
                                    _searchQuery,
                                  );
                              return matchesStatus && matchesSearch;
                            }).toList();

                            // Sort (optional but following web)
                            final sortedList = _sortHierarchically(
                              filteredList,
                            );

                            if (sortedList.isEmpty) {
                              return Center(
                                child: Padding(
                                  padding: const EdgeInsets.only(top: 40),
                                  child: Text(
                                    _searchQuery.isEmpty
                                        ? 'No results found'
                                        : 'No results for "$_searchQuery"',
                                    style: textTheme.bodyMedium?.copyWith(
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              );
                            }

                            return ListView.builder(
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              itemCount: sortedList.length,
                              itemBuilder: (context, index) {
                                final user = sortedList[index];
                                return InkWell(
                                  onTap: () => _showEmployeeDetails(
                                    user,
                                    designations,
                                    allUsers,
                                  ),
                                  hoverColor: Colors.transparent,
                                  splashColor: Colors.transparent,
                                  highlightColor: Colors.transparent,
                                  borderRadius: BorderRadius.circular(16),
                                  child: EmployeeListUserCard(
                                    user: user,
                                    colorScheme: colorScheme,
                                    textTheme: textTheme,
                                    isLoading: false,
                                    allUsers: allUsers,
                                    designations: designations,
                                    isSelected:
                                        false, // Don't show focus border in phone
                                  ),
                                );
                              },
                            );
                          },
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () {
          if (!Globals.checkInternetWithToast()) return;
          showModalBottomSheet(
            context: context,
            isScrollControlled: true,
            useSafeArea: true,
            backgroundColor: Colors.transparent,
            builder: (context) =>
                Center(child: AddEmployee(onCreated: () => setState(() {}))),
          );
        },
        backgroundColor: colorScheme.primary,
        foregroundColor: colorScheme.onPrimary,
        icon: const Icon(Icons.add),
        label: const Text('New Employee'),
      ),
    );
  }

  List<AppUser> _sortHierarchically(List<AppUser> filteredUsers) {
    final sortedUsers = <AppUser>[];
    final userMap = <String, AppUser>{for (final u in filteredUsers) u.id: u};
    final queue = <AppUser>[
      ...filteredUsers.where((u) => !u.managerIdList.any(userMap.containsKey)),
    ];
    final visited = <String>{};
    while (queue.isNotEmpty) {
      final current = queue.removeAt(0);
      if (visited.contains(current.id)) continue;
      visited.add(current.id);
      sortedUsers.add(current);
      final children = filteredUsers
          .where(
            (u) =>
                u.managerIdList.contains(current.id) && !visited.contains(u.id),
          )
          .toList();
      queue.insertAll(0, children);
    }
    for (final u in filteredUsers) {
      if (!visited.contains(u.id)) sortedUsers.add(u);
    }
    return sortedUsers;
  }
}

class CombinedUserData {
  final List<AppUser> employees;
  final List<AppUser> allUsers;
  final List<DesignationData> designations;

  CombinedUserData({
    required this.employees,
    required this.allUsers,
    required this.designations,
  });
}
