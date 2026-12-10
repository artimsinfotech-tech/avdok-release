import 'package:material_ui/material_ui.dart';
import 'package:drift/drift.dart' hide Column;
import '../../../Global/widgets/custom_textfield.dart';
import '../../../Global/widgets/file_viewer.dart';
import '../../../database/database.dart';
import '../../../services/globals.dart';

/// Result returned when the folder is created with permissions.
class NewFolderResult {
  final String name;
  final List<Map<String, String>> permissions;

  const NewFolderResult({required this.name, required this.permissions});
}

/// Simple dialog for renaming (no permissions).
///
/// The controller is owned *internally* by [_NewFolderDialogState] so that it
/// is only disposed after Flutter has finished the dialog's exit animation.
/// Passing a controller from outside caused "used after disposed" crashes
/// because [showDialog] resolves as soon as [Navigator.pop] is called, while
/// the exit animation continues rebuilding the widget for another ~300 ms.
class NewFolderDialog extends StatefulWidget {
  final String initialText;
  final String title;
  final String subtitle;
  final String buttonText;
  final IconData icon;

  const NewFolderDialog({
    super.key,
    this.initialText = '',
    this.title = 'New Folder',
    this.subtitle = 'Enter a name for the new folder',
    this.buttonText = 'Create',
    this.icon = Icons.create_new_folder_rounded,
  });

  /// Shows the new folder dialog and returns the trimmed name, or null if cancelled.
  static Future<String?> show(BuildContext context) {
    return showDialog<String>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.5),
      builder: (_) => const NewFolderDialog(),
    );
  }

  /// Shows the rename dialog with [currentName] pre-filled.
  static Future<String?> showRename(
    BuildContext context, {
    required String currentName,
  }) {
    return showDialog<String>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.5),
      builder: (_) => NewFolderDialog(
        initialText: currentName,
        title: 'Rename',
        subtitle: 'Enter a new name',
        buttonText: 'Rename',
        icon: Icons.edit_rounded,
      ),
    );
  }

  @override
  State<NewFolderDialog> createState() => _NewFolderDialogState();
}

class _NewFolderDialogState extends State<NewFolderDialog> {
  late final TextEditingController _ctrl;
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialText);
    _focusNode = FocusNode();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      backgroundColor: cs.surface,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 400),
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
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: cs.primary.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(widget.icon, color: cs.primary, size: 32),
            ),
            const SizedBox(height: 16),
            Text(
              widget.title,
              textAlign: TextAlign.center,
              style: textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.bold,
                color: cs.onSurface,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              widget.subtitle,
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.7),
                height: 1.5,
              ),
            ),
            const SizedBox(height: 20),
            CustomTextField(
              controller: _ctrl,
              hintText: 'Folder name',
              autofocus: true,
              validate: false,
              capitalization: TextCapitalization.words,
              focusNode: _focusNode,
            ),
            const SizedBox(height: 24),
            Row(
              children: [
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
                Expanded(
                  child: ElevatedButton(
                    onPressed: () => Navigator.of(context).pop(_ctrl.text.trim()),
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
                      widget.buttonText,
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
}

// ─────────────────────────────────────────────────────────────────────────────
//  Create-folder dialog with permission picker
// ─────────────────────────────────────────────────────────────────────────────

/// Shows the create-folder dialog with a permission section.
/// Returns [NewFolderResult] with the folder name and permission list, or null.
Future<NewFolderResult?> showNewFolderDialog(BuildContext context) async {
  final result = await showDialog<NewFolderResult>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.5),
    builder: (_) => const _NewFolderDialogWithPermissions(),
  );
  return result;
}

/// Shows the manage-permissions dialog.
/// Returns [NewFolderResult] with the updated permission list, or null.
Future<NewFolderResult?> showManagePermissionsDialog(
  BuildContext context, {
  required List<Map<String, String>> initialPermissions,
}) async {
  final result = await showDialog<NewFolderResult>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.5),
    builder: (_) => _NewFolderDialogWithPermissions(
      initialPermissions: initialPermissions,
      permissionMode: true,
    ),
  );
  return result;
}

class _NewFolderDialogWithPermissions extends StatefulWidget {
  final List<Map<String, String>> initialPermissions;
  final bool permissionMode;

  const _NewFolderDialogWithPermissions({
    this.initialPermissions = const <Map<String, String>>[],
    this.permissionMode = false,
  });

  @override
  State<_NewFolderDialogWithPermissions> createState() =>
      _NewFolderDialogWithPermissionsState();
}

class _NewFolderDialogWithPermissionsState
    extends State<_NewFolderDialogWithPermissions> {
  final _nameCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  late final FocusNode _nameFocusNode;
  List<AppUser> _users = [];
  bool _loading = true;

  /// user_id → permission type ("viewer", "editor", "manager")
  final Map<String, String> _selected = {};

  @override
  void initState() {
    super.initState();
    _nameFocusNode = FocusNode();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !widget.permissionMode) _nameFocusNode.requestFocus();
    });
    _loadUsers();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _scrollCtrl.dispose();
    _nameFocusNode.dispose();
    super.dispose();
  }

  Future<void> _loadUsers() async {
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;
    final currentUser = Globals.userDetails;
    final currentUserId = currentUser?.userId;
    final currentAppId = currentUser?.id;
    final currentEmail = currentUser?.email?.toLowerCase().trim();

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

    var rows = await query.get();

    // Exclude the currently logged-in user
    rows = rows.where((u) {
      if (currentAppId != null && u.id == currentAppId) return false;
      if (currentUserId != null && u.userId != null && u.userId == currentUserId) return false;
      if (currentEmail != null && u.email != null && u.email!.toLowerCase().trim() == currentEmail) return false;
      return true;
    }).toList();

    // Set of user IDs from initial permissions to preserve priority
    final initialPermUserIds = widget.initialPermissions
        .map((p) => p['user_id'])
        .whereType<String>()
        .toSet();

    // Deduplicate users by email, auth userId, or id
    final seenKeys = <String>{};
    final uniqueUsers = <AppUser>[];

    // Sort rows so that users present in initialPermissions are prioritized first
    rows.sort((a, b) {
      final aHasPerm = initialPermUserIds.contains(a.id) ||
          (a.userId != null && initialPermUserIds.contains(a.userId));
      final bHasPerm = initialPermUserIds.contains(b.id) ||
          (b.userId != null && initialPermUserIds.contains(b.userId));
      if (aHasPerm && !bHasPerm) return -1;
      if (!aHasPerm && bHasPerm) return 1;
      return (a.name ?? '').compareTo(b.name ?? '');
    });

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
      uniqueUsers.add(user);
    }

    // Sort alphabetically by name for display
    uniqueUsers.sort((a, b) => (a.name ?? '').toLowerCase().compareTo((b.name ?? '').toLowerCase()));

    if (mounted) {
      setState(() {
        _users = uniqueUsers;
        if (widget.permissionMode) {
          _selected.clear();
          for (final user in uniqueUsers) {
            final matchingPerm = widget.initialPermissions.cast<Map<String, String>?>().firstWhere(
              (p) =>
                  p?['user_id'] == user.id ||
                  (user.userId != null && p?['user_id'] == user.userId),
              orElse: () => null,
            );
            if (matchingPerm != null && matchingPerm['type'] != null) {
              _selected[user.id] = matchingPerm['type']!;
            }
          }
        }
        _loading = false;
      });
    }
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
    if (!widget.permissionMode) {
      final name = _nameCtrl.text.trim();
      if (name.isEmpty) return;
    }

    final permissions = _selected.entries
        .map((e) => {'user_id': e.key, 'type': e.value})
        .toList();

    Navigator.of(context).pop(
      NewFolderResult(
        name: widget.permissionMode ? '' : _nameCtrl.text.trim(),
        permissions: permissions,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final allSelected = _selected.length == _users.length && _users.isNotEmpty;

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
                widget.permissionMode
                    ? Icons.lock_outline_rounded
                    : Icons.create_new_folder_rounded,
                color: cs.primary,
                size: 32,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              widget.permissionMode ? 'Manage Permissions' : 'New Folder',
              textAlign: TextAlign.center,
              style: textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.bold,
                color: cs.onSurface,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              widget.permissionMode
                  ? 'Grant or change access'
                  : 'Enter a name for the new folder',
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.7),
                height: 1.5,
              ),
            ),
            const SizedBox(height: 20),

            // ── Name field ──
            if (!widget.permissionMode)
              CustomTextField(
                controller: _nameCtrl,
                hintText: 'Folder name',
                autofocus: true,
                validate: false,
                capitalization: TextCapitalization.words,
                focusNode: _nameFocusNode,
              ),

            // ── Permission section ──
            const SizedBox(height: 20),
            Divider(color: cs.outline.withValues(alpha: 0.8), height: 1),
            const SizedBox(height: 16),
            if (!widget.permissionMode)
              Row(
                children: [
                  Icon(Icons.lock_outline_rounded, size: 18, color: cs.primary),
                  const SizedBox(width: 8),
                  Text(
                    'Permissions',
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: cs.onSurface,
                    ),
                  ),
                ],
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
                      widget.permissionMode ? 'Save' : 'Create',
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

  Widget _buildUserTile(ColorScheme cs, TextTheme textTheme, AppUser user) {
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

            // Permission dropdown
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
                      DropdownMenuItem(
                        value: 'manager',
                        child: Text('Manager'),
                      ),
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
