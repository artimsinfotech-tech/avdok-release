import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:avdok/Global/Constants/permission_keys.dart';
import 'dart:async';
import 'package:uuid/uuid.dart';

import '../../Constants/tab_bar_values.dart';
import '../../../database/local_to_cloud.dart';
import '../../../database/database.dart';

import 'permission_detail_block.dart';

typedef PermissionRowsFetcher =
    Stream<List<Permission>> Function(
      String? employeeId,
      String? designationId,
    );
typedef PermissionSyncTrigger = Future<void> Function(List<SyncOp> ops);
typedef FirmIdResolver = String? Function();

// ─── Permission field keys ────────────────────────────────────────────────────
// Each key maps to one of the 8 text[] columns in the Permissions table.
// The column stores a list of tab IDs for which that permission is active.
// These are now defined in permission_keys.dart
// const _kManagesApproval = 'manages_approval';
// const _kView = 'can_view';
// const _kCreate = 'can_create';
// const _kCreateApproval = 'create_needs_approval';
// const _kUpdate = 'can_update';
// const _kUpdateApproval = 'update_needs_approval';
// const _kDelete = 'can_delete';
// const _kDeleteApproval = 'delete_needs_approval';

class PermissionsList extends StatefulWidget {
  final String? employeeId;
  final String? designationId;
  final String? entityName; // NEW: For human-readable logging
  final PermissionRowsFetcher? fetchPermissions;
  final PermissionSyncTrigger? triggerSync;
  final FirmIdResolver? resolveFirmId;

  /// Initial values used when editing permissions before an entity exists.
  /// When provided, changes are kept in memory and no sync is triggered.
  final Map<String, List<String>>? initialPermissions;
  final ValueChanged<Map<String, List<String>>>? onPermissionsChanged;

  const PermissionsList({
    super.key,
    this.employeeId,
    required this.designationId,
    this.entityName,
    required this.fetchPermissions,
    required this.triggerSync,
    required this.resolveFirmId,
  }) : initialPermissions = null,
       onPermissionsChanged = null;

  const PermissionsList.draft({
    super.key,
    required Map<String, List<String>> permissions,
    required ValueChanged<Map<String, List<String>>> onChanged,
  }) : employeeId = null,
       designationId = null,
       entityName = null,
       fetchPermissions = null,
       triggerSync = null,
       resolveFirmId = null,
       initialPermissions = permissions,
       onPermissionsChanged = onChanged;

  @override
  State<PermissionsList> createState() => _PermissionsListState();
}

class _PermissionsListState extends State<PermissionsList> {
  /// In-memory overrides: key → list of tab IDs that have that permission.
  /// Only stores keys that the user has explicitly changed this session.
  final Map<String, List<String>> _pendingState = {};

  /// The resolved DB state: key → list of tab IDs (parsed from the best row).
  final Map<String, List<String>> _dbState = {};

  final Map<String, bool> _expansionState = {};
  final Uuid _uuid = const Uuid();

  /// The single best Permission row for the current dsg/emp context.
  Permission? _bestPermission;
  String? _lastDesignationId;
  late Stream<List<Permission>> _permissionsStream;

  bool get _isDraft => widget.initialPermissions != null;

  // ─── Helpers ──────────────────────────────────────────────────────────────

  /// Parse a JSON-encoded array string into a list of tab IDs.
  List<String> _parseArray(String? json) {
    if (json == null || json.isEmpty || json == '[]') return [];
    try {
      final decoded = jsonDecode(json);
      if (decoded is List) return decoded.whereType<String>().toList();
    } catch (_) {}
    return [];
  }

  /// Returns true if [tabId] is in the active list for [permKey].
  bool _getPermission(String tabId, String permKey) {
    final pending = _pendingState[permKey];
    if (pending != null) return pending.contains(tabId);
    return _dbState[permKey]?.contains(tabId) ?? false;
  }

  Map<String, List<String>> _effectivePermissions() {
    return {
      for (final key in PermissionKeys.all)
        key: List<String>.from(
          _pendingState[key] ?? _dbState[key] ?? const <String>[],
        ),
    };
  }

  /// Adds or removes [tabId] from the in-memory list for [permKey].
  void _setPermission(String tabId, String permKey, bool value) {
    setState(() {
      void updateKey(String key, bool val) {
        final current = List<String>.from(
          _pendingState[key] ?? _dbState[key] ?? [],
        );
        if (val) {
          if (!current.contains(tabId)) current.add(tabId);
        } else {
          current.remove(tabId);
        }
        _pendingState[key] = current;
      }

      // 1. Update the primary key toggled by the user.
      updateKey(permKey, value);

      // 2. Cascading logic for 'View'
      if (permKey == PermissionKeys.canView) {
        if (value) {
          // If View is turned ON: enable Create & Update (and their approval flags)
          updateKey(PermissionKeys.canCreate, true);
          updateKey(PermissionKeys.canUpdate, true);
          if (tabId != 'tasks') {
            updateKey(PermissionKeys.createNeedsApproval, true);
            updateKey(PermissionKeys.updateNeedsApproval, true);
          }
        } else {
          // If View is turned OFF: disable everything related to this tab
          updateKey(PermissionKeys.managesApproval, false);
          updateKey(PermissionKeys.canViewAll, false);
          updateKey(PermissionKeys.canCreate, false);
          updateKey(PermissionKeys.createNeedsApproval, false);
          updateKey(PermissionKeys.canUpdate, false);
          updateKey(PermissionKeys.updateNeedsApproval, false);
          updateKey(PermissionKeys.canDelete, false);
          updateKey(PermissionKeys.deleteNeedsApproval, false);
        }
      }
    });

    if (_isDraft) {
      widget.onPermissionsChanged?.call(_effectivePermissions());
    }
  }

  Future<void> _commitPermissions(String tabId) async {
    if (_isDraft) return;
    await _upsertPermission(tabId);
  }

  void _onExpansionChanged(String id, bool expanded) {
    setState(() => _expansionState[id] = expanded);
  }

  @override
  void initState() {
    super.initState();
    if (_isDraft) {
      _dbState.addAll({
        for (final entry in widget.initialPermissions!.entries)
          entry.key: List<String>.from(entry.value),
      });
      _permissionsStream = Stream.value(const <Permission>[]);
    } else {
      _permissionsStream = widget.fetchPermissions!(
        widget.employeeId,
        widget.designationId,
      );
    }
  }

  @override
  void didUpdateWidget(covariant PermissionsList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_isDraft &&
        (oldWidget.designationId != widget.designationId ||
            oldWidget.employeeId != widget.employeeId)) {
      _pendingState.clear();
      _dbState.clear();
      _bestPermission = null;
      _lastDesignationId = widget.designationId;
      _permissionsStream = widget.fetchPermissions!(
        widget.employeeId,
        widget.designationId,
      );
    }
  }

  // ─── Best-row resolution ──────────────────────────────────────────────────
  //
  // The new schema has ONE row per dsg/emp (no tab_id).
  // Resolution priority (same hierarchy as before, just no tab-specific level):
  //   Level 1: emp_id matches this employee (override row)
  //   Level 2: emp_id is null/empty (designation base row)

  Permission? _findBestPermission(List<Permission> rows) {
    final empId = widget.employeeId;

    if (empId != null) {
      final match = rows.where((r) => r.empId == empId).firstOrNull;
      if (match != null) return match;
    }

    // Designation base row (no emp_id)
    return rows.where((r) => r.empId == null || r.empId!.isEmpty).firstOrNull;
  }

  Map<String, List<String>> _rowToStateMap(Permission row) {
    return {
      PermissionKeys.managesApproval: _parseArray(row.managesApproval),
      PermissionKeys.canView: _parseArray(row.canView),
      PermissionKeys.canViewAll: _parseArray(row.canViewAll),
      PermissionKeys.canCreate: _parseArray(row.canCreate),
      PermissionKeys.createNeedsApproval: _parseArray(row.createNeedsApproval),
      PermissionKeys.canUpdate: _parseArray(row.canUpdate),
      PermissionKeys.updateNeedsApproval: _parseArray(row.updateNeedsApproval),
      PermissionKeys.canDelete: _parseArray(row.canDelete),
      PermissionKeys.deleteNeedsApproval: _parseArray(row.deleteNeedsApproval),
    };
  }

  // ─── Upsert ───────────────────────────────────────────────────────────────

  Future<void> _upsertPermission(String changedTabId) async {
    final designationId = widget.designationId;
    if (designationId == null) return;

    final existing = _bestPermission;

    // In employee view: if the existing row belongs to the designation (no
    // emp_id), we need to INSERT a new employee-specific override row.
    bool shouldInsert = existing == null;
    if (existing != null) {
      final isEmpOverride = existing.empId == widget.employeeId;
      if (!isEmpOverride) shouldInsert = true;
    }

    // Build the effective arrays by merging DB state with pending overrides.
    List<String> arr(String key) => _pendingState.containsKey(key)
        ? _pendingState[key]!
        : (_dbState[key] ?? []);

    final data = {
      'id': shouldInsert ? _uuid.v4() : existing!.id,
      'firm_id': existing?.firmId ?? widget.resolveFirmId!(),
      'dsg_id': widget.designationId,
      'emp_id': widget.employeeId,
      // No tab_id — arrays carry the tab info.
      'manages_approval': arr(PermissionKeys.managesApproval),
      'can_view': arr(PermissionKeys.canView),
      'can_view_all': arr(PermissionKeys.canViewAll),
      'can_create': arr(PermissionKeys.canCreate),
      'create_needs_approval': arr(PermissionKeys.createNeedsApproval),
      'can_update': arr(PermissionKeys.canUpdate),
      'update_needs_approval': arr(PermissionKeys.updateNeedsApproval),
      'can_delete': arr(PermissionKeys.canDelete),
      'delete_needs_approval': arr(PermissionKeys.deleteNeedsApproval),
      'row_deleted': false,
    };

    final entityTarget =
        widget.entityName ??
        (widget.employeeId != null ? 'Employee' : 'Designation');

    await widget.triggerSync!([
      SyncOp(
        tableName: 'permissions',
        data: data,
        type: shouldInsert ? SyncType.insert : SyncType.update,
        description: 'Updated permissions for $entityTarget',
      ),
    ]);
  }

  // ─── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final parents = tabBarValues
        .where((e) => !e.isSubTab && e.showInPermission)
        .toList();

    return StreamBuilder<List<Permission>>(
      stream: _permissionsStream,
      builder: (context, snapshot) {
        final rows = snapshot.data ?? const <Permission>[];

        if (!_isDraft) {
          // Reset pending state if the selection changed.
          if (_lastDesignationId != widget.designationId) {
            _pendingState.clear();
          }
          _lastDesignationId = widget.designationId;

          // Resolve the best row and refresh DB state.
          final sortedRows = List<Permission>.from(rows)
            ..sort((a, b) {
              final aEpoch =
                  (a.updatedAt ?? a.createdAt).millisecondsSinceEpoch;
              final bEpoch =
                  (b.updatedAt ?? b.createdAt).millisecondsSinceEpoch;
              return bEpoch.compareTo(aEpoch);
            });

          _bestPermission = _findBestPermission(sortedRows);
          _dbState
            ..clear()
            ..addAll(
              _bestPermission != null ? _rowToStateMap(_bestPermission!) : {},
            );
        }

        return ListView.builder(
          padding: EdgeInsets.zero,
          shrinkWrap: true,
          physics: const ClampingScrollPhysics(),
          itemCount: parents.length,
          itemBuilder: (context, index) {
            final parent = parents[index];
            final children = tabBarValues
                .where(
                  (e) =>
                      e.isSubTab &&
                      e.parentId == parent.id &&
                      e.showInPermission,
                )
                .toList();

            return Theme(
              data: theme.copyWith(dividerColor: Colors.transparent),
              child: Material(
                type: MaterialType.transparency,
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    onExpansionChanged: (expanded) =>
                        _onExpansionChanged(parent.id, expanded),
                    title: Text(
                      parent.name,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    iconColor: colorScheme.primary,
                    collapsedIconColor: colorScheme.onSurface.withValues(
                      alpha: 0.6,
                    ),
                    children: [
                      if (children.isEmpty)
                        Container(
                          margin: const EdgeInsets.only(left: 12),
                          decoration: BoxDecoration(
                            border: Border(
                              left: BorderSide(
                                color: colorScheme.outline.withValues(
                                  alpha: 0.5,
                                ),
                                width: 1.5,
                              ),
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.only(
                              left: 20,
                              bottom: 16,
                            ),
                            child: PermissionDetailBlock(
                              id: parent.id,
                              tabName: parent.name,
                              showView: true,
                              showExtraPermission: parent.showExtraPermission,
                              getPermission: _getPermission,
                              onPermissionChanged: _setPermission,
                              onCommitChanges: _commitPermissions,
                            ),
                          ),
                        )
                      else
                        Container(
                          margin: const EdgeInsets.only(left: 12),
                          decoration: BoxDecoration(
                            border: Border(
                              left: BorderSide(
                                color: colorScheme.outline.withValues(
                                  alpha: 0.5,
                                ),
                                width: 1.5,
                              ),
                            ),
                          ),
                          child: Column(
                            children: children.map((child) {
                              return Padding(
                                padding: const EdgeInsets.only(left: 20.0),
                                child: MouseRegion(
                                  cursor: SystemMouseCursors.click,
                                  child: ExpansionTile(
                                    tilePadding: EdgeInsets.zero,
                                    onExpansionChanged: (expanded) =>
                                        _onExpansionChanged(child.id, expanded),
                                    title: Text(
                                      child.name,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w500,
                                          ),
                                    ),
                                    iconColor: colorScheme.primary,
                                    collapsedIconColor: colorScheme.onSurface
                                        .withValues(alpha: 0.6),
                                    children: [
                                      Container(
                                        margin: const EdgeInsets.only(left: 12),
                                        decoration: BoxDecoration(
                                          border: Border(
                                            left: BorderSide(
                                              color: colorScheme.outline
                                                  .withValues(alpha: 0.5),
                                              width: 1.5,
                                            ),
                                          ),
                                        ),
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            left: 20,
                                            bottom: 16,
                                          ),
                                          child: PermissionDetailBlock(
                                            id: child.id,
                                            tabName: child.name,
                                            showView: true,
                                            showExtraPermission:
                                                child.showExtraPermission,
                                            getPermission: _getPermission,
                                            onPermissionChanged: _setPermission,
                                            onCommitChanges: _commitPermissions,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
