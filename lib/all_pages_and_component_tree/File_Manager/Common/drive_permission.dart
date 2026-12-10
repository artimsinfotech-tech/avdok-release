import 'package:material_ui/material_ui.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../Global/widgets/file_viewer.dart';
import '../../../database/database.dart';
import '../../../services/globals.dart';

/// Result returned when the Google Drive permissions dialog is saved.
class DrivePermissionsResult {
  /// Each entry is `{'user_id': <app user id>, 'type': 'viewer' | 'editor'}`.
  final List<Map<String, String>> permissions;

  const DrivePermissionsResult({required this.permissions});
}

/// Shows the Google Drive account permissions dialog.
///
/// Mirrors the folder "Manage Permissions" dialog, but the only permission
/// types offered are **Viewer** and **Editor**. Returns
/// [DrivePermissionsResult] with the updated permission list, or `null` if
/// cancelled.
Future<DrivePermissionsResult?> showDrivePermissionsDialog(
  BuildContext context, {
  required List<Map<String, String>> initialPermissions,
  String? accountEmail,
  bool isDismissible = true,
}) async {
  final result = await showDialog<DrivePermissionsResult>(
    context: context,
    barrierDismissible: isDismissible,
    barrierColor: Colors.black.withValues(alpha: 0.5),
    builder: (_) => PopScope(
      canPop: isDismissible,
      child: _DrivePermissionsDialog(
        initialPermissions: initialPermissions,
        accountEmail: accountEmail,
        isDismissible: isDismissible,
      ),
    ),
  );
  return result;
}

/// A firm member as displayed in the dialog.
///
/// [id] is the authoritative `users.id` — the exact value written into
/// `drive_connections.permissions[].user_id` when this member is selected.
class _Member {
  final String id;

  /// `users.user_id` — the Supabase auth id, tolerated when matching legacy
  /// permission entries.
  final String? userId;
  final String? name;
  final String? email;
  final String? userImage;

  const _Member({
    required this.id,
    this.userId,
    this.name,
    this.email,
    this.userImage,
  });
}

class _DrivePermissionsDialog extends StatefulWidget {
  final List<Map<String, String>> initialPermissions;
  final String? accountEmail;
  final bool isDismissible;

  const _DrivePermissionsDialog({
    required this.initialPermissions,
    this.accountEmail,
    this.isDismissible = true,
  });

  @override
  State<_DrivePermissionsDialog> createState() => _DrivePermissionsDialogState();
}

class _DrivePermissionsDialogState extends State<_DrivePermissionsDialog> {
  final _scrollCtrl = ScrollController();
  List<_Member> _users = [];
  bool _loading = true;

  /// user_id → permission type ("viewer", "editor")
  final Map<String, String> _selected = {};

  @override
  void initState() {
    super.initState();
    _loadUsers();
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  /// Loads the member list shown in the dialog.
  ///
  /// Server-first by design: the Supabase `users` table is the only
  /// authoritative source of `users.id`, and the selected member's
  /// `users.id` is exactly what gets written into
  /// `drive_connections.permissions[].user_id`. The local Drift mirror can
  /// hold stale rows (a member deleted and re-created server-side receives a
  /// new id while the old row can survive on this device) — writing such an
  /// id produces grants that match nobody. Drift is only a fallback for when
  /// the server cannot be reached.
  Future<void> _loadUsers() async {
    final currentUser = Globals.userDetails;
    final currentUserId = currentUser?.userId;
    final currentAppId = currentUser?.id;
    final currentEmail = currentUser?.email?.toLowerCase().trim();

    var members =
        await _loadMembersFromSupabase() ?? await _loadMembersFromDrift();

    // Exclude the currently logged-in user.
    members = members.where((u) {
      if (currentAppId != null && u.id == currentAppId) return false;
      if (currentUserId != null &&
          u.userId != null &&
          u.userId == currentUserId) {
        return false;
      }
      if (currentEmail != null &&
          u.email != null &&
          u.email!.toLowerCase().trim() == currentEmail) {
        return false;
      }
      return true;
    }).toList();

    // Members holding an existing grant first, then alphabetical.
    final initialPermUserIds = widget.initialPermissions
        .map((p) => p['user_id'])
        .whereType<String>()
        .toSet();
    bool hasGrant(_Member u) =>
        initialPermUserIds.contains(u.id) ||
        (u.userId != null && initialPermUserIds.contains(u.userId));
    members.sort((a, b) {
      final byGrant = (hasGrant(a) ? 0 : 1).compareTo(hasGrant(b) ? 0 : 1);
      if (byGrant != 0) return byGrant;
      return (a.name ?? '')
          .toLowerCase()
          .compareTo((b.name ?? '').toLowerCase());
    });

    if (!mounted) return;
    setState(() {
      _users = members;
      _selected.clear();
      for (final user in members) {
        final matchingPerm = widget.initialPermissions
            .cast<Map<String, String>?>()
            .firstWhere(
              (p) =>
                  p?['user_id'] == user.id ||
                  (user.userId != null && p?['user_id'] == user.userId),
              orElse: () => null,
            );
        if (matchingPerm != null) {
          _selected[user.id] =
              matchingPerm['type'] == 'editor' ? 'editor' : 'viewer';
        }
      }
      _loading = false;
    });
  }

  /// Fetches the firm's members straight from the Supabase `users` table so
  /// every tile carries that row's real `users.id`. Returns null when the
  /// server cannot be reached, letting the caller fall back to Drift.
  Future<List<_Member>?> _loadMembersFromSupabase() async {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return null;
    try {
      final rows = await Supabase.instance.client
          .from('users')
          .select()
          .eq('firm_id', firmId)
          .eq('row_deleted', false);
      final members = <_Member>[];
      for (final row in rows) {
        final isUser = row['user'] as bool? ?? false;
        final isAdmin = row['admin'] as bool? ?? false;
        final isAdminAdvocate = row['admin_advocate'] as bool? ?? false;
        final isTerminated = row['terminated'] as bool? ?? false;
        // Same membership rule as the offline Drift path below.
        if (!isUser || isAdmin || isAdminAdvocate || isTerminated) continue;
        final id = row['id'] as String? ?? '';
        if (id.isEmpty) continue;
        members.add(
          _Member(
            id: id,
            userId: row['user_id'] as String?,
            name: row['name'] as String?,
            email: row['email'] as String?,
            userImage: row['user_image'] as String?,
          ),
        );
      }
      return members;
    } catch (e) {
      debugPrint('DrivePermissions: server member fetch failed: $e');
      return null;
    }
  }

  /// Offline fallback: reads the local Drift mirror. Rows referencing the
  /// same person (same email / auth id) are deduplicated, keeping the first.
  Future<List<_Member>> _loadMembersFromDrift() async {
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;

    final query = db.select(db.appUsers)
      ..where(
        (t) =>
            t.isUser.equals(true) &
            t.admin.equals(false) &
            t.adminAdvocate.equals(false) &
            t.terminated.equals(false) &
            t.rowDeleted.equals(false),
      )
      ..orderBy([(t) => OrderingTerm.asc(t.name)]);

    if (firmId != null) {
      query.where((t) => t.firmId.equals(firmId));
    }

    final rows = await query.get();

    final seenKeys = <String>{};
    final members = <_Member>[];
    for (final user in rows) {
      final emailKey = user.email != null && user.email!.trim().isNotEmpty
          ? 'email:${user.email!.trim().toLowerCase()}'
          : null;
      final authUserKey = user.userId != null && user.userId!.trim().isNotEmpty
          ? 'auth:${user.userId!.trim()}'
          : null;
      final idKey = 'id:${user.id}';

      final primaryKey = emailKey ?? authUserKey ?? idKey;

      if (seenKeys.contains(primaryKey) ||
          (emailKey != null && seenKeys.contains(emailKey)) ||
          (authUserKey != null && seenKeys.contains(authUserKey))) {
        continue;
      }

      seenKeys.add(idKey);
      if (emailKey != null) seenKeys.add(emailKey);
      if (authUserKey != null) seenKeys.add(authUserKey);
      members.add(
        _Member(
          id: user.id,
          userId: user.userId,
          name: user.name,
          email: user.email,
          userImage: user.userImage,
        ),
      );
    }
    return members;
  }

  void _toggleUser(String userId) {
    setState(() {
      if (_selected.containsKey(userId)) {
        _selected.remove(userId);
      } else {
        _selected[userId] = 'viewer';
      }
    });
  }

  void _selectAll() {
    setState(() {
      for (final u in _users) {
        _selected.putIfAbsent(u.id, () => 'viewer');
      }
    });
  }

  void _unselectAll() {
    setState(() => _selected.clear());
  }

  void _confirm() {
    final permissions = _selected.entries
        .map((e) => {'user_id': e.key, 'type': e.value})
        .toList();
    Navigator.of(context).pop(
      DrivePermissionsResult(permissions: permissions),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final allSelected = _selected.length == _users.length && _users.isNotEmpty;
    final accountEmail = widget.accountEmail;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      backgroundColor: cs.surface,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16),
      child: Container(
        width: 480,
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.85,
        ),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: cs.outline.withValues(alpha: 0.2),
            width: 1,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.1),
              blurRadius: 20,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // ── Header ──
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: cs.primary.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.admin_panel_settings_outlined,
                color: cs.primary,
                size: 32,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Drive Permissions',
              textAlign: TextAlign.center,
              style: textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.bold,
                color: cs.onSurface,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              accountEmail != null && accountEmail.isNotEmpty
                  ? 'Grant or change access for $accountEmail'
                  : 'Grant or change access',
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.7),
                height: 1.5,
              ),
            ),
            const SizedBox(height: 20),
            Divider(color: cs.outline.withValues(alpha: 0.8), height: 1),
            const SizedBox(height: 16),

            // ── Info note ──
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: cs.tertiaryContainer.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: cs.tertiary.withValues(alpha: 0.3),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 18,
                    color: cs.tertiary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Note: Users who are not selected will not be able to '
                      'view this drive.',
                      style: textTheme.bodySmall?.copyWith(
                        color: cs.onSurface.withValues(alpha: 0.8),
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // ── Select all / Unselect all ──
            Row(
              children: [
                Expanded(
                  child: MouseRegion(
                    cursor: allSelected
                        ? SystemMouseCursors.basic
                        : SystemMouseCursors.click,
                    child: OutlinedButton.icon(
                      onPressed: allSelected ? null : _selectAll,
                      icon: const Icon(Icons.select_all_rounded, size: 18),
                      label: const Text('Select All'),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        side: BorderSide(
                          color: cs.outline.withValues(alpha: 0.6),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: MouseRegion(
                    cursor: _selected.isEmpty
                        ? SystemMouseCursors.basic
                        : SystemMouseCursors.click,
                    child: OutlinedButton.icon(
                      onPressed: _selected.isEmpty ? null : _unselectAll,
                      icon: const Icon(Icons.deselect_rounded, size: 18),
                      label: const Text('Unselect All'),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        side: BorderSide(
                          color: cs.outline.withValues(alpha: 0.6),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // ── User list ──
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else if (_users.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  'No team members found',
                  style: textTheme.bodyMedium?.copyWith(
                    color: cs.onSurface.withValues(alpha: 0.5),
                  ),
                ),
              )
            else
              Flexible(
                child: Container(
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: cs.outline.withValues(alpha: 0.8),
                    ),
                  ),
                  child: ListView.builder(
                    controller: _scrollCtrl,
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    itemCount: _users.length,
                    itemBuilder: (context, index) =>
                        _buildUserTile(cs, textTheme, _users[index]),
                  ),
                ),
              ),

            // ── Action buttons ──
            const SizedBox(height: 20),
            Row(
              children: [
                if (widget.isDismissible) ...[
                  Expanded(
                    child: TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(
                            color: cs.outline.withValues(alpha: 0.3),
                          ),
                        ),
                      ),
                      child: Text(
                        'Cancel',
                        style: textTheme.titleMedium?.copyWith(
                          color: cs.onSurface.withValues(alpha: 0.7),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                ],
                Expanded(
                  child: ElevatedButton(
                    onPressed: _confirm,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: cs.primary,
                      foregroundColor: cs.onPrimary,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(
                      'Save',
                      style: textTheme.titleMedium?.copyWith(
                        color: cs.onPrimary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUserTile(ColorScheme cs, TextTheme textTheme, _Member user) {
    final isSelected = _selected.containsKey(user.id);
    final permissionType = _selected[user.id] ?? 'viewer';

    return InkWell(
      onTap: () => _toggleUser(user.id),
      borderRadius: BorderRadius.circular(10),
      mouseCursor: SystemMouseCursors.click,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: isSelected
              ? cs.primary.withValues(alpha: 0.08)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected
                ? cs.primary.withValues(alpha: 0.3)
                : Colors.transparent,
          ),
        ),
        child: Row(
          children: [
            // Checkbox
            Checkbox(
              value: isSelected,
              onChanged: (_) => _toggleUser(user.id),
              activeColor: cs.primary,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(4),
              ),
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
            ),
            const SizedBox(width: 4),

            // Avatar
            CircleAvatar(
              radius: 18,
              backgroundColor: cs.primary.withValues(alpha: 0.1),
              backgroundImage:
                  user.userImage != null && user.userImage!.isNotEmpty
                  ? storageImageProvider(user.userImage!)
                  : null,
              child: user.userImage == null || user.userImage!.isEmpty
                  ? Icon(Icons.person_rounded, color: cs.primary, size: 18)
                  : null,
            ),
            const SizedBox(width: 12),

            // Name + Email
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    user.name ?? 'No Name',
                    style: textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: cs.onSurface,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (user.email != null && user.email!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      user.email!,
                      style: textTheme.bodySmall?.copyWith(
                        color: cs.onSurface.withValues(alpha: 0.5),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),

            // Permission dropdown (viewer / editor only)
            if (isSelected)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  color: cs.surface,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: cs.outline.withValues(alpha: 0.3)),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: permissionType,
                    isDense: true,
                    isExpanded: false,
                    style: textTheme.bodySmall?.copyWith(
                      color: cs.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                    items: const [
                      DropdownMenuItem(value: 'viewer', child: Text('Viewer')),
                      DropdownMenuItem(value: 'editor', child: Text('Editor')),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        setState(() => _selected[user.id] = value);
                      }
                    },
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
