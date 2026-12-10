import 'dart:convert';
import '../../database/database.dart';
import '../../services/globals.dart';
import 'user_permission.dart' show getApproversForTab;
import 'package:avdok/services/hierarchy.dart';

/// Resolves the list of user IDs who should receive notifications for a
/// registration or action request that needs approval for a specific tab.
///
/// Logic:
/// 1. For loans ('loan'): checks each employee in the firm for `managesApproval`
///    toggle on under People > Loan, excluding the sender/applicant.
/// 2. For other tabs: all Admins in the current firm plus parent employees in the
///    hierarchy (via `assigned_to`) who have `managesApproval` permission.
Future<List<String>> getApprovalRecipients(String tabId) async {
  if (tabId == 'loan') {
    return getApproversForTab(
      tabId: 'loan',
      excludeUserId: Globals.userDetails?.id,
      excludeAuthUserId: Globals.userDetails?.userId,
    );
  }

  final db = AppDatabase.instance;
  final currentUserId = Globals.userDetails?.id;
  final currentFirmId = Globals.userDetails?.firmId;

  if (currentUserId == null || currentFirmId == null) return [];

  // 1. Fetch all users in the current firm to build the hierarchy and find admins.
  final allFirmUsers =
      await (db.select(db.appUsers)
            ..where((t) => t.firmId.equals(currentFirmId))
            ..where((t) => t.rowDeleted.equals(false)))
          .get();

  final Set<String> recipientIds = {};

  // 2. Identify all Admins.
  for (final user in allFirmUsers) {
    bool isAdmin =
        user.admin == true ||
        user.adminAdvocate == true ||
        user.designationId == null; // owner/super-admin
    if (isAdmin) {
      recipientIds.add(user.id);
    }
  }

  // 3. Resolve parent hierarchy and check their permissions.
  final allPermissions =
      await (db.select(db.permissions)
            ..where((t) => t.firmId.equals(currentFirmId))
            ..where((t) => t.rowDeleted.equals(false)))
          .get();

  // Helper map for quick lookup: userId -> User
  final userMap = {for (var u in allFirmUsers) u.id: u};

  // Helper maps for quick lookup: designationId/userId -> Permission
  final dsgPermMap = <String, List<Permission>>{};
  final empPermMap = <String, List<Permission>>{};

  for (final p in allPermissions) {
    if (p.empId != null && p.empId!.isNotEmpty) {
      empPermMap.putIfAbsent(p.empId!, () => []).add(p);
    } else if (p.dsgId != null) {
      dsgPermMap.putIfAbsent(p.dsgId!, () => []).add(p);
    }
  }

  bool hasManagementPermission(AppUser user) {
    // Admins already added.
    if (recipientIds.contains(user.id)) return true;

    // Check employee-specific permission first.
    final empPerms = empPermMap[user.id];
    if (empPerms != null && empPerms.isNotEmpty) {
      empPerms.sort(
        (a, b) =>
            (b.updatedAt ?? b.createdAt).compareTo(a.updatedAt ?? a.createdAt),
      );
      if (_checkManagesTab(empPerms.first.managesApproval, tabId)) return true;
    }

    // Fallback to designation-wide permission.
    if (user.designationId != null) {
      final dsgPerms = dsgPermMap[user.designationId!];
      if (dsgPerms != null && dsgPerms.isNotEmpty) {
        dsgPerms.sort(
          (a, b) => (b.updatedAt ?? b.createdAt).compareTo(
            a.updatedAt ?? a.createdAt,
          ),
        );
        if (_checkManagesTab(dsgPerms.first.managesApproval, tabId)) {
          return true;
        }
      }
    }

    return false;
  }

  // Traverse upwards from current user, through every manager.
  final visitedParents = <String>{currentUserId};
  final parentQueue = [...?userMap[currentUserId]?.managerIdList];
  while (parentQueue.isNotEmpty) {
    final parentId = parentQueue.removeLast();
    final parent = userMap[parentId];
    if (parent == null || !visitedParents.add(parentId)) continue;
    if (hasManagementPermission(parent)) {
      recipientIds.add(parent.id);
    }
    parentQueue.addAll(parent.managerIdList);
  }

  // Remove current user if present.
  recipientIds.remove(currentUserId);

  // Return the Supabase Auth user_id instead of internal employee id
  return recipientIds
      .map((id) => userMap[id]?.userId)
      .where((userId) => userId != null && userId.isNotEmpty)
      .cast<String>()
      .toList();
}

bool _checkManagesTab(String jsonArray, String tabId) {
  if (jsonArray.isEmpty || jsonArray == '[]') return false;
  try {
    final decoded = jsonDecode(jsonArray);
    return decoded is List && decoded.contains(tabId);
  } catch (_) {
    return false;
  }
}
