import 'package:material_ui/material_ui.dart';

class MoveToDialog extends StatefulWidget {
  final String sourceItemParentId;
  final String sourceItemId;
  final List<({String id, String name, String parentId, bool isFolder})> allItems;

  const MoveToDialog({
    super.key,
    required this.sourceItemParentId,
    required this.sourceItemId,
    required this.allItems,
  });

  /// Shows the move-to dialog and returns the destination folder id, or null if cancelled.
  static Future<String?> show(
    BuildContext context, {
    required String sourceItemParentId,
    required String sourceItemId,
    required List<({String id, String name, String parentId, bool isFolder})> allItems,
  }) async {
    return showDialog<String>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.5),
      builder: (_) => MoveToDialog(
        sourceItemParentId: sourceItemParentId,
        sourceItemId: sourceItemId,
        allItems: allItems,
      ),
    );
  }

  @override
  State<MoveToDialog> createState() => _MoveToDialogState();
}

class _MoveToDialogState extends State<MoveToDialog> {
  static const String _rootId = 'root';
  String _currentFolderId = _rootId;
  final List<({String id, String name})> _breadcrumbs = [
    (id: _rootId, name: 'All Files'),
  ];

  List<({String id, String name, String parentId, bool isFolder})> _currentFolders() {
    return widget.allItems
        .where((f) =>
            f.isFolder &&
            f.parentId == _currentFolderId &&
            f.id != widget.sourceItemId)
        .toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  void _openFolder(({String id, String name, String parentId, bool isFolder}) folder) {
    setState(() {
      _currentFolderId = folder.id;
      _breadcrumbs.add((id: folder.id, name: folder.name));
    });
  }

  void _navigateToBreadcrumb(int index) {
    setState(() {
      _currentFolderId = _breadcrumbs[index].id;
      _breadcrumbs.removeRange(index + 1, _breadcrumbs.length);
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final folders = _currentFolders();
    final canMoveHere = _currentFolderId != widget.sourceItemParentId;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      backgroundColor: cs.surface,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 420, maxHeight: 500),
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
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: cs.tertiary.withValues(alpha: 0.1),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(Icons.drive_file_move_rounded, color: cs.tertiary, size: 24),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Move To',
                          style: textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: cs.onSurface,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Navigate to a destination folder',
                          style: textTheme.bodySmall?.copyWith(
                            color: cs.onSurface.withValues(alpha: 0.5),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: cs.outlineVariant.withValues(alpha: 0.2)),
            // Breadcrumb + Back
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  if (_breadcrumbs.length > 1)
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: () => _navigateToBreadcrumb(_breadcrumbs.length - 2),
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.arrow_back_rounded, size: 15, color: cs.onSurface.withValues(alpha: 0.6)),
                                const SizedBox(width: 4),
                                Text(
                                  'Back',
                                  style: textTheme.bodySmall?.copyWith(
                                    color: cs.onSurface.withValues(alpha: 0.6),
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (_breadcrumbs.length > 1)
                    Container(
                      width: 1,
                      height: 18,
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      color: cs.outlineVariant.withValues(alpha: 0.3),
                    ),
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (int i = 0; i < _breadcrumbs.length; i++) ...[
                            if (i > 0)
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 2),
                                child: Icon(Icons.chevron_right_rounded, size: 16, color: cs.onSurface.withValues(alpha: 0.3)),
                              ),
                            InkWell(
                              onTap: i < _breadcrumbs.length - 1 ? () => _navigateToBreadcrumb(i) : null,
                              borderRadius: BorderRadius.circular(6),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                decoration: BoxDecoration(
                                  color: i == _breadcrumbs.length - 1
                                      ? cs.tertiary.withValues(alpha: 0.08)
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  _breadcrumbs[i].name,
                                  style: textTheme.bodySmall?.copyWith(
                                    color: i == _breadcrumbs.length - 1
                                        ? cs.tertiary
                                        : cs.onSurface.withValues(alpha: 0.55),
                                    fontWeight: i == _breadcrumbs.length - 1 ? FontWeight.w600 : FontWeight.w500,
                                    fontSize: 11,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: cs.outlineVariant.withValues(alpha: 0.15)),
            // Folder list
            Expanded(
              child: folders.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.folder_off_rounded, size: 32, color: cs.onSurface.withValues(alpha: 0.2)),
                          const SizedBox(height: 8),
                          Text(
                            'No subfolders',
                            style: textTheme.bodySmall?.copyWith(color: cs.onSurface.withValues(alpha: 0.4)),
                          ),
                        ],
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      itemCount: folders.length,
                      itemBuilder: (context, index) {
                        final folder = folders[index];
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Material(
                            color: Colors.transparent,
                            child: InkWell(
                              onTap: () => _openFolder(folder),
                              borderRadius: BorderRadius.circular(10),
                              hoverColor: cs.tertiary.withValues(alpha: 0.05),
                              mouseCursor: SystemMouseCursors.click,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.1)),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(Icons.folder_rounded, size: 20, color: Color(0xFFF59E0B)),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        folder.name,
                                        style: textTheme.bodyMedium?.copyWith(
                                          fontWeight: FontWeight.w500,
                                          color: cs.onSurface,
                                        ),
                                      ),
                                    ),
                                    Icon(Icons.chevron_right_rounded, size: 18, color: cs.onSurface.withValues(alpha: 0.25)),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
            Divider(height: 1, color: cs.outlineVariant.withValues(alpha: 0.2)),
            // Footer: current path + buttons
            Container(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
              child: Column(
                children: [
                  // Current destination
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: cs.tertiary.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: cs.tertiary.withValues(alpha: 0.15)),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.folder_rounded, size: 16, color: cs.tertiary),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _breadcrumbs.map((b) => b.name).join(' / '),
                            style: textTheme.bodySmall?.copyWith(
                              color: cs.tertiary,
                              fontWeight: FontWeight.w600,
                              fontSize: 11,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextButton(
                          onPressed: () => Navigator.of(context).pop(),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                              side: BorderSide(color: cs.outline.withValues(alpha: 0.3)),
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
                          onPressed: canMoveHere ? () => Navigator.of(context).pop(_currentFolderId) : null,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: cs.tertiary,
                            foregroundColor: cs.onTertiary,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: Text(
                            'Move Here',
                            style: textTheme.titleMedium?.copyWith(
                              color: cs.onTertiary,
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
          ],
        ),
      ),
    );
  }
}
