import 'dart:async';
import 'package:avdok/Global/widgets/app_back_button.dart';
import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxdart/rxdart.dart';

import '../Common/add_or_edit_designation.dart';
import 'dsg_permissions_phone.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../services/globals.dart';
import '../../../../database/database.dart';
import '../../../../services/designation_service.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../database/local_to_cloud.dart';
import 'employee_bottom_sheet.dart';
import 'package:avdok/services/hierarchy.dart';
import '../../../../Global/Components/hierarchy_canvas.dart';
import '../Common/designation_hierarchy_view.dart';

class DesignationsPage extends StatefulWidget {
  const DesignationsPage({super.key});

  @override
  State<DesignationsPage> createState() => _DesignationsPageState();
}

class _DesignationsPageState extends State<DesignationsPage> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String? _deletingId; // Track which designation is being deleted

  /// General (card list) or Hierarchy (org chart) view.
  bool _hierarchyView = false;

  /// Last designation tapped in the org chart (highlighted there).
  String? _hierarchySelectedId;

  /// Shared by the General list and the Hierarchy chart. A BehaviorSubject
  /// replays the latest value, so the view that mounts after a switch gets
  /// data at once (a plain broadcast stream would leave it loading forever).
  final BehaviorSubject<Map<String, dynamic>> _designationsSubject =
      BehaviorSubject();
  StreamSubscription<Map<String, dynamic>>? _designationsSub;
  Stream<Map<String, dynamic>> get _designationsStream =>
      _designationsSubject.stream;

  @override
  void initState() {
    super.initState();
    _designationsSub = Rx.combineLatest2(
      DesignationService.streamDesignations(),
      DesignationService.streamEmployeeCounts(),
      (designations, counts) => {
        'designations': designations,
        'counts': counts,
      },
    ).listen(_designationsSubject.add, onError: _designationsSubject.addError);
  }

  @override
  void dispose() {
    _designationsSub?.cancel();
    _designationsSubject.close();
    _searchController.dispose();
    super.dispose();
  }

  Widget _buildSearchField(ColorScheme colorScheme) => CustomTextField(
    controller: _searchController,
    hintText: 'Search designations...',
    showLeadingIcon: true,
    leadingIcon: CupertinoIcons.search,
    fillColor: colorScheme.primary.withValues(alpha: 0.05),
    onChanged: (value) {
      setState(() {
        _searchQuery = value.toLowerCase();
      });
    },
  );

  /// Actions for a designation tapped in the org chart: the same ones its
  /// card offers (employees, permissions, edit).
  void _showDesignationActions(
    DesignationData d,
    List<DesignationData> designations,
    int employeeCount,
  ) {
    FocusManager.instance.primaryFocus?.unfocus();
    showModalBottomSheet(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        final text = Theme.of(ctx).textTheme;
        Widget action(IconData icon, String label, VoidCallback onTap) =>
            ListTile(
              leading: Icon(icon, color: cs.primary),
              title: Text(label),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () {
                Navigator.pop(ctx);
                onTap();
              },
            );
        return Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  d.designationName ?? '',
                  style: text.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              action(
                Icons.people_alt_outlined,
                'Employees ($employeeCount)',
                () => _openEmployees(d),
              ),
              action(
                Icons.security_rounded,
                'Permissions',
                () => _openPermissions(d),
              ),
              action(
                Icons.edit_outlined,
                'Edit designation',
                () => _openEdit(d, designations),
              ),
            ],
          ),
        );
      },
    );
  }

  /// Org chart (shared with the web page); updates live with the data.
  Widget _buildHierarchyBody(ColorScheme colorScheme) {
    return Padding(
      // Bottom room so the "New Designation" button never covers the chart's
      // zoom controls.
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 88),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildSearchField(colorScheme),
          const SizedBox(height: 12),
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: colorScheme.outline.withValues(alpha: 0.8),
                ),
              ),
              child: StreamBuilder<Map<String, dynamic>>(
                stream: _designationsStream,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting &&
                      !snapshot.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final data = snapshot.data;
                  final designations =
                      (data?['designations'] as List<DesignationData>?) ??
                      const <DesignationData>[];
                  final counts =
                      (data?['counts'] as Map<String, int>?) ??
                      const <String, int>{};
                  return DesignationHierarchyView(
                    designations: designations,
                    counts: counts,
                    searchQuery: _searchQuery,
                    selectedId: _hierarchySelectedId,
                    onSelect: (d) {
                      setState(() => _hierarchySelectedId = d.id);
                      _showDesignationActions(
                        d,
                        designations,
                        counts[d.id] ?? 0,
                      );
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

  void _openPermissions(DesignationData d) {
    FocusManager.instance.primaryFocus?.unfocus();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => DsgPermissionsPhone(
        designationId: d.id,
        designationName: d.designationName,
        fetchPermissions: (employeeId, designationId) {
          if (designationId == null) {
            return Stream.value(const <Permission>[]);
          }
          final query =
              AppDatabase.instance.select(AppDatabase.instance.permissions)
                ..where(
                  (t) => Expression.and([
                    t.dsgId.equals(designationId),
                    Expression.or([
                      t.rowDeleted.equals(false),
                      t.rowDeleted.isNull(),
                    ]),
                  ]),
                )
                ..orderBy([
                  (t) => OrderingTerm.desc(t.updatedAt),
                  (t) => OrderingTerm.desc(t.createdAt),
                ]);
          return query.watch();
        },
        triggerSync: (ops) async {
          await LocalToCloud.syncData(ops: ops);
        },
        resolveFirmId: () => Globals.firmDetails?.id,
      ),
    );
  }

  void _openEmployees(DesignationData d) {
    FocusManager.instance.primaryFocus?.unfocus();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => EmployeeBottomSheet(designationId: d.id),
    );
  }

  void _openEdit(DesignationData d, List<DesignationData> designations) {
    if (!Globals.checkInternetWithToast()) return;
    FocusManager.instance.primaryFocus?.unfocus();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      builder: (context) => Center(
        child: AddOrEditDesignation(
          edit: true,
          designation: d,
          initialDesignations: designations,
          onCreated: () {
            setState(() {});
          },
        ),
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
            'Designations',
            style: textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurface,
            ),
          ),
        ),
      ),
      body: GestureDetector(
        onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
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
                        // Search Bar
                        _buildSearchField(colorScheme),
                        const SizedBox(height: 24),

                        // Cards
                        StreamBuilder<Map<String, dynamic>>(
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

                              // A designation with several parents is listed once,
                              // under the first parent reached.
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
                              // Anything left (only possible with a loop) still shows.
                              sorted.addAll(
                                list.where((d) => !placed.contains(d.id)),
                              );

                              return sorted;
                            }

                            final sortedList = sortHierarchically(filteredList);

                            if (sortedList.isEmpty) {
                              return Center(
                                child: Padding(
                                  padding: const EdgeInsets.only(top: 40),
                                  child: Text(
                                    _searchQuery.isEmpty
                                        ? 'No designations found'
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

                                return DesignationCard(
                                  name: d.designationName ?? '',
                                  reportsTo: reportsToName,
                                  employeeCount: counts[d.id] ?? 0,
                                  isLoading: _deletingId == d.id,
                                  onPermissionsTap: () => _openPermissions(d),
                                  onEmployeesTap: () => _openEmployees(d),
                                  onEditTap: () => _openEdit(d, designations),
                                  onDeleteTap: () async {
                                    if (!Globals.checkInternetWithToast()) {
                                      return;
                                    }
                                    FocusManager.instance.primaryFocus
                                        ?.unfocus();
                                    final employeeCount = counts[d.id] ?? 0;
                                    final hasSubordinates = designations.any(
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
                                          setState(() => _deletingId = d.id);
                                          try {
                                            final db = AppDatabase.instance;
                                            // Find associated permissions to delete as well
                                            final permissions =
                                                await (db.select(
                                                      db.permissions,
                                                    )..where(
                                                      (t) =>
                                                          t.dsgId.equals(d.id),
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

                                            for (final perm in permissions) {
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
      floatingActionButton: MediaQuery.of(context).viewInsets.bottom > 0
          ? null
          : FloatingActionButton.extended(
              onPressed: () {
                if (!Globals.checkInternetWithToast()) return;
                FocusManager.instance.primaryFocus?.unfocus();
                showModalBottomSheet(
                  context: context,
                  isScrollControlled: true,
                  useSafeArea: true,
                  isDismissible: false,
                  enableDrag: false,
                  backgroundColor: Colors.transparent,
                  builder: (context) => Center(
                    child: AddOrEditDesignation(
                      onCreated: () {
                        setState(() {});
                      },
                    ),
                  ),
                );
              },
              backgroundColor: colorScheme.primary,
              foregroundColor: colorScheme.onPrimary,
              icon: const Icon(Icons.add),
              label: const Text('New Designation'),
            ),
    );
  }
}

class DesignationCard extends StatelessWidget {
  final String name;
  final String reportsTo;
  final int employeeCount;
  final bool isLoading;
  final VoidCallback onPermissionsTap;
  final VoidCallback onEmployeesTap;
  final VoidCallback onEditTap;
  final VoidCallback onDeleteTap;

  const DesignationCard({
    super.key,
    required this.name,
    required this.reportsTo,
    required this.employeeCount,
    this.isLoading = false,
    required this.onPermissionsTap,
    required this.onEmployeesTap,
    required this.onEditTap,
    required this.onDeleteTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: colorScheme.outline.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.8)),
      ),
      child: InkWell(
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(16),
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
                        const SizedBox(height: 4),
                        Text(
                          'Reports to: $reportsTo',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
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
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                  const SizedBox(width: 8),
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
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: TextButton.icon(
                      onPressed: onPermissionsTap,
                      icon: const Icon(Icons.security_rounded, size: 18),
                      label: const Text('Permissions'),
                      style: TextButton.styleFrom(
                        foregroundColor: colorScheme.primary,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        backgroundColor: colorScheme.primaryContainer
                            .withValues(alpha: 0.2),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: BorderSide(
                            color: colorScheme.primary.withValues(alpha: 0.8),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextButton.icon(
                      onPressed: onEmployeesTap,
                      icon: const Icon(Icons.people_alt_rounded, size: 18),
                      label: Text('$employeeCount Employees'),
                      style: TextButton.styleFrom(
                        foregroundColor: colorScheme.tertiary,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        backgroundColor: colorScheme.tertiaryContainer
                            .withValues(alpha: 0.2),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: BorderSide(
                            color: colorScheme.tertiary.withValues(alpha: 0.8),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
