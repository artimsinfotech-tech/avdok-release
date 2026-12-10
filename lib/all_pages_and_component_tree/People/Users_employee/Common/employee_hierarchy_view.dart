import 'package:material_ui/material_ui.dart';

import '../../../../Global/Components/adaptive_profile_avatar.dart';
import '../../../../Global/Components/hierarchy_canvas.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../services/globals.dart';
import '../../../../services/hierarchy.dart';

/// Org chart of employees, shared by the web and phone Users / Employees
/// pages.
///
/// The firm's admins lead the top row (shown, not selectable: there are no
/// employee details for them here). A line is drawn only where someone
/// reports to someone; unassigned people stand alone. [statusFilter] picks
/// active or terminated employees; [searchQuery] fades non-matching people
/// instead of removing them, so the tree stays whole. Built from the same
/// live streams as the lists, so it updates instantly.
///
/// Long-press an employee and drop them on someone (an admin included) to
/// change who they report to: "Move under" replaces their managers, "Also
/// report to" adds one. The same rule as the Add Employee "Reports To"
/// picker applies (see [reassignBlockReason]).
class EmployeeHierarchyView extends StatelessWidget {
  const EmployeeHierarchyView({
    super.key,
    required this.employees,
    required this.allUsers,
    required this.designations,
    required this.statusFilter,
    required this.searchQuery,
    required this.selectedId,
    required this.onSelect,
    this.allowReassign = true,
  });

  /// Long-press drag-and-drop re-assigning.
  final bool allowReassign;

  final List<AppUser> employees;
  final List<AppUser> allUsers;
  final List<DesignationData> designations;

  /// 'Active' or 'Terminated'.
  final String statusFilter;

  /// Lower-case search text ('' = no search).
  final String searchQuery;
  final String? selectedId;
  final ValueChanged<AppUser> onSelect;

  /// Whether [u] matches [query] the way the employee lists filter.
  static bool matchesSearch(AppUser u, String query) =>
      query.isEmpty ||
      (u.name ?? '').toLowerCase().contains(query) ||
      (u.email ?? '').toLowerCase().contains(query);

  static String _name(AppUser u) => u.name ?? u.email ?? 'Unnamed';

  static bool _isAdmin(AppUser u) => u.admin == true || u.adminAdvocate == true;

  /// Why [user] may not report to [target], or null when allowed. Mirrors
  /// the manual "Reports To" picker: the manager must be active, and an
  /// admin or in a designation above the employee's; never someone below
  /// the employee (a loop).
  static String? reassignBlockReason({
    required AppUser user,
    required AppUser target,
    required ParentGraph userGraph,
    required ParentGraph designationGraph,
    required Map<String, DesignationData> designationsById,
  }) {
    final who = _name(user);
    final to = _name(target);
    if (user.id == target.id) return 'Cannot report to itself';
    if (_isAdmin(user)) return 'An admin does not report to anyone';
    if (target.terminated) return '$to is terminated';
    if (userGraph.descendantsOf(user.id).contains(target.id)) {
      return '$to is under $who, so $who cannot report to $to';
    }
    if (_isAdmin(target)) return null;
    final dsg = user.designationId;
    if (dsg == null) {
      return '$who has no designation yet, so can report only to an admin';
    }
    final targetDsg = target.designationId;
    if (targetDsg == null ||
        !designationGraph.ancestorsOf(dsg).contains(targetDsg)) {
      String dsgName(String? id) =>
          designationsById[id]?.designationName ?? 'no designation';
      return '$to (${dsgName(targetDsg)}) is not in a higher designation '
          'than $who (${dsgName(dsg)})';
    }
    return null;
  }

  Future<void> _reassign(
    BuildContext context,
    AppUser user,
    AppUser target,
    Map<String, AppUser> everyone,
  ) async {
    final current = user.managerIdList;
    if (current.length == 1 && current.first == target.id) {
      ToastService.show(
        '${_name(user)} already reports to ${_name(target)}',
        type: ToastType.error,
      );
      return;
    }
    final choice = await showReparentDialog(
      context,
      name: _name(user),
      targetName: _name(target),
      currentParentNames: [
        for (final id in current)
          if (everyone[id] case final m?) _name(m),
      ],
      allowAdd: current.isNotEmpty && !current.contains(target.id),
    );
    if (choice == null || !context.mounted) return;
    if (!Globals.checkInternetWithToast()) return;
    final managers = choice == ReparentChoice.move
        ? [target.id]
        : uniqueIds([...current, target.id]);
    await LocalToCloud.syncData(
      context: context,
      ops: [
        SyncOp(
          tableName: 'users',
          type: SyncType.update,
          data: {'id': user.id, 'assigned_to': managers},
          description: choice == ReparentChoice.move
              ? '${_name(user)} now reports to ${_name(target)}'
              : '${_name(user)} now also reports to ${_name(target)}',
        ),
      ],
      onPop: () => ToastService.show(
        choice == ReparentChoice.move
            ? '${_name(user)} now reports to ${_name(target)}'
            : '${_name(user)} now also reports to ${_name(target)}',
        type: ToastType.success,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    int byName(AppUser a, AppUser b) =>
        (a.name ?? '').toLowerCase().compareTo((b.name ?? '').toLowerCase());

    final admins =
        allUsers
            .where((u) => u.admin == true && !u.rowDeleted && !u.terminated)
            .toList()
          ..sort(byName);
    final adminIds = {for (final u in admins) u.id};
    final inStatus =
        employees
            .where(
              (u) =>
                  !adminIds.contains(u.id) &&
                  (statusFilter == 'Active' ? !u.terminated : u.terminated),
            )
            .toList()
          ..sort(byName);
    final byId = {
      for (final u in admins) u.id: u,
      for (final u in inStatus) u.id: u,
    };
    // Every firm user (filters ignored), so a loop through someone hidden by
    // the status filter is still caught.
    final graph = ParentGraph.ofUsers(allUsers);
    final designationGraph = ParentGraph.ofDesignations(designations);
    final designationsById = {for (final d in designations) d.id: d};
    final everyone = {for (final u in allUsers) u.id: u};
    final reportCounts = <String, int>{};
    for (final u in inStatus) {
      for (final m in u.managerIdList) {
        reportCounts[m] = (reportCounts[m] ?? 0) + 1;
      }
    }

    return HierarchyCanvas(
      nodes: [
        // Admins first, so they lead the top row.
        for (final u in admins)
          HierarchyNode(id: u.id, parentIds: const [], selectable: false),
        for (final u in inStatus)
          HierarchyNode(id: u.id, parentIds: u.managerIdList),
      ],
      selectedId: selectedId,
      dimmedIds: searchQuery.isEmpty
          ? const {}
          : {
              for (final u in inStatus)
                if (!matchesSearch(u, searchQuery)) u.id,
            },
      emptyText: 'No users / employees found',
      draggableIds: allowReassign ? {for (final u in inStatus) u.id} : const {},
      dropBlockReason: (dragged, target) {
        final user = everyone[dragged];
        final to = everyone[target];
        if (user == null || to == null) return 'Not found';
        return reassignBlockReason(
          user: user,
          target: to,
          userGraph: graph,
          designationGraph: designationGraph,
          designationsById: designationsById,
        );
      },
      onDropRefused: (reason) =>
          ToastService.show(reason, type: ToastType.error),
      onDrop: allowReassign
          ? (dragged, target) {
              final user = byId[dragged];
              final to = byId[target];
              if (user == null || to == null) return;
              _reassign(context, user, to, everyone);
            }
          : null,
      onSelect: (id) {
        final u = byId[id];
        if (u != null) onSelect(u);
      },
      nodeBuilder: (context, id, selected) {
        final u = byId[id]!;
        return HierarchyEmployeeNode(
          user: u,
          isAdmin: adminIds.contains(id),
          designationName: u.admin == true || u.adminAdvocate == true
              ? 'Admin'
              : designations
                    .where((d) => d.id == u.designationId)
                    .firstOrNull
                    ?.designationName,
          reports: reportCounts[id] ?? 0,
          selected: selected,
        );
      },
    );
  }
}

/// One employee box in the org chart.
class HierarchyEmployeeNode extends StatelessWidget {
  const HierarchyEmployeeNode({
    super.key,
    required this.user,
    this.isAdmin = false,
    required this.designationName,
    required this.reports,
    required this.selected,
  });

  final AppUser user;

  /// Firm admin at the top of the chart: tinted, with an Admin badge.
  final bool isAdmin;
  final String? designationName;
  final int reports;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: selected
            ? Color.alphaBlend(cs.primary.withValues(alpha: 0.08), cs.surface)
            : isAdmin
            ? Color.alphaBlend(cs.primary.withValues(alpha: 0.05), cs.surface)
            : cs.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: selected
              ? cs.primary
              : isAdmin
              ? cs.primary.withValues(alpha: 0.45)
              : cs.outline.withValues(alpha: 0.9),
          width: selected || isAdmin ? 2 : 1,
        ),
        boxShadow: [
          BoxShadow(
            color: selected
                ? cs.primary.withValues(alpha: 0.22)
                : Colors.black.withValues(alpha: 0.05),
            blurRadius: selected ? 18 : 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          AdaptiveProfileAvatar(
            imageUrl: user.userImage,
            name: user.name ?? user.email ?? '?',
            radius: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        user.name ?? user.email ?? 'Unnamed',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (isAdmin) ...[
                      const SizedBox(width: 6),
                      Icon(
                        Icons.workspace_premium_rounded,
                        size: 15,
                        color: cs.primary,
                      ),
                    ],
                  ],
                ),
                if (designationName != null && designationName!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      designationName!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.labelSmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (reports > 0)
            Tooltip(
              message: '$reports reporting',
              child: Container(
                margin: const EdgeInsets.only(left: 6),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.people_alt_rounded, size: 12, color: cs.primary),
                    const SizedBox(width: 3),
                    Text(
                      '$reports',
                      style: text.labelSmall?.copyWith(
                        color: cs.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
