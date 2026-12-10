import 'package:material_ui/material_ui.dart';

class FileManagerItemCard extends StatelessWidget {
  final String itemName;
  final bool isFolder;
  final bool isPredefined;
  final bool isTrash;
  final bool isSelected;
  /// Number of items directly inside this folder. `null` means "not counted
  /// yet" (Drive folders whose children were never listed) — the subtitle
  /// then shows plain "Folder" instead of a misleading "0 items".
  final int? childCount;
  final IconData icon;
  final Color iconColor;
  final String typeSubtitle;
  final String relativeDate;
  final String date;
  final double trashOpacity;
  final String? permissionType;
  final bool isTrashMode;
  final VoidCallback onTap;
  final ValueChanged<String> onMenuAction;

  /// Custom per-item menu (used by the Google Drive browser). When provided
  /// it replaces the built-in permission-based menu entirely.
  final List<({String value, String label, IconData icon, bool destructive})>?
      customMenuActions;

  const FileManagerItemCard({
    super.key,
    required this.itemName,
    required this.isFolder,
    required this.isPredefined,
    required this.isTrash,
    required this.isSelected,
    required this.childCount,
    required this.icon,
    required this.iconColor,
    required this.typeSubtitle,
    required this.relativeDate,
    required this.date,
    required this.trashOpacity,
    required this.permissionType,
    required this.isTrashMode,
    required this.onTap,
    required this.onMenuAction,
    this.customMenuActions,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Opacity(
      opacity: trashOpacity,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(12),
            hoverColor: cs.tertiary.withValues(alpha: 0.05),
            mouseCursor: SystemMouseCursors.click,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: isSelected
                    ? cs.tertiary.withValues(alpha: 0.07)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isSelected
                      ? cs.tertiary.withValues(alpha: 0.25)
                      : cs.outlineVariant.withValues(alpha: 0.0),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: iconColor.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(icon, size: 22, color: iconColor),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          itemName,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                                fontWeight: isFolder
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                color: cs.onSurface,
                              ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 3),
                        Text(
                          isFolder
                              ? childCount == null
                                    ? 'Folder'
                                    : '$childCount item${childCount == 1 ? '' : 's'}'
                              : typeSubtitle,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: cs.onSurface.withValues(alpha: 0.4),
                                fontSize: 11,
                              ),
                        ),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        relativeDate,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: cs.onSurface.withValues(alpha: 0.35),
                          fontSize: 11,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        date,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: cs.onSurface.withValues(alpha: 0.25),
                          fontSize: 10,
                        ),
                      ),
                    ],
                  ),
                  if (isFolder) ...[
                    const SizedBox(width: 8),
                    Icon(
                      Icons.arrow_forward_ios_rounded,
                      size: 14,
                      color: cs.onSurface.withValues(alpha: 0.2),
                    ),
                  ],
                  const SizedBox(width: 8),
                  if (customMenuActions != null) ...[
                    MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: PopupMenuButton<String>(
                        onSelected: onMenuAction,
                        tooltip: 'More options',
                        icon: Icon(
                          Icons.more_vert_rounded,
                          size: 18,
                          color: cs.onSurface.withValues(alpha: 0.3),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: BorderSide(
                            color: cs.outline.withValues(alpha: 0.8),
                          ),
                        ),
                        itemBuilder: (context) => [
                          for (final action in customMenuActions!)
                            PopupMenuItem(
                              value: action.value,
                              child: MouseRegion(
                                cursor: SystemMouseCursors.click,
                                child: Row(
                                  children: [
                                    Icon(
                                      action.icon,
                                      size: 18,
                                      color: action.destructive
                                          ? Colors.red
                                          : cs.onSurface.withValues(
                                              alpha: 0.6,
                                            ),
                                    ),
                                    const SizedBox(width: 10),
                                    Text(
                                      action.label,
                                      style: TextStyle(
                                        color: action.destructive
                                            ? Colors.red.shade400
                                            : cs.onSurface,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ] else if (!isPredefined) ...[
                    Builder(
                      builder: (context) {
                        if (permissionType == null ||
                            permissionType == 'viewer') {
                          return const SizedBox.shrink();
                        }

                        final isManager = permissionType == 'manager';

                        return MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: PopupMenuButton<String>(
                            onSelected: onMenuAction,
                            tooltip: 'More options',
                            icon: Icon(
                              Icons.more_vert_rounded,
                              size: 18,
                              color: cs.onSurface.withValues(alpha: 0.3),
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                              side: BorderSide(
                                color: cs.outline.withValues(alpha: 0.8),
                              ),
                            ),
                            itemBuilder: (context) => isTrashMode
                                ? [
                                    PopupMenuItem(
                                      value: 'restore',
                                      child: MouseRegion(
                                        cursor: SystemMouseCursors.click,
                                        child: Row(
                                          children: [
                                            Icon(
                                              Icons.restore_rounded,
                                              size: 18,
                                              color: cs.onSurface.withValues(
                                                alpha: 0.6,
                                              ),
                                            ),
                                            const SizedBox(width: 10),
                                            Text(
                                              'Restore',
                                              style: TextStyle(
                                                color: cs.onSurface,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    PopupMenuItem(
                                      value: 'delete_permanent',
                                      child: MouseRegion(
                                        cursor: SystemMouseCursors.click,
                                        child: Row(
                                          children: [
                                            const Icon(
                                              Icons.delete_forever_rounded,
                                              size: 18,
                                              color: Colors.red,
                                            ),
                                            const SizedBox(width: 10),
                                            Text(
                                              'Delete Permanently',
                                              style: TextStyle(
                                                color: Colors.red.shade400,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ]
                                : [
                                    PopupMenuItem(
                                      value: 'rename',
                                      child: MouseRegion(
                                        cursor: SystemMouseCursors.click,
                                        child: Row(
                                          children: [
                                            Icon(
                                              Icons.edit_rounded,
                                              size: 18,
                                              color: cs.onSurface.withValues(
                                                alpha: 0.6,
                                              ),
                                            ),
                                            const SizedBox(width: 10),
                                            Text(
                                              'Rename',
                                              style: TextStyle(
                                                color: cs.onSurface,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    PopupMenuItem(
                                      value: 'move',
                                      child: MouseRegion(
                                        cursor: SystemMouseCursors.click,
                                        child: Row(
                                          children: [
                                            Icon(
                                              Icons.drive_file_move_rounded,
                                              size: 18,
                                              color: cs.onSurface.withValues(
                                                alpha: 0.6,
                                              ),
                                            ),
                                            const SizedBox(width: 10),
                                            Text(
                                              'Move to',
                                              style: TextStyle(
                                                color: cs.onSurface,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    if (isFolder && isManager)
                                      PopupMenuItem(
                                        value: 'manage_permissions',
                                        child: MouseRegion(
                                          cursor: SystemMouseCursors.click,
                                          child: Row(
                                            children: [
                                              Icon(
                                                Icons.lock_outline_rounded,
                                                size: 18,
                                                color: cs.onSurface.withValues(
                                                  alpha: 0.6,
                                                ),
                                              ),
                                              const SizedBox(width: 10),
                                              Text(
                                                'Manage Permissions',
                                                style: TextStyle(
                                                  color: cs.onSurface,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    PopupMenuItem(
                                      value: 'delete',
                                      child: MouseRegion(
                                        cursor: SystemMouseCursors.click,
                                        child: Row(
                                          children: [
                                            const Icon(
                                              Icons.delete_outline_rounded,
                                              size: 18,
                                              color: Colors.red,
                                            ),
                                            const SizedBox(width: 10),
                                            Text(
                                              'Delete',
                                              style: TextStyle(
                                                color: Colors.red.shade400,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                          ),
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
