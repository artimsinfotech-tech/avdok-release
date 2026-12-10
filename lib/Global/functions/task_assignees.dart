import '../../database/database.dart';
import 'package:avdok/services/hierarchy.dart';

/// People the [currentUser] may assign a task to: everyone below them in the
/// `assigned_to` hierarchy (through any of an employee's managers) who can actually receive a task (has a login and is
/// not terminated).
///
/// [firmUsers] must be every non-deleted user of the firm, *including* people
/// without a login and terminated ones. They never appear in the result, but
/// they still connect the tree: a manager without a login must not hide the
/// employees who report to them.
///
/// Employees whose manager no longer exists (the manager row was removed) are
/// treated as reporting to the firm's admins, so they stay assignable instead
/// of silently dropping out of every list.
List<AppUser> resolveAssignableUsers({
  required List<AppUser> firmUsers,
  required AppUser currentUser,
}) {
  final existingIds = {for (final u in firmUsers) u.id};
  final reportsByManager = <String, List<AppUser>>{};
  for (final user in firmUsers) {
    for (final manager in user.managerIdList) {
      reportsByManager.putIfAbsent(manager, () => []).add(user);
    }
  }

  final isAdmin =
      currentUser.admin == true || currentUser.adminAdvocate == true;

  final roots = <String>[currentUser.id];
  if (isAdmin) {
    // Orphans: they point at a manager id that is not a firm user any more.
    roots.addAll(
      reportsByManager.keys.where(
        (managerId) => !existingIds.contains(managerId),
      ),
    );
  }

  final visited = <String>{currentUser.id};
  final result = <AppUser>[];

  void walk(String managerId) {
    for (final report in reportsByManager[managerId] ?? const <AppUser>[]) {
      if (!visited.add(report.id)) continue; // guards against cycles
      if (report.isUser == true && report.terminated != true) {
        result.add(report);
      }
      walk(report.id);
    }
  }

  roots.forEach(walk);

  result.sort(
    (a, b) =>
        (a.name ?? '').toLowerCase().compareTo((b.name ?? '').toLowerCase()),
  );
  return result;
}
