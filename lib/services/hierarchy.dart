import 'dart:convert';

import '../database/database.dart';

/// Multi-parent hierarchy helpers.
///
/// Two graphs share these helpers:
///   * designations — `designation.reports_to` (uuid[] on the server, a JSON
///     list in Drift): a designation reports to one or more designations.
///   * employees — `users.assigned_to` (uuid[] / JSON list): an employee
///     reports to one or more employees.
///
/// Every walk is cycle-safe (visited sets), even though the server rejects
/// loops, because local data can briefly be out of step.

/// Decodes a parent-id list stored in Drift. Accepts a JSON list, an empty
/// value, or a bare id (a row written before the multi-parent change).
List<String> decodeIdList(String? raw) {
  final s = raw?.trim();
  if (s == null || s.isEmpty) return const [];
  if (s.startsWith('[')) {
    try {
      final decoded = jsonDecode(s);
      if (decoded is List) {
        return [
          for (final e in decoded)
            if (e is String && e.isNotEmpty) e,
        ];
      }
    } catch (_) {}
    return const [];
  }
  return [s];
}

/// Encodes ids for Drift storage (order kept, duplicates removed).
String encodeIdList(Iterable<String> ids) => jsonEncode(uniqueIds(ids));

/// Normalises a value coming from the server (List) or Drift (JSON string)
/// into the Drift JSON form.
String idListToDrift(dynamic v) {
  if (v == null) return '[]';
  if (v is List) return encodeIdList(v.whereType<String>());
  if (v is String) return encodeIdList(decodeIdList(v));
  return '[]';
}

/// [ids] without empties and duplicates, first occurrence kept.
List<String> uniqueIds(Iterable<String> ids) {
  final seen = <String>{};
  return [
    for (final id in ids)
      if (id.isNotEmpty && seen.add(id)) id,
  ];
}

extension DesignationParents on DesignationData {
  /// The designations this one reports to.
  List<String> get parentIds => decodeIdList(reportsToIds);
}

extension UserManagers on AppUser {
  /// The employees this employee reports to.
  List<String> get managerIdList => decodeIdList(managerIds);
}

/// A parent graph: node id → its parent ids.
class ParentGraph {
  ParentGraph(Map<String, List<String>> parents)
    : _parents = parents,
      _children = _invert(parents);

  factory ParentGraph.ofDesignations(Iterable<DesignationData> list) =>
      ParentGraph({
        for (final d in list)
          if (!d.rowDeleted) d.id: d.parentIds,
      });

  factory ParentGraph.ofUsers(Iterable<AppUser> list) => ParentGraph({
    for (final u in list)
      if (!u.rowDeleted) u.id: u.managerIdList,
  });

  final Map<String, List<String>> _parents;
  final Map<String, List<String>> _children;

  static Map<String, List<String>> _invert(Map<String, List<String>> parents) {
    final children = <String, List<String>>{};
    parents.forEach((child, ps) {
      for (final p in ps) {
        children.putIfAbsent(p, () => []).add(child);
      }
    });
    return children;
  }

  List<String> parentsOf(String id) => _parents[id] ?? const [];
  List<String> childrenOf(String id) => _children[id] ?? const [];

  /// Everyone above [id], through every parent, any number of levels.
  Set<String> ancestorsOf(String id) => _walk(id, parentsOf);

  /// Everyone below [id], through every child, any number of levels.
  Set<String> descendantsOf(String id) => _walk(id, childrenOf);

  /// Ancestors of a set of starting parents (the parents themselves included).
  Set<String> ancestorsOfAll(Iterable<String> starts) {
    final out = <String>{};
    for (final s in starts) {
      if (out.add(s)) out.addAll(ancestorsOf(s));
    }
    return out;
  }

  static Set<String> _walk(String start, List<String> Function(String) next) {
    final seen = <String>{};
    final queue = <String>[...next(start)];
    while (queue.isNotEmpty) {
      final cur = queue.removeLast();
      if (cur == start || !seen.add(cur)) continue;
      queue.addAll(next(cur));
    }
    return seen;
  }
}

/// One change to another node's parent list, made while saving [nodeId]
/// with "who reports to this" ticked/unticked.
class ReparentChange {
  ReparentChange(this.id, this.parents);
  final String id;
  final List<String> parents;
}

/// Computes how the nodes reporting to [nodeId] change when the user saves
/// [nodeId] with parents [newParents] and with [newChildren] ticked as
/// "reports to this" (previously [oldChildren]).
///
/// * A newly ticked child gets [nodeId] as a parent, and loses any parent
///   that is now above it through [nodeId] (e.g. inserting a Manager under
///   Admin moves the ticked people from Admin to Manager instead of leaving
///   them under both).
/// * An unticked child loses [nodeId]; if that leaves it with no parent it
///   moves up to [newParents], so nobody is left outside the tree.
List<ReparentChange> computeChildChanges({
  required String nodeId,
  required List<String> newParents,
  required Set<String> oldChildren,
  required Set<String> newChildren,
  required ParentGraph graph,
}) {
  // Everything above nodeId once it is saved with newParents.
  final above = graph.ancestorsOfAll(newParents);
  final changes = <ReparentChange>[];

  for (final c in newChildren.difference(oldChildren)) {
    final kept = graph
        .parentsOf(c)
        .where((p) => p != nodeId && !above.contains(p))
        .toList();
    changes.add(ReparentChange(c, uniqueIds([...kept, nodeId])));
  }
  for (final c in oldChildren.difference(newChildren)) {
    var rest = graph.parentsOf(c).where((p) => p != nodeId).toList();
    if (rest.isEmpty) rest = List.of(newParents);
    changes.add(ReparentChange(c, uniqueIds(rest)));
  }
  return changes;
}

/// Picker label: "[name]  (Manager A, Manager B)". Parents whose name is
/// unknown (removed rows) are left out; with none left, just [name].
String labelWithParents(String name, Iterable<String?> parentNames) {
  final names = [
    for (final n in parentNames)
      if (n != null && n.trim().isNotEmpty) n.trim(),
  ];
  return names.isEmpty ? name : '$name  (${names.join(', ')})';
}

/// "Reports to A, B" for a picker row's second line, or null with no parents.
String? reportsToLine(Iterable<String?> parentNames) {
  final names = [
    for (final n in parentNames)
      if (n != null && n.trim().isNotEmpty) n.trim(),
  ];
  return names.isEmpty ? null : 'Reports to ${names.join(', ')}';
}
