import 'package:material_ui/material_ui.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:rxdart/rxdart.dart';

import '../Common/add_or_edit_designation.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../services/globals.dart';
import '../../../../database/database.dart';
import '../../../../services/designation_service.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/file_viewer.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../Global/Components/permissions/permissions_list.dart';
import '../../../../services/user_service.dart';
import 'package:avdok/services/hierarchy.dart';
import '../../../../Global/Components/hierarchy_canvas.dart';
import '../Common/designation_hierarchy_view.dart';

class DesignationWeb extends StatefulWidget {
  const DesignationWeb({super.key});

  @override
  State<DesignationWeb> createState() => _DesignationWebState();
}

class _DesignationWebState extends State<DesignationWeb> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String? _deletingId; // Track which designation is being deleted
  String? _selectedDesignationId;
  String? _selectedDesignationName; // NEW: For logging

  /// General (card list) or Hierarchy (org chart) view of the left panel.
  bool _hierarchyView = false;
  late Stream<Map<String, dynamic>> _designationsStream;
  late Stream<List<AppUser>> _usersStream;
  late FocusNode _searchFocusNode;

  final ValueNotifier<String?> _selectedDesignationIdNotifier =
      ValueNotifier<String?>(null);

  void _showNewDesignationDrawer(
    BuildContext context, {
    bool edit = false,
    DesignationData? designation,
    List<DesignationData>? initialDesignations,
  }) {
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
              child: AddOrEditDesignation(
                edit: edit,
                designation: designation,
                initialDesignations: initialDesignations,
                onCreated: () {
                  Navigator.of(context).pop();
                },
              ),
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

  @override
  void initState() {
    super.initState();
    _searchFocusNode = FocusNode();
    selectedTabId.addListener(_handleTabChange);

    if (selectedTabId.value == 'designation') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _searchFocusNode.requestFocus();
      });
    }

    _designationsStream = Rx.combineLatest2(
      DesignationService.streamDesignations(),
      DesignationService.streamEmployeeCounts(),
      (designations, counts) => {
        'designations': designations,
        'counts': counts,
      },
    ).asBroadcastStream();
    _usersStream = UserService.streamUsers();
  }

  @override
  void dispose() {
    selectedTabId.removeListener(_handleTabChange);
    _searchFocusNode.dispose();
    _searchController.dispose();
    _selectedDesignationIdNotifier.dispose();
    super.dispose();
  }

  void _handleTabChange() {
    if (selectedTabId.value == 'designation' && mounted) {
      // Use a small delay to ensure the widget is active and visible in IndexedStack
      Future.delayed(const Duration(milliseconds: 100), () {
        if (mounted && selectedTabId.value == 'designation') {
          FocusScope.of(context).requestFocus(_searchFocusNode);
        }
      });
    }
  }

  Stream<List<Permission>> _fetchDesignationPermissions(
    String? employeeId,
    String? designationId,
  ) {
    if (designationId == null) {
      return Stream.value(const <Permission>[]);
    }
    final query = AppDatabase.instance.select(AppDatabase.instance.permissions)
      ..where(
        (t) => Expression.and([
          t.dsgId.equals(designationId),
          Expression.or([t.rowDeleted.equals(false), t.rowDeleted.isNull()]),
        ]),
      )
      ..orderBy([
        (t) => OrderingTerm.desc(t.updatedAt),
        (t) => OrderingTerm.desc(t.createdAt),
      ]);
    return query.watch();
  }

  Future<void> _triggerPermissionSync(List<SyncOp> ops) async {
    await LocalToCloud.syncData(ops: ops);
  }

  /// Org chart (shared with the phone page). Selection drives the
  /// employees / permissions panels, like the card list; the first search
  /// match is selected when nothing is.
  Widget _buildHierarchy({
    required List<DesignationData> designations,
    required Map<String, int> counts,
    required List<DesignationData> searchMatches,
  }) {
    if (_selectedDesignationId == null && searchMatches.isNotEmpty) {
      _selectedDesignationId = searchMatches.first.id;
      _selectedDesignationName = searchMatches.first.designationName;
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: DesignationHierarchyView(
        designations: designations,
        counts: counts,
        searchQuery: _searchQuery,
        selectedId: _selectedDesignationId,
        onSelect: (d) => setState(() {
          _selectedDesignationId = d.id;
          _selectedDesignationName = d.designationName;
        }),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Row: Title & Action
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.assignment_ind_rounded,
                    size: 28,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'Designation',
                    style: textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: colorScheme.onSurface,
                      letterSpacing: -0.5,
                    ),
                  ),
                ],
              ),
              ElevatedButton.icon(
                onPressed: () => _showNewDesignationDrawer(context),
                style: ElevatedButton.styleFrom(
                  backgroundColor: colorScheme.primary,
                  foregroundColor: colorScheme.onPrimary,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 16,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.add, size: 20),
                label: const Text(
                  'New Designation',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),

          // Content Area
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Left Sidebar / Selection Column
                Expanded(
                  flex: _hierarchyView ? 3 : 1,
                  child: Container(
                    height: double.infinity,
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
                          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                          child: HierarchyViewSwitch(
                            hierarchy: _hierarchyView,
                            onChanged: (v) =>
                                setState(() => _hierarchyView = v),
                          ),
                        ),
                        // Search Bar
                        Padding(
                          padding: const EdgeInsets.all(16),
                          child: CustomTextField(
                            controller: _searchController,
                            focusNode: _searchFocusNode,
                            hintText: 'Search designations...',
                            showLeadingIcon: true,
                            leadingIcon: CupertinoIcons.search,
                            fillColor: colorScheme.primary.withValues(
                              alpha: 0.05,
                            ),
                            onChanged: (value) {
                              setState(() {
                                _searchQuery = value.toLowerCase();
                              });
                            },
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Cards
                        Expanded(
                          child: StreamBuilder<Map<String, dynamic>>(
                            stream: _designationsStream,
                            builder: (context, snapshot) {
                              final data = snapshot.data;
                              final designations =
                                  (data?['designations']
                                      as List<DesignationData>?) ??
                                  [];
                              final counts =
                                  (data?['counts'] as Map<String, int>?) ?? {};

                              if (snapshot.connectionState ==
                                      ConnectionState.waiting &&
                                  !snapshot.hasData) {
                                return const SizedBox.shrink();
                              }

                              if (snapshot.hasError) {
                                return Center(
                                  child: Text('Error: ${snapshot.error}'),
                                );
                              }

                              final firmId = Globals.firmDetails?.id;
                              final filteredList = designations.where((d) {
                                final searchMatches = (d.designationName ?? '')
                                    .toLowerCase()
                                    .contains(_searchQuery);
                                final firmMatches = d.firmId == firmId;
                                return searchMatches && firmMatches;
                              }).toList();

                              // Helper for Hierarchical Sorting
                              List<DesignationData> sortHierarchically(
                                List<DesignationData> list,
                              ) {
                                final List<DesignationData> sorted = [];
                                final Map<String?, List<DesignationData>>
                                childrenMap = {};

                                final listIds = {for (final d in list) d.id};
                                for (var d in list) {
                                  for (final p in d.parentIds) {
                                    childrenMap.putIfAbsent(p, () => []).add(d);
                                  }
                                }

                                // A designation with several parents is
                                // listed once, under the first parent reached.
                                final placed = <String>{};
                                void addChildren(String? parentId) {
                                  final children = childrenMap[parentId];
                                  if (children != null) {
                                    // Sort children alphabetically among themselves
                                    children.sort(
                                      (a, b) => (a.designationName ?? '')
                                          .compareTo(b.designationName ?? ''),
                                    );
                                    for (var child in children) {
                                      if (!placed.add(child.id)) continue;
                                      sorted.add(child);
                                      addChildren(child.id);
                                    }
                                  }
                                }

                                // Start with roots (no parent in the filtered list)
                                final potentialRoots = list
                                    .where(
                                      (d) => !d.parentIds.any(listIds.contains),
                                    )
                                    .toList();

                                potentialRoots.sort(
                                  (a, b) => (a.designationName ?? '').compareTo(
                                    b.designationName ?? '',
                                  ),
                                );
                                for (var root in potentialRoots) {
                                  if (placed.add(root.id)) {
                                    sorted.add(root);
                                    addChildren(root.id);
                                  }
                                }
                                // Anything left (only possible with a loop)
                                // still shows.
                                sorted.addAll(
                                  list.where((d) => !placed.contains(d.id)),
                                );

                                return sorted;
                              }

                              final sortedList = sortHierarchically(
                                filteredList,
                              );

                              if (_hierarchyView) {
                                return _buildHierarchy(
                                  designations: designations,
                                  counts: counts,
                                  searchMatches: sortedList,
                                );
                              }

                              if (sortedList.isEmpty) {
                                return Center(
                                  child: Padding(
                                    padding: const EdgeInsets.only(top: 40),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          _searchQuery.isEmpty
                                              ? Icons.folder_open_outlined
                                              : Icons.search_off_outlined,
                                          size: 48,
                                          color: colorScheme.primary.withValues(
                                            alpha: 0.3,
                                          ),
                                        ),
                                        const SizedBox(height: 16),
                                        Text(
                                          _searchQuery.isEmpty
                                              ? 'No designations found'
                                              : 'No results for "$_searchQuery"',
                                          style: textTheme.bodyMedium?.copyWith(
                                            color: colorScheme.primary
                                                .withValues(alpha: 0.3),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              }

                              if (_selectedDesignationId == null &&
                                  sortedList.isNotEmpty) {
                                _selectedDesignationId = sortedList[0].id;
                              }

                              return ListView.builder(
                                padding: const EdgeInsets.only(
                                  left: 16,
                                  right: 16,
                                  bottom: 16,
                                ),
                                itemCount: sortedList.length,
                                itemBuilder: (context, index) {
                                  final d = sortedList[index];
                                  // Finding the name of the designation it reports to
                                  final reportsToNames = [
                                    for (final p in d.parentIds)
                                      ?designations
                                          .where((item) => item.id == p)
                                          .firstOrNull
                                          ?.designationName,
                                  ];
                                  final reportsToName = reportsToNames.isEmpty
                                      ? '-'
                                      : reportsToNames.join(', ');

                                  return InkWell(
                                    onTap: () {
                                      setState(() {
                                        _selectedDesignationId = d.id;
                                        _selectedDesignationName =
                                            d.designationName;
                                      });
                                    },
                                    mouseCursor: SystemMouseCursors.click,
                                    hoverColor: Colors.transparent,
                                    splashColor: Colors.transparent,
                                    highlightColor: Colors.transparent,
                                    borderRadius: BorderRadius.circular(16),
                                    child: DesignationCardWeb(
                                      name: d.designationName ?? '',
                                      reportsTo: reportsToName,
                                      employeeCount: counts[d.id] ?? 0,
                                      isLoading: _deletingId == d.id,
                                      isSelected:
                                          _selectedDesignationId == d.id,
                                      onEditTap: () {
                                        FocusManager.instance.primaryFocus
                                            ?.unfocus();
                                        _showNewDesignationDrawer(
                                          context,
                                          edit: true,
                                          designation: d,
                                          initialDesignations: designations,
                                        );
                                      },
                                      onDeleteTap: () async {
                                        FocusManager.instance.primaryFocus
                                            ?.unfocus();
                                        final employeeCount = counts[d.id] ?? 0;
                                        final hasSubordinates = designations
                                            .any(
                                              (item) =>
                                                  !item.rowDeleted &&
                                                  item.parentIds.contains(d.id),
                                            );

                                        if (employeeCount == 0 &&
                                            !hasSubordinates) {
                                          ConfirmationDialog.show(
                                            context: context,
                                            title: 'Delete Designation',
                                            message:
                                                'Are you sure you want to delete "${d.designationName ?? ''}"? This action cannot be undone.',
                                            confirmText: 'Delete',
                                            isDestructive: true,
                                            icon: Icons.delete_forever_rounded,
                                            onConfirm: () async {
                                              setState(
                                                () => _deletingId = d.id,
                                              );
                                              try {
                                                final db = AppDatabase.instance;
                                                // Find associated permissions to delete as well
                                                final permissions =
                                                    await (db.select(
                                                          db.permissions,
                                                        )..where(
                                                          (t) => t.dsgId.equals(
                                                            d.id,
                                                          ),
                                                        ))
                                                        .get();

                                                final List<SyncOp> ops = [
                                                  SyncOp(
                                                    tableName: 'designation',
                                                    data: {'id': d.id},
                                                    type: SyncType.delete,
                                                    description:
                                                        'Deleted designation: ${d.designationName}',
                                                  ),
                                                ];

                                                for (final perm
                                                    in permissions) {
                                                  ops.add(
                                                    SyncOp(
                                                      tableName: 'permissions',
                                                      data: {'id': perm.id},
                                                      type: SyncType.delete,
                                                      description:
                                                          'Deleted associated permissions for designation: ${d.designationName}',
                                                    ),
                                                  );
                                                }

                                                if (!context.mounted) return;
                                                await LocalToCloud.syncData(
                                                  context: context,
                                                  ops: ops,
                                                  onPop: () {
                                                    ToastService.show(
                                                      'Deleted successfully',
                                                      type: ToastType.success,
                                                    );
                                                  },
                                                );
                                              } catch (e) {
                                                if (!context.mounted) return;
                                                ToastService.show(
                                                  'Failed to delete designation: $e',
                                                  type: ToastType.error,
                                                );
                                              } finally {
                                                if (mounted) {
                                                  setState(
                                                    () => _deletingId = null,
                                                  );
                                                }
                                              }
                                            },
                                          );
                                        } else {
                                          String message =
                                              'Cannot delete designation as it has ';
                                          if (employeeCount > 0 &&
                                              hasSubordinates) {
                                            message +=
                                                'assigned employees and subordinates reporting to it.';
                                          } else if (employeeCount > 0) {
                                            message += 'assigned employees.';
                                          } else {
                                            message +=
                                                'subordinates reporting to it.';
                                          }
                                          ToastService.show(
                                            message,
                                            type: ToastType.error,
                                          );
                                        }
                                      },
                                    ),
                                  );
                                },
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 24),

                // Right Detail Column
                Expanded(
                  flex: _hierarchyView ? 2 : 1,
                  child: Column(
                    children: [
                      // Assigned Employees Section
                      Expanded(
                        child: Container(
                          decoration: BoxDecoration(
                            color: colorScheme.outline.withValues(alpha: 0.4),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: colorScheme.outline.withValues(alpha: 0.8),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(16),
                                margin: const EdgeInsets.only(bottom: 0),
                                decoration: BoxDecoration(
                                  border: Border(
                                    bottom: BorderSide(
                                      color: colorScheme.outline.withValues(
                                        alpha: 0.8,
                                      ),
                                    ),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.people_alt_outlined,
                                      color: colorScheme.primary,
                                      size: 20,
                                    ),
                                    const SizedBox(width: 12),
                                    Text(
                                      'Assigned Employees',
                                      style: textTheme.titleMedium?.copyWith(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Expanded(
                                child:
                                    _selectedDesignationId == null ||
                                        _selectedDesignationId!.isEmpty
                                    ? Center(
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.people_outline_rounded,
                                              size: 32,
                                              color: colorScheme.primary
                                                  .withValues(alpha: 0.3),
                                            ),
                                            const SizedBox(height: 12),
                                            Text(
                                              'Select a designation to see employees.',
                                              style: textTheme.bodyMedium
                                                  ?.copyWith(
                                                    color: colorScheme.primary
                                                        .withValues(alpha: 0.3),
                                                  ),
                                            ),
                                          ],
                                        ),
                                      )
                                    : StreamBuilder<List<AppUser>>(
                                        stream: _usersStream,
                                        builder: (context, snapshot) {
                                          if (snapshot.connectionState ==
                                              ConnectionState.waiting) {
                                            return const Center(
                                              child:
                                                  CircularProgressIndicator(),
                                            );
                                          }
                                          final employees =
                                              snapshot.data
                                                  ?.where(
                                                    (u) =>
                                                        u.designationId ==
                                                        _selectedDesignationId,
                                                  )
                                                  .toList() ??
                                              [];

                                          if (employees.isEmpty) {
                                            return Center(
                                              child: Column(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Icon(
                                                    Icons
                                                        .people_outline_rounded,
                                                    size: 32,
                                                    color: colorScheme.primary
                                                        .withValues(alpha: 0.3),
                                                  ),
                                                  const SizedBox(height: 12),
                                                  Text(
                                                    'No employees assigned yet.',
                                                    style: textTheme.bodyMedium
                                                        ?.copyWith(
                                                          color: colorScheme
                                                              .primary
                                                              .withValues(
                                                                alpha: 0.3,
                                                              ),
                                                        ),
                                                  ),
                                                ],
                                              ),
                                            );
                                          }

                                          return ListView.builder(
                                            padding: const EdgeInsets.only(
                                              top: 16,
                                              left: 16,
                                              right: 16,
                                            ),
                                            itemCount: employees.length,
                                            itemBuilder: (context, index) {
                                              final emp = employees[index];
                                              final isTerminated =
                                                  emp.terminated;
                                              return Container(
                                                margin: const EdgeInsets.only(
                                                  bottom: 16,
                                                ),
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      vertical: 8,
                                                      horizontal: 12,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: colorScheme.primary
                                                      .withValues(alpha: 0.02),
                                                  borderRadius:
                                                      BorderRadius.circular(12),
                                                  border: Border.all(
                                                    color: colorScheme.outline
                                                        .withValues(alpha: 0.6),
                                                  ),
                                                ),
                                                child: Row(
                                                  children: [
                                                    CircleAvatar(
                                                      radius: 18,
                                                      backgroundColor:
                                                          colorScheme.primary
                                                              .withValues(
                                                                alpha: 0.1,
                                                              ),
                                                      child:
                                                          emp.userImage !=
                                                                  null &&
                                                              emp
                                                                  .userImage!
                                                                  .isNotEmpty
                                                          ? ClipOval(
                                                              child: Image(
                                                                image: storageImageProvider(
                                                                  emp.userImage!,
                                                                ),
                                                                width: 36,
                                                                height: 36,
                                                                fit: BoxFit
                                                                    .cover,
                                                                errorBuilder:
                                                                    (
                                                                      context,
                                                                      error,
                                                                      stackTrace,
                                                                    ) => Icon(
                                                                      Icons
                                                                          .person_rounded,
                                                                      size: 18,
                                                                      color: colorScheme
                                                                          .primary,
                                                                    ),
                                                              ),
                                                            )
                                                          : Text(
                                                              (emp.name ?? '?')
                                                                  .substring(
                                                                    0,
                                                                    1,
                                                                  )
                                                                  .toUpperCase(),
                                                              style: TextStyle(
                                                                fontSize: 14,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .bold,
                                                                color:
                                                                    colorScheme
                                                                        .primary,
                                                              ),
                                                            ),
                                                    ),
                                                    const SizedBox(width: 12),
                                                    Expanded(
                                                      child: Text(
                                                        emp.name ?? 'No Name',
                                                        style: textTheme
                                                            .bodyMedium
                                                            ?.copyWith(
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w500,
                                                            ),
                                                      ),
                                                    ),
                                                    Container(
                                                      padding:
                                                          const EdgeInsets.symmetric(
                                                            horizontal: 8,
                                                            vertical: 4,
                                                          ),
                                                      decoration: BoxDecoration(
                                                        color:
                                                            (isTerminated
                                                                    ? Colors.red
                                                                    : Colors
                                                                          .green)
                                                                .withValues(
                                                                  alpha: 0.1,
                                                                ),
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              8,
                                                            ),
                                                        border: Border.all(
                                                          color:
                                                              (isTerminated
                                                                      ? Colors
                                                                            .red
                                                                      : Colors
                                                                            .green)
                                                                  .withValues(
                                                                    alpha: 0.2,
                                                                  ),
                                                        ),
                                                      ),
                                                      child: Text(
                                                        isTerminated
                                                            ? 'Terminated'
                                                            : 'Active',
                                                        style: textTheme
                                                            .labelSmall
                                                            ?.copyWith(
                                                              color:
                                                                  isTerminated
                                                                  ? Colors
                                                                        .red
                                                                        .shade700
                                                                  : Colors
                                                                        .green
                                                                        .shade700,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .bold,
                                                            ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              );
                                            },
                                          );
                                        },
                                      ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),

                      // Permissions Section
                      Expanded(
                        flex: 2,
                        child: Container(
                          padding: const EdgeInsets.all(24),
                          decoration: BoxDecoration(
                            color: colorScheme.outline.withValues(alpha: 0.4),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: colorScheme.outline.withValues(alpha: 0.8),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                padding: const EdgeInsets.only(bottom: 16),
                                margin: const EdgeInsets.only(bottom: 24),
                                decoration: BoxDecoration(
                                  border: Border(
                                    bottom: BorderSide(
                                      color: colorScheme.outline.withValues(
                                        alpha: 0.8,
                                      ),
                                    ),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.admin_panel_settings_outlined,
                                      color: colorScheme.primary,
                                      size: 20,
                                    ),
                                    const SizedBox(width: 12),
                                    Text(
                                      'Permissions',
                                      style: textTheme.titleMedium?.copyWith(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Expanded(
                                child:
                                    _selectedDesignationId == null ||
                                        _selectedDesignationId!.isEmpty
                                    ? Center(
                                        child: Column(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            Icon(
                                              Icons.ads_click_outlined,
                                              size: 48,
                                              color: colorScheme.primary
                                                  .withValues(alpha: 0.3),
                                            ),
                                            const SizedBox(height: 16),
                                            Text(
                                              'No designation is selected',
                                              style: textTheme.bodyLarge
                                                  ?.copyWith(
                                                    color: colorScheme.primary
                                                        .withValues(alpha: 0.3),
                                                    fontWeight: FontWeight.w500,
                                                  ),
                                            ),
                                          ],
                                        ),
                                      )
                                    : PermissionsList(
                                        designationId: _selectedDesignationId,
                                        entityName: _selectedDesignationName,
                                        fetchPermissions:
                                            _fetchDesignationPermissions,
                                        triggerSync: _triggerPermissionSync,
                                        resolveFirmId: () =>
                                            Globals.firmDetails?.id,
                                      ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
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

class DesignationCardWeb extends StatelessWidget {
  final String name;
  final String reportsTo;
  final int employeeCount;
  final bool isLoading;
  final bool isSelected;
  final VoidCallback onEditTap;
  final VoidCallback onDeleteTap;

  const DesignationCardWeb({
    super.key,
    required this.name,
    required this.reportsTo,
    required this.employeeCount,
    this.isLoading = false,
    this.isSelected = false,
    required this.onEditTap,
    required this.onDeleteTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final isLight = theme.brightness == Brightness.light;

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isLight
            ? const Color.fromARGB(255, 230, 229, 229)
            : const Color.fromARGB(255, 19, 19, 19),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isSelected
              ? colorScheme.tertiary
              : colorScheme.outline.withValues(alpha: 0.8),
          width: isSelected ? 2 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (reportsTo != '-' && reportsTo.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.blue.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: Colors.blue.withValues(alpha: 0.2),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.account_tree_outlined,
                                  size: 14,
                                  color: Colors.blue.shade700,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  'Reports to: $reportsTo',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: Colors.blue.shade700,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.orange.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: Colors.orange.withValues(alpha: 0.2),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.people_alt_rounded,
                                size: 14,
                                color: Colors.orange.shade800,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                '$employeeCount Employees',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: Colors.orange.shade800,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: onEditTap,
                icon: Icon(
                  Icons.edit_note_rounded,
                  color: colorScheme.primary,
                  size: 22,
                ),
              ),
              const SizedBox(width: 4),
              if (isLoading)
                const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                IconButton(
                  onPressed: onDeleteTap,
                  icon: Icon(
                    Icons.delete_outline_rounded,
                    color: colorScheme.error,
                    size: 22,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
