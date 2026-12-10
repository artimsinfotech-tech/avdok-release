import 'package:material_ui/material_ui.dart';

import '../../../../Global/Components/hierarchy_canvas.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../services/globals.dart';
import '../../../../services/hierarchy.dart';

/// Org chart of the firm's designations, shared by the web and phone
/// Designation pages.
///
/// Global designations such as Admin always lead the top row (shown, not
/// selectable: they are shared by every firm). A line is drawn only where a
/// designation reports to another. [searchQuery] fades non-matching
/// designations. Built from the live designation stream, so it updates
/// instantly.
///
/// Long-press a designation and drop it on another (Admin included) to
/// change what it reports to: "Move under" replaces its parents, "Also
/// report to" adds one. The same rule as the designation form applies:
/// only the firm's own designations move, and never under one below them.
class DesignationHierarchyView extends StatelessWidget {
  const DesignationHierarchyView({
    super.key,
    required this.designations,
    required this.counts,
    required this.searchQuery,
    required this.selectedId,
    required this.onSelect,
    this.allowReassign = true,
  });

  /// Long-press drag-and-drop re-assigning.
  final bool allowReassign;

  final List<DesignationData> designations;

  /// Employees per designation id.
  final Map<String, int> counts;

  /// Lower-case search text ('' = no search).
  final String searchQuery;
  final String? selectedId;
  final ValueChanged<DesignationData> onSelect;

  Future<void> _reassign(
    BuildContext context,
    DesignationData d,
    DesignationData target,
    Map<String, DesignationData> byId,
  ) async {
    final name = d.designationName ?? '';
    final targetName = target.designationName ?? '';
    final current = d.parentIds;
    if (current.length == 1 && current.first == target.id) {
      ToastService.show(
        '$name already reports to $targetName',
        type: ToastType.error,
      );
      return;
    }
    final choice = await showReparentDialog(
      context,
      name: name,
      targetName: targetName,
      currentParentNames: [
        for (final id in current) ?byId[id]?.designationName,
      ],
      allowAdd: current.isNotEmpty && !current.contains(target.id),
      isDesignation: true,
    );
    if (choice == null || !context.mounted) return;
    if (!Globals.checkInternetWithToast()) return;
    final parents = choice == ReparentChoice.move
        ? [target.id]
        : uniqueIds([...current, target.id]);
    final message = choice == ReparentChoice.move
        ? '$name now reports to $targetName'
        : '$name now also reports to $targetName';
    await LocalToCloud.syncData(
      context: context,
      ops: [
        SyncOp(
          tableName: 'designation',
          type: SyncType.update,
          data: {'id': d.id, 'reports_to': parents},
          description: message,
        ),
      ],
      onPop: () => ToastService.show(message, type: ToastType.success),
    );
  }

  @override
  Widget build(BuildContext context) {
    int byName(DesignationData a, DesignationData b) =>
        (a.designationName ?? '').compareTo(b.designationName ?? '');

    final firmId = Globals.firmDetails?.id;
    final live = designations.where((d) => !d.rowDeleted).toList();
    final own = live.where((d) => d.firmId == firmId).toList()..sort(byName);
    final globals = live.where((d) => d.firmId != firmId).toList()
      ..sort(byName);
    final byId = {
      for (final d in [...globals, ...own]) d.id: d,
    };
    final globalIds = {for (final d in globals) d.id};
    final graph = ParentGraph.ofDesignations(live);

    return HierarchyCanvas(
      nodeSize: const Size(210, 68),
      nodes: [
        for (final d in globals)
          HierarchyNode(id: d.id, parentIds: d.parentIds, selectable: false),
        for (final d in own) HierarchyNode(id: d.id, parentIds: d.parentIds),
      ],
      selectedId: selectedId,
      dimmedIds: searchQuery.isEmpty
          ? const {}
          : {
              for (final d in own)
                if (!(d.designationName ?? '').toLowerCase().contains(
                  searchQuery,
                ))
                  d.id,
            },
      emptyText: 'No designations found',
      // Like the form's "Who reports to this": global ones (Admin) stay put.
      draggableIds: allowReassign
          ? {
              for (final d in own)
                if (!d.showToAll) d.id,
            }
          : const {},
      dropBlockReason: (dragged, target) {
        if (!graph.descendantsOf(dragged).contains(target)) return null;
        final name = byId[dragged]?.designationName ?? '';
        final to = byId[target]?.designationName ?? '';
        return '$to is under $name, so $name cannot report to $to';
      },
      onDropRefused: (reason) =>
          ToastService.show(reason, type: ToastType.error),
      onDrop: allowReassign
          ? (dragged, target) {
              final d = byId[dragged];
              final to = byId[target];
              if (d == null || to == null) return;
              _reassign(context, d, to, byId);
            }
          : null,
      onSelect: (id) {
        final d = byId[id];
        if (d != null) onSelect(d);
      },
      nodeBuilder: (context, id, selected) {
        final d = byId[id]!;
        return HierarchyDesignationNode(
          name: d.designationName ?? '',
          employeeCount: counts[id] ?? 0,
          isGlobal: globalIds.contains(id),
          selected: selected,
        );
      },
    );
  }
}

/// One designation box in the org chart.
class HierarchyDesignationNode extends StatelessWidget {
  const HierarchyDesignationNode({
    super.key,
    required this.name,
    required this.employeeCount,
    required this.isGlobal,
    required this.selected,
  });

  final String name;
  final int employeeCount;
  final bool isGlobal;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final accent = isGlobal ? cs.onSurfaceVariant : cs.primary;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: selected
            ? Color.alphaBlend(cs.primary.withValues(alpha: 0.08), cs.surface)
            : isGlobal
            ? Color.alphaBlend(cs.onSurface.withValues(alpha: 0.04), cs.surface)
            : cs.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: selected ? cs.primary : cs.outline.withValues(alpha: 0.9),
          width: selected ? 2 : 1,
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
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              isGlobal
                  ? Icons.workspace_premium_outlined
                  : Icons.assignment_ind_outlined,
              size: 18,
              color: accent,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  isGlobal
                      ? 'Top of the hierarchy'
                      : employeeCount == 1
                      ? '1 employee'
                      : '$employeeCount employees',
                  style: text.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
