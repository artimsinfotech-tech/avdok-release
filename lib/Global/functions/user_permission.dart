import 'dart:convert';
import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';
import '../../database/database.dart';
import '../../services/globals.dart';
import '../Constants/tab_bar_values.dart';

/// Checks if [tabId] is present in a JSON-encoded text array stored in Drift.
bool _arrayContains(String jsonArray, String tabId) {
  if (jsonArray.isEmpty || jsonArray == '[]') return false;
  try {
    final decoded = jsonDecode(jsonArray);
    if (decoded is List) return decoded.contains(tabId);
  } catch (_) {}
  return false;
}

Stream<Permission> watchUserPermission(String tabId) {
  final user = Globals.userDetails;
  final dsgId = user?.designationId;
  final empId = user?.userId;

  if (user == null) {
    return Stream.value(_buildAllFalsePermission(tabId));
  }

  // Administrators always have every action and approval permission, even if
  // their account also carries a designation-specific permission row.
  if (user.admin == true || user.adminAdvocate == true) {
    return Stream.value(_buildAllTruePermission(tabId));
  }

  // Find tab config.
  final tabConfig = tabBarValues.where((t) => t.id == tabId).firstOrNull;

  // If not a permissioned tab (e.g. Dashboard, Admin-only tabs):
  if (tabConfig != null && !tabConfig.showInPermission) {
    final bool isAdmin =
        user.admin == true || user.adminAdvocate == true || dsgId == null;
    if (tabId == 'dashboard' || isAdmin) {
      return Stream.value(_buildAllTruePermission(tabId));
    } else {
      return Stream.value(_buildAllFalsePermission(tabId));
    }
  }

  if (dsgId == null) {
    return Stream.value(_buildAllTruePermission(tabId));
  }

  final bool shouldCheckDefault = tabConfig?.considerDefaultPermission ?? true;

  final db = AppDatabase.instance;

  // Watch all permission rows for this designation (and optionally employee).
  return (db.select(db.permissions)
        ..where(
          (t) => Expression.and([
            t.dsgId.equals(dsgId),
            Expression.or([
              t.empId.isNull(),
              if (empId != null) t.empId.equals(empId),
            ]),
            Expression.or([t.rowDeleted.equals(false), t.rowDeleted.isNull()]),
          ]),
        )
        ..orderBy([
          (t) => OrderingTerm.desc(t.updatedAt),
          (t) => OrderingTerm.desc(t.createdAt),
        ]))
      .watch()
      .map((rows) {
        if (rows.isEmpty) return _buildAllFalsePermission(tabId);

        // Level 1: Employee-specific row
        Permission? sourceRow;
        if (empId != null) {
          sourceRow = rows.where((r) => r.empId == empId).firstOrNull;
        }

        // Level 2: Designation base row (fallback)
        // Only use designation row as fallback if considerDefaultPermission is true
        // OR if there's no employee row at all (first-time setup)
        if (sourceRow == null) {
          final hasEmployeeRow = rows.any((r) => r.empId == empId);
          if (!hasEmployeeRow || shouldCheckDefault) {
            sourceRow = rows
                .where((r) => r.empId == null || r.empId!.isEmpty)
                .firstOrNull;
          }
        }

        if (sourceRow == null) return _buildAllFalsePermission(tabId);

        // Resolve booleans: check if tabId is in each permission array.
        return _resolvePermissionForTab(sourceRow, tabId);
      });
}

/// Compatibility wrapper for one-off permission checks.
Future<Permission> userPermission(String tabId) =>
    watchUserPermission(tabId).first;

/// Returns a Stream of the set of all tab IDs the current user is permitted to view.
/// Used primarily for filtering the sidebar reactively.
Stream<Set<String>> watchVisibleTabIds() {
  final user = Globals.userDetails;
  if (user == null) return Stream.value({});

  // Admins/Owners typically see everything.
  if (user.admin == true || user.adminAdvocate == true) {
    return Stream.value(tabBarValues.map((t) => t.id).toSet());
  }

  final dsgId = user.designationId;
  final empId = user.userId;

  if (dsgId == null) {
    return Stream.value(
      tabBarValues.where((t) => !t.showInPermission).map((t) => t.id).toSet(),
    );
  }

  final db = AppDatabase.instance;
  return (db.select(db.permissions)
        ..where(
          (t) => Expression.and([
            t.dsgId.equals(dsgId),
            Expression.or([
              t.empId.isNull(),
              if (empId != null) t.empId.equals(empId),
            ]),
            Expression.or([t.rowDeleted.equals(false), t.rowDeleted.isNull()]),
          ]),
        )
        ..orderBy([
          (t) => OrderingTerm.desc(t.updatedAt),
          (t) => OrderingTerm.desc(t.createdAt),
        ]))
      .watch()
      .map((rows) {
        if (rows.isEmpty) {
          if (user.admin == true || user.adminAdvocate == true) {
            return tabBarValues.map((t) => t.id).toSet();
          }
          return tabBarValues
              .where((t) => !t.showInPermission)
              .map((t) => t.id)
              .toSet();
        }

        final empRow = empId != null
            ? rows.where((r) => r.empId == empId).firstOrNull
            : null;
        final dsgRow = rows
            .where((r) => r.empId == null || r.empId!.isEmpty)
            .firstOrNull;

        final Set<String> visibleIds = {};
        for (final tab in tabBarValues) {
          if (!tab.showInPermission) {
            final isAdmin = user.admin == true || user.adminAdvocate == true;
            if (tab.id == 'dashboard' || isAdmin) {
              visibleIds.add(tab.id);
            }
            continue;
          }

          Permission? source;
          if (empRow != null) {
            source = empRow;
          } else if (dsgRow != null) {
            // Only use designation row as fallback if considerDefaultPermission is true
            // OR if there's no employee row at all (first-time setup)
            if (tab.considerDefaultPermission || empRow == null) {
              source = dsgRow;
            }
          }

          if (source != null) {
            if (_arrayContains(source.canView, tab.id) ||
                _arrayContains(source.managesApproval, tab.id)) {
              visibleIds.add(tab.id);
              if (tab.isSubTab && tab.parentId.isNotEmpty) {
                visibleIds.add(tab.parentId);
              }
            }
          }
        }
        return visibleIds;
      });
}

/// Returns a Stream of the set of all tab IDs the current user is permitted to manage approvals for.
Stream<Set<String>> watchManagesApprovalIds() {
  final user = Globals.userDetails;
  if (user == null) return Stream.value({});

  // Admins typically manage everything.
  if (user.admin == true || user.adminAdvocate == true) {
    return Stream.value(tabBarValues.map((t) => t.id).toSet());
  }

  final dsgId = user.designationId;
  final empId = user.userId;

  if (dsgId == null) {
    return Stream.value({});
  }

  final db = AppDatabase.instance;
  return (db.select(db.permissions)
        ..where(
          (t) => Expression.and([
            t.dsgId.equals(dsgId),
            Expression.or([
              t.empId.isNull(),
              if (empId != null) t.empId.equals(empId),
            ]),
            Expression.or([t.rowDeleted.equals(false), t.rowDeleted.isNull()]),
          ]),
        )
        ..orderBy([
          (t) => OrderingTerm.desc(t.updatedAt),
          (t) => OrderingTerm.desc(t.createdAt),
        ]))
      .watch()
      .map((rows) {
        if (rows.isEmpty) {
          if (user.admin == true || user.adminAdvocate == true) {
            return tabBarValues.map((t) => t.id).toSet();
          }
          return {};
        }

        final empRow = empId != null
            ? rows.where((r) => r.empId == empId).firstOrNull
            : null;
        final dsgRow = rows
            .where((r) => r.empId == null || r.empId!.isEmpty)
            .firstOrNull;

        final Set<String> managesIds = {};
        for (final tab in tabBarValues) {
          Permission? source;
          if (empRow != null) {
            source = empRow;
          } else if (dsgRow != null) {
            // Only use designation row as fallback if considerDefaultPermission is true
            // OR if there's no employee row at all (first-time setup)
            if (tab.considerDefaultPermission || empRow == null) {
              source = dsgRow;
            }
          }

          if (source != null) {
            if (_arrayContains(source.managesApproval, tab.id)) {
              managesIds.add(tab.id);
            }
          }
        }
        return managesIds;
      });
}

/// Returns a Stream of the current user's effective permission row.
/// This emits only when THIS SPECIFIC USER's permissions change,
/// not when other employees' permissions change.
Stream<Permission?> watchCurrentUserEffectivePermission() {
  final user = Globals.userDetails;
  if (user == null) return Stream.value(null);

  final dsgId = user.designationId;
  final empId = user.userId;

  // Admins don't have permission rows (they have all permissions)
  if (dsgId == null) {
    return Stream.value(null);
  }

  final db = AppDatabase.instance;

  // Watch all permission rows for this designation
  return (db.select(db.permissions)
        ..where(
          (t) => Expression.and([
            t.dsgId.equals(dsgId),
            Expression.or([
              t.empId.isNull(),
              if (empId != null) t.empId.equals(empId),
            ]),
            Expression.or([t.rowDeleted.equals(false), t.rowDeleted.isNull()]),
          ]),
        )
        ..orderBy([
          (t) => OrderingTerm.desc(t.updatedAt),
          (t) => OrderingTerm.desc(t.createdAt),
        ]))
      .watch()
      .map((rows) {
        if (rows.isEmpty) return null;

        // Priority 1: Employee-specific row
        if (empId != null) {
          final empRow = rows.where((r) => r.empId == empId).firstOrNull;
          if (empRow != null) return empRow;
        }

        // Priority 2: Designation base row
        final dsgRow = rows
            .where((r) => r.empId == null || r.empId!.isEmpty)
            .firstOrNull;

        return dsgRow;
      });
}

/// Returns a Stream of a snapshot of tab IDs where the user has
/// can_create / can_update / can_delete rights.
/// Used to detect mid-session revocation of action permissions.
Stream<({Set<String> create, Set<String> update, Set<String> delete})>
watchActionPermissions() {
  final user = Globals.userDetails;
  if (user == null) {
    return Stream.value((create: {}, update: {}, delete: {}));
  }

  // Admins have all rights.
  if (user.admin == true || user.adminAdvocate == true) {
    final all = tabBarValues.map((t) => t.id).toSet();
    return Stream.value((create: all, update: all, delete: all));
  }

  final dsgId = user.designationId;
  final empId = user.userId;

  if (dsgId == null) {
    return Stream.value((create: {}, update: {}, delete: {}));
  }

  final db = AppDatabase.instance;
  return (db.select(db.permissions)
        ..where(
          (t) => Expression.and([
            t.dsgId.equals(dsgId),
            Expression.or([
              t.empId.isNull(),
              if (empId != null) t.empId.equals(empId),
            ]),
            Expression.or([t.rowDeleted.equals(false), t.rowDeleted.isNull()]),
          ]),
        )
        ..orderBy([
          (t) => OrderingTerm.desc(t.updatedAt),
          (t) => OrderingTerm.desc(t.createdAt),
        ]))
      .watch()
      .map((rows) {
        if (rows.isEmpty) {
          return (create: <String>{}, update: <String>{}, delete: <String>{});
        }

        final empRow = empId != null
            ? rows.where((r) => r.empId == empId).firstOrNull
            : null;
        final dsgRow = rows
            .where((r) => r.empId == null || r.empId!.isEmpty)
            .firstOrNull;

        final Set<String> createIds = {};
        final Set<String> updateIds = {};
        final Set<String> deleteIds = {};

        for (final tab in tabBarValues) {
          if (!tab.showInPermission) continue;

          Permission? source;
          if (empRow != null) {
            source = empRow;
          } else if (dsgRow != null) {
            // Only use designation row as fallback if considerDefaultPermission is true
            // OR if there's no employee row at all (first-time setup)
            if (tab.considerDefaultPermission || empRow == null) {
              source = dsgRow;
            }
          }

          if (source != null) {
            if (_arrayContains(source.canCreate, tab.id)) {
              createIds.add(tab.id);
            }
            if (_arrayContains(source.canUpdate, tab.id)) {
              updateIds.add(tab.id);
            }
            if (_arrayContains(source.canDelete, tab.id)) {
              deleteIds.add(tab.id);
            }
          }
        }

        return (create: createIds, update: updateIds, delete: deleteIds);
      });
}

/// Compatibility wrapper for watching visible tab IDs (renamed).

/// Builds a synthetic [Permission] with all boolean-like fields resolved
/// as either containing [tabId] (true) or not (false) by checking the arrays.
Permission _resolvePermissionForTab(Permission row, String tabId) {
  bool check(String jsonArray) => _arrayContains(jsonArray, tabId);

  return Permission(
    id: row.id,
    createdAt: row.createdAt,
    updatedAt: row.updatedAt,
    firmId: row.firmId,
    dsgId: row.dsgId,
    empId: row.empId,
    rowDeleted: row.rowDeleted,
    // The text array fields are passed through (the raw JSON strings).
    // Callers that need the boolean for this specific tab use check().
    managesApproval: check(row.managesApproval) ? '["$tabId"]' : '[]',
    canView: check(row.canView) ? '["$tabId"]' : '[]',
    canViewAll: check(row.canViewAll) ? '["$tabId"]' : '[]',
    canCreate: check(row.canCreate) ? '["$tabId"]' : '[]',
    createNeedsApproval: check(row.createNeedsApproval) ? '["$tabId"]' : '[]',
    canUpdate: check(row.canUpdate) ? '["$tabId"]' : '[]',
    updateNeedsApproval: check(row.updateNeedsApproval) ? '["$tabId"]' : '[]',
    canDelete: check(row.canDelete) ? '["$tabId"]' : '[]',
    deleteNeedsApproval: check(row.deleteNeedsApproval) ? '["$tabId"]' : '[]',
  );
}

/// Helper to build a permission object where no tab IDs are present (all false).
Permission _buildAllFalsePermission(String tabId) {
  final now = DateTime.now();
  final user = Globals.userDetails;
  return Permission(
    id: const Uuid().v4(),
    createdAt: now,
    updatedAt: now,
    firmId: user?.firmId,
    dsgId: user?.designationId,
    empId: user?.userId,
    managesApproval: '[]',
    canView: '[]',
    canViewAll: '[]',
    canCreate: '[]',
    createNeedsApproval: '[]',
    canUpdate: '[]',
    updateNeedsApproval: '[]',
    canDelete: '[]',
    deleteNeedsApproval: '[]',
    rowDeleted: false,
  );
}

/// Helper to build a permission object where the tab ID is present in all arrays (all true).
Permission _buildAllTruePermission(String tabId) {
  final now = DateTime.now();
  final user = Globals.userDetails;
  final json = '["$tabId"]';
  return Permission(
    id: const Uuid().v4(),
    createdAt: now,
    updatedAt: now,
    firmId: user?.firmId,
    dsgId: user?.designationId,
    empId: user?.userId,
    managesApproval: json,
    canView: json,
    canViewAll: json,
    canCreate: json,
    createNeedsApproval: '[]', // Admins usually don't need approval
    canUpdate: json,
    updateNeedsApproval: '[]',
    canDelete: json,
    deleteNeedsApproval: '[]',
    rowDeleted: false,
  );
}

/// Convenience helpers for callers that need a quick boolean check from the
/// synthetic [Permission] returned by [userPermission].
extension PermissionTabCheck on Permission {
  bool get canViewTab => managesApproval.length > 2 || canView.length > 2;

  bool _has(String jsonArray) {
    if (jsonArray.isEmpty || jsonArray == '[]') return false;
    try {
      final d = jsonDecode(jsonArray);
      return d is List && d.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  bool get hasManagesApproval => _has(managesApproval);
  bool get hasCanView => _has(canView);
  bool get hasCanViewAll => _has(canViewAll);
  bool get hasCanCreate => _has(canCreate);
  bool get hasCreateNeedsApproval => _has(createNeedsApproval);
  bool get hasCanUpdate => _has(canUpdate);
  bool get hasUpdateNeedsApproval => _has(updateNeedsApproval);
  bool get hasCanDelete => _has(canDelete);
  bool get hasDeleteNeedsApproval => _has(deleteNeedsApproval);
}

/// Checks whether an arbitrary [user] has the `managesApproval` permission
/// toggled on for [tabId] (e.g. 'loan' for People > Loan).
///
/// Follows the same resolution rules as [watchUserPermission]:
/// 1. Administrators / Admin Advocates / users with no designation have full rights.
/// 2. If [tabId] is not in permissions, only admins have access.
/// 3. Level 1: Employee-specific permission row matching [user.userId] or [user.id].
/// 4. Level 2: Designation base row (fallback when [considerDefaultPermission] is true
///    or no employee override exists).
/// 5. Verifies if [tabId] is present in `managesApproval`.
bool checkUserManagesApprovalForTab({
  required AppUser user,
  required List<Permission> permissions,
  required String tabId,
}) {
  if (user.admin == true ||
      user.adminAdvocate == true ||
      user.designationId == null) {
    return true;
  }

  final tabConfig = tabBarValues.where((t) => t.id == tabId).firstOrNull;
  if (tabConfig != null && !tabConfig.showInPermission) {
    return false;
  }

  final dsgId = user.designationId!;
  final shouldCheckDefault = tabConfig?.considerDefaultPermission ?? true;
  final empAuthId = user.userId;
  final empInternalId = user.id;

  // Filter permission rows belonging to this designation and not deleted.
  final dsgRows = permissions
      .where((p) => p.dsgId == dsgId && p.rowDeleted == false)
      .toList();

  if (dsgRows.isEmpty) return false;

  // Level 1: Employee-specific row
  Permission? sourceRow;
  if (empAuthId != null && empAuthId.isNotEmpty) {
    sourceRow = dsgRows
        .where(
          (r) =>
              r.empId == empAuthId ||
              (empInternalId.isNotEmpty && r.empId == empInternalId),
        )
        .firstOrNull;
  }

  // Level 2: Designation base row (fallback)
  if (sourceRow == null) {
    final hasEmployeeRow =
        empAuthId != null &&
        dsgRows.any(
          (r) =>
              r.empId == empAuthId ||
              (empInternalId.isNotEmpty && r.empId == empInternalId),
        );
    if (!hasEmployeeRow || shouldCheckDefault) {
      sourceRow = dsgRows
          .where((r) => r.empId == null || r.empId!.isEmpty)
          .firstOrNull;
    }
  }

  if (sourceRow == null) return false;

  return _arrayContains(sourceRow.managesApproval, tabId);
}

/// Resolves all active employees in the firm who have `managesApproval` toggled on
/// for [tabId] (e.g. 'loan' under People > Loan), excluding the sender
/// ([excludeUserId] / [excludeAuthUserId], typically the employee submitting the application).
///
/// Returns a list of recipient Supabase Auth `user_id`s ready for notifications.
Future<List<String>> getApproversForTab({
  required String tabId,
  String? excludeUserId,
  String? excludeAuthUserId,
}) async {
  final currentFirmId = Globals.firmDetails?.id ?? Globals.userDetails?.firmId;
  if (currentFirmId == null) return [];

  final db = AppDatabase.instance;

  final allFirmUsers =
      await (db.select(db.appUsers)
            ..where((t) => t.firmId.equals(currentFirmId))
            ..where((t) => t.rowDeleted.equals(false)))
          .get();

  final allPermissions =
      await (db.select(db.permissions)
            ..where((t) => t.firmId.equals(currentFirmId))
            ..where(
              (t) => Expression.or([
                t.rowDeleted.equals(false),
                t.rowDeleted.isNull(),
              ]),
            ))
          .get();

  final Set<String> recipientAuthIds = {};

  for (final user in allFirmUsers) {
    // Only employees who can log in (isUser == true and non-empty userId)
    if (user.isUser != true) continue;
    final authId = user.userId;
    if (authId == null || authId.isEmpty) continue;

    // Exclude the user who is sending the application
    if (excludeUserId != null && user.id == excludeUserId) continue;
    if (excludeAuthUserId != null && authId == excludeAuthUserId) continue;

    if (checkUserManagesApprovalForTab(
      user: user,
      permissions: allPermissions,
      tabId: tabId,
    )) {
      recipientAuthIds.add(authId);
    }
  }

  return recipientAuthIds.toList();
}
