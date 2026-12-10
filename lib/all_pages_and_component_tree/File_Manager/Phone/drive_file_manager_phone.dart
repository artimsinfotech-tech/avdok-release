import 'package:avdok/Global/widgets/app_back_button.dart';
import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:file_picker/file_picker.dart';
import 'package:syncfusion_flutter_pdfviewer/pdfviewer.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:avdok/services/google_drive_service.dart';
import 'package:avdok/services/globals.dart';
import 'package:avdok/Global/toast/toast_service.dart';
import 'package:avdok/Global/Components/confirmation_dialog.dart';
import 'package:avdok/Global/widgets/custom_textfield.dart';
import 'package:avdok/Global/widgets/filter_chip_widget.dart';
import '../Common/file_manager_item_card.dart';
import '../Common/new_floder_and_permission.dart'
    show NewFolderDialog;
import '../../../Global/widgets/pdf_viewer_web.dart'
    if (dart.library.io) '../../../Global/widgets/pdf_viewer_native.dart'
    as platform_viewer;

// ---------------------------------------------------------------------------
// Local type helpers
// ---------------------------------------------------------------------------

enum _Type {
  folder,
  pdf,
  image,
  document,
  spreadsheet,
  video,
  audio,
  archive,
  code,
  other,
}

_Type _typeOf(DriveFile f) {
  if (f.isFolder) return _Type.folder;
  final mime = f.mimeType;
  if (mime == 'application/pdf') return _Type.pdf;
  if (mime.startsWith('image/')) return _Type.image;
  if (mime.startsWith('video/')) return _Type.video;
  if (mime.startsWith('audio/')) return _Type.audio;
  if (mime.contains('wordprocessing') ||
      mime.contains('msword') ||
      mime.contains('opendocument.text') ||
      mime == 'application/vnd.google-apps.document') {
    return _Type.document;
  }
  if (mime.contains('spreadsheet') ||
      mime.contains('ms-excel') ||
      mime == 'application/vnd.google-apps.spreadsheet') {
    return _Type.spreadsheet;
  }
  if (mime.contains('zip') || mime.contains('compressed')) {
    return _Type.archive;
  }
  return _typeFromExtension(f.name.split('.').last.toLowerCase());
}

_Type _typeFromExtension(String ext) {
  final e = ext.toLowerCase();
  if (e == 'pdf') return _Type.pdf;
  if (['jpg', 'jpeg', 'png'].contains(e)) return _Type.image;
  if (['doc', 'docx', 'txt', 'rtf', 'odt'].contains(e)) return _Type.document;
  if (['xls', 'xlsx'].contains(e)) return _Type.spreadsheet;
  if (['mp4', 'mov', 'avi', 'mkv', 'webm'].contains(e)) return _Type.video;
  if (['mp3', 'wav', 'flac', 'aac', 'ogg', 'm4a'].contains(e)) {
    return _Type.audio;
  }
  if (e == 'zip') return _Type.archive;
  if (['dart', 'js', 'py', 'html', 'css', 'json', 'xml', 'yaml'].contains(e)) {
    return _Type.code;
  }
  return _Type.other;
}

String _formatBytes(double bytes) {
  if (bytes <= 0) return '0 B';
  const suffixes = ['B', 'KB', 'MB', 'GB', 'TB'];
  var i = 0;
  var val = bytes;
  while (val >= 1024 && i < suffixes.length - 1) {
    val /= 1024;
    i++;
  }
  return '${val.toStringAsFixed(val >= 10 ? 0 : 1)} ${suffixes[i]}';
}

String _formatDate(DateTime dt) {
  const m = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${m[dt.month - 1]} ${dt.day}, ${dt.year}';
}

String _formatRelativeDate(DateTime dt) {
  final diff = DateTime.now().difference(dt);
  if (diff.inDays == 0) return 'Today';
  if (diff.inDays == 1) return 'Yesterday';
  if (diff.inDays < 7) return '${diff.inDays} days ago';
  if (diff.inDays < 30) return '${diff.inDays ~/ 7} weeks ago';
  return _formatDate(dt);
}

IconData _iconFor(_Type t) {
  return switch (t) {
    _Type.folder => Icons.folder_rounded,
    _Type.pdf => Icons.picture_as_pdf_rounded,
    _Type.image => Icons.image_rounded,
    _Type.document => Icons.article_rounded,
    _Type.spreadsheet => Icons.table_chart_rounded,
    _Type.video => Icons.play_circle_rounded,
    _Type.audio => Icons.library_music_rounded,
    _Type.archive => Icons.folder_zip_rounded,
    _Type.code => Icons.code_rounded,
    _Type.other => Icons.insert_drive_file_rounded,
  };
}

Color _colorFor(_Type t, ColorScheme cs) {
  return switch (t) {
    _Type.folder => const Color(0xFFF59E0B),
    _Type.pdf => const Color(0xFFEF4444),
    _Type.image => const Color(0xFF10B981),
    _Type.document => const Color(0xFF3B82F6),
    _Type.spreadsheet => const Color(0xFF22C55E),
    _Type.video => const Color(0xFF8B5CF6),
    _Type.audio => const Color(0xFFEC4899),
    _Type.archive => const Color(0xFF78716C),
    _Type.code => const Color(0xFF06B6D4),
    _Type.other => cs.onSurface.withValues(alpha: 0.5),
  };
}

String _typeLabel(_Type t) {
  return switch (t) {
    _Type.folder => 'Folder',
    _Type.pdf => 'PDF Document',
    _Type.image => 'Image',
    _Type.document => 'Document',
    _Type.spreadsheet => 'Spreadsheet',
    _Type.video => 'Video',
    _Type.audio => 'Audio',
    _Type.archive => 'Archive',
    _Type.code => 'Source Code',
    _Type.other => 'File',
  };
}

const List<String> _kDriveUploadExtensions = [
  'pdf',
  'docx',
  'zip',
  'png',
  'jpg',
  'xlsx',
];

const double _kDriveMaxUploadBytes = 100 * 1024 * 1024; // 100 MB

// ---------------------------------------------------------------------------
// Shared Drive browser actions
// ---------------------------------------------------------------------------

/// Every Drive write/refresh path shared by the root browser and the pushed
/// folder page. A state supplies its account email, current view, parent
/// folder and a couple of loading flags; the mixin owns reconnect prompts,
/// rename, trash/restore, delete-forever, create-folder, upload, refresh and
/// the row menu — so both pages behave identically.
mixin _DriveBrowserActions<T extends StatefulWidget> on State<T> {
  String get driveEmail;

  /// Which Drive view this page is listing (folder pages are My Drive only).
  DriveView get driveView;

  /// Folder this page's uploads / new folders go into (null = Drive root).
  String? get driveParentId;

  bool get driveIsLoading;
  bool get driveIsUploading;
  void driveSetUploading(bool value);
  bool get driveIsRefreshing;
  void driveSetRefreshing(bool value);

  /// Reloads this page's file list.
  Future<void> driveReload({bool silent = false});

  /// Re-fetches the account quota snapshot for this page's storage bar.
  Future<void> driveRefreshQuota();

  /// Only firm admins manage connections, so reconnect prompts are meant
  /// for them exclusively. Everyone else gets "contact your firm admin"
  /// wording instead.
  bool get driveIsAdmin =>
      Globals.userDetails?.admin == true ||
      Globals.userDetails?.adminAdvocate == true;

  /// Whether the signed-in user may modify files in this Drive account.
  /// Firm admins always can; everyone else needs the `editor` permission — a
  /// plain `viewer` gets no write affordances (no row menu, no upload or
  /// new-folder FAB).
  bool get driveCanEdit =>
      GoogleDriveService.instance.canEditDrive(driveEmail);

  Future<void> driveHandleNeedsReauth() async {
    final confirmed = await ConfirmationDialog.show(
      context: context,
      title: 'Reconnect Google Drive',
      message:
          '"$driveEmail" needs to be reconnected. Please sign in with '
          'the same Google account to continue.',
      confirmText: 'Reconnect',
      icon: Icons.refresh_rounded,
      onConfirm: () {},
    );
    if (confirmed != true || !mounted) return;
    try {
      await GoogleDriveService.instance.reconnectAccount(driveEmail);
      if (!mounted) return;
      unawaited(driveReload());
    } on DriveException catch (e) {
      if (mounted && !e.cancelled) {
        ToastService.show(
          e.friendlyMessage(isDriveAdmin: driveIsAdmin),
          type: ToastType.error,
        );
      }
    } catch (_) {
      if (mounted) {
        ToastService.show('Reconnection failed', type: ToastType.error);
      }
    }
  }

  List<({String value, String label, IconData icon, bool destructive})>?
  driveMenuActions(DriveFile f) {
    // Viewers are read-only: no menu button at all (which also keeps
    // "Move to trash" away from anyone without edit access).
    if (!driveCanEdit) return null;
    // "Shared with me" items belong to other people — rename/trash would
    // fail, so no menu button at all for them.
    if (driveView == DriveView.sharedWithMe) return null;
    if (driveView == DriveView.bin) {
      return [
        (
          value: 'restore',
          label: 'Restore',
          icon: Icons.restore_from_trash_rounded,
          destructive: false,
        ),
        (
          value: 'delete_forever',
          label: 'Delete forever',
          icon: Icons.delete_forever_rounded,
          destructive: true,
        ),
      ];
    }
    return [
      (
        value: 'rename',
        label: 'Rename',
        icon: Icons.edit_rounded,
        destructive: false,
      ),
      (
        value: 'trash',
        label: 'Move to trash',
        icon: Icons.delete_outline_rounded,
        destructive: true,
      ),
    ];
  }

  void driveOnMenuAction(String value, DriveFile f) {
    switch (value) {
      case 'rename':
        unawaited(driveRenameItem(f));
      case 'trash':
        unawaited(driveSetTrashed(f, true));
      case 'restore':
        unawaited(driveSetTrashed(f, false));
      case 'delete_forever':
        unawaited(driveDeleteForever(f));
    }
  }

  Future<void> driveRenameItem(DriveFile f) async {
    final newName = await NewFolderDialog.showRename(
      context,
      currentName: f.name,
    );
    if (newName == null || newName.isEmpty || newName == f.name) return;
    if (!mounted) return;
    try {
      await GoogleDriveService.instance.rename(
        email: driveEmail,
        fileId: f.id,
        newName: newName,
      );
      if (!mounted) return;
      ToastService.show('Renamed to "$newName"');
      unawaited(driveReload(silent: true));
    } on DriveException catch (e) {
      if (mounted && !e.cancelled) {
        ToastService.show(
          e.friendlyMessage(isDriveAdmin: driveIsAdmin),
          type: ToastType.error,
        );
      }
    } catch (_) {
      if (mounted) ToastService.show('Rename failed', type: ToastType.error);
    }
  }

  Future<void> driveSetTrashed(DriveFile f, bool trashed) async {
    try {
      await GoogleDriveService.instance.setTrashed(
        email: driveEmail,
        fileId: f.id,
        trashed: trashed,
      );
      if (!mounted) return;
      ToastService.show(
        trashed ? '"${f.name}" moved to trash' : '"${f.name}" restored',
      );
      unawaited(driveReload(silent: true));
    } on DriveException catch (e) {
      if (mounted && !e.cancelled) {
        ToastService.show(
          e.friendlyMessage(isDriveAdmin: driveIsAdmin),
          type: ToastType.error,
        );
      }
    } catch (_) {
      if (mounted) ToastService.show('Action failed', type: ToastType.error);
    }
  }

  Future<void> driveDeleteForever(DriveFile f) async {
    final confirmed = await ConfirmationDialog.show(
      context: context,
      title: 'Delete forever',
      message:
          '"${f.name}" will be permanently deleted from Google Drive. '
          'This action cannot be undone.',
      confirmText: 'Delete forever',
      isDestructive: true,
      icon: Icons.delete_forever_rounded,
      onConfirm: () {},
    );
    if (confirmed != true || !mounted) return;
    try {
      await GoogleDriveService.instance.deleteForever(
        email: driveEmail,
        fileId: f.id,
      );
      if (!mounted) return;
      ToastService.show('"${f.name}" deleted permanently');
      unawaited(driveReload(silent: true));
    } on DriveException catch (e) {
      if (mounted && !e.cancelled) {
        ToastService.show(
          e.friendlyMessage(isDriveAdmin: driveIsAdmin),
          type: ToastType.error,
        );
      }
    } catch (_) {
      if (mounted) ToastService.show('Could not delete', type: ToastType.error);
    }
  }

  Future<void> driveCreateFolder() async {
    if (driveView != DriveView.myDrive || !driveCanEdit) return;
    final name = await NewFolderDialog.show(context);
    if (name == null || name.isEmpty) return;
    if (!mounted) return;
    try {
      await GoogleDriveService.instance.createFolder(
        email: driveEmail,
        name: name,
        parentId: driveParentId,
      );
      if (!mounted) return;
      ToastService.show('Folder "$name" created');
      unawaited(driveReload(silent: true));
    } on DriveException catch (e) {
      if (mounted && !e.cancelled) {
        ToastService.show(
          e.friendlyMessage(isDriveAdmin: driveIsAdmin),
          type: ToastType.error,
        );
      }
    } catch (_) {
      if (mounted) {
        ToastService.show('Could not create folder', type: ToastType.error);
      }
    }
  }

  Future<void> driveUploadFiles() async {
    if (driveView != DriveView.myDrive || !driveCanEdit || driveIsUploading) {
      return;
    }
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: _kDriveUploadExtensions,
      allowMultiple: true,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    if (!mounted) return;

    driveSetUploading(true);
    try {
      var uploaded = 0;
      final failed = <String>[];
      for (final pf in result.files) {
        if (pf.size > _kDriveMaxUploadBytes) {
          failed.add('${pf.name} (over 100 MB)');
          continue;
        }
        final bytes = pf.bytes;
        if (bytes == null) {
          failed.add(pf.name);
          continue;
        }
        try {
          await GoogleDriveService.instance.uploadFile(
            email: driveEmail,
            fileName: pf.name,
            bytes: bytes,
            parentId: driveParentId,
          );
          uploaded++;
        } on DriveException catch (e) {
          failed.add(pf.name);
          if (!e.cancelled && mounted) {
            ToastService.show(
              e.friendlyMessage(isDriveAdmin: driveIsAdmin),
              type: ToastType.error,
            );
          }
          if (e.needsReauth && mounted && driveIsAdmin) {
            await driveHandleNeedsReauth();
          }
        } catch (_) {
          failed.add(pf.name);
        }
      }
      if (!mounted) return;
      if (uploaded > 0) {
        ToastService.show(
          '$uploaded file${uploaded == 1 ? '' : 's'} uploaded to Google Drive',
        );
        unawaited(driveReload(silent: true));
        unawaited(driveRefreshQuota());
      }
      if (failed.isNotEmpty) {
        ToastService.show(
          'Failed: ${failed.join(', ')}',
          type: ToastType.error,
        );
      }
    } finally {
      driveSetUploading(false);
    }
  }

  Future<void> driveRefresh() async {
    if (driveIsRefreshing || driveIsLoading || driveIsUploading) return;
    driveSetRefreshing(true);
    if (mounted) ToastService.show('Refreshing Google Drive…');
    try {
      final sw = Stopwatch()..start();
      await driveReload(silent: true);
      await driveRefreshQuota();
      const minVisible = Duration(milliseconds: 600);
      final remaining = minVisible - sw.elapsed;
      if (remaining > Duration.zero) {
        await Future<void>.delayed(remaining);
      }
    } finally {
      driveSetRefreshing(false);
    }
  }

  void driveShowAddSheet() {
    _showDriveAddSheet(
      context,
      onUpload: () => unawaited(driveUploadFiles()),
      onNewFolder: () => unawaited(driveCreateFolder()),
    );
  }

  // ── Per-folder item counts ("N items" subtitle) ──────────────────────────

  final Map<String, int> _driveChildCounts = {};
  final Set<String> _driveChildCountInFlight = {};

  /// Known number of items directly inside [folderId], or null while unknown.
  int? driveChildCount(String folderId) => _driveChildCounts[folderId];

  /// Fills the "N items" subtitle under each folder card. My Drive only —
  /// "Shared with me" and Trash are flat lists whose folders can't be opened
  /// (see GoogleDriveService.listFiles). Counts come from the service's
  /// folder cache when it has one; folders never opened are counted in the
  /// background, which also warms that cache so tapping the folder then
  /// opens instantly. Every Drive write invalidates the service cache, so
  /// the next load re-counts and the numbers stay fresh.
  void driveWarmChildCounts(Iterable<DriveFile> items) {
    if (driveView != DriveView.myDrive) return;
    for (final f in items) {
      if (!f.isFolder) continue;
      final cached = GoogleDriveService.instance.getCachedFiles(
        driveEmail,
        view: DriveView.myDrive,
        parentId: f.id,
      );
      if (cached != null) {
        _driveChildCounts[f.id] = cached.length;
        continue;
      }
      if (!_driveChildCountInFlight.add(f.id)) continue;
      unawaited(() async {
        try {
          final children = await GoogleDriveService.instance.listFiles(
            driveEmail,
            view: DriveView.myDrive,
            parentId: f.id,
          );
          if (!mounted) return;
          setState(() => _driveChildCounts[f.id] = children.length);
        } catch (_) {
          // Leave the count unknown — the card falls back to "Folder".
        } finally {
          _driveChildCountInFlight.remove(f.id);
        }
      }());
    }
  }
}

// ---------------------------------------------------------------------------
// Shared body builders (used by the root browser and the folder page)
// ---------------------------------------------------------------------------

Widget _driveLoadingBody(BuildContext context) {
  final cs = Theme.of(context).colorScheme;
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 60),
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(color: cs.primary),
          const SizedBox(height: 12),
          Text(
            'Loading Google Drive…',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: cs.onSurface.withValues(alpha: 0.45),
            ),
          ),
        ],
      ),
    ),
  );
}

Widget _driveErrorBody(
  BuildContext context,
  String message,
  VoidCallback onRetry,
) {
  final cs = Theme.of(context).colorScheme;
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 60),
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.cloud_off_rounded,
            size: 36,
            color: cs.onSurface.withValues(alpha: 0.25),
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.45),
              ),
            ),
          ),
          const SizedBox(height: 14),
          ElevatedButton.icon(
            onPressed: onRetry,
            style: ElevatedButton.styleFrom(
              backgroundColor: cs.tertiary,
              foregroundColor: cs.onTertiary,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: const Text('Retry'),
          ),
        ],
      ),
    ),
  );
}

Widget _driveEmptyBody(BuildContext context, {required bool searching}) {
  final cs = Theme.of(context).colorScheme;
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 60),
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withValues(alpha: 0.4),
              shape: BoxShape.circle,
            ),
            child: Icon(
              searching ? Icons.folder_off_rounded : Icons.folder_open_rounded,
              size: 32,
              color: cs.onSurface.withValues(alpha: 0.25),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            searching ? 'No files match your search' : 'This folder is empty',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: cs.onSurface.withValues(alpha: 0.45),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            searching
                ? 'Try a different keyword'
                : 'Upload files to get started',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: cs.onSurface.withValues(alpha: 0.3),
            ),
          ),
        ],
      ),
    ),
  );
}

Widget _driveSectionLabel(
  BuildContext context,
  String label,
  int count,
) {
  final cs = Theme.of(context).colorScheme;
  return Row(
    children: [
      Text(
        label,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: cs.onSurface.withValues(alpha: 0.45),
          fontWeight: FontWeight.w600,
          fontSize: 11,
          letterSpacing: 0.3,
        ),
      ),
      const SizedBox(width: 6),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.4),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          '$count',
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: cs.onSurface.withValues(alpha: 0.4),
            fontSize: 10,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    ],
  );
}

Widget _driveItemSections(
  BuildContext context, {
  required List<DriveFile> folders,
  required List<DriveFile> files,
  required Widget Function(DriveFile file) buildCard,
}) {
  return ListView(
    shrinkWrap: true,
    physics: const NeverScrollableScrollPhysics(),
    padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
    children: [
      if (folders.isNotEmpty) ...[
        _driveSectionLabel(context, 'Folders', folders.length),
        const SizedBox(height: 6),
        ...folders.map(buildCard),
      ],
      if (folders.isNotEmpty && files.isNotEmpty) const SizedBox(height: 16),
      if (files.isNotEmpty) ...[
        _driveSectionLabel(context, 'Files', files.length),
        const SizedBox(height: 6),
        ...files.map(buildCard),
      ],
    ],
  );
}

// ---------------------------------------------------------------------------
// Shared search field
// ---------------------------------------------------------------------------

class _DriveSearchField extends StatelessWidget {
  const _DriveSearchField({
    required this.controller,
    required this.onChanged,
    required this.hasQuery,
    required this.onClear,
  });

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final bool hasQuery;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: CustomTextField(
        controller: controller,
        hintText: 'Search files...',
        showLeadingIcon: true,
        leadingIcon: CupertinoIcons.search,
        fillColor: cs.primary.withValues(alpha: 0.05),
        onChanged: onChanged,
        suffix: hasQuery
            ? InkWell(
                onTap: onClear,
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Icon(
                    Icons.close_rounded,
                    size: 16,
                    color: cs.onSurface.withValues(alpha: 0.4),
                  ),
                ),
              )
            : null,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Shared FAB column (refresh + add)
// ---------------------------------------------------------------------------

class _DriveFabColumn extends StatelessWidget {
  const _DriveFabColumn({
    required this.isRefreshing,
    required this.isLoading,
    required this.onRefresh,
    required this.isUploading,
    required this.showAdd,
    required this.onAdd,
  });

  final bool isRefreshing;
  final bool isLoading;
  final VoidCallback onRefresh;
  final bool isUploading;
  final bool showAdd;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        FloatingActionButton.small(
          heroTag: 'drive_refresh_fab',
          onPressed: (isRefreshing || isLoading) ? null : onRefresh,
          backgroundColor: cs.surfaceContainerHighest,
          foregroundColor: cs.onSurface,
          elevation: 2,
          child: isRefreshing
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: cs.primary,
                  ),
                )
              : const Icon(Icons.refresh_rounded, size: 20),
        ),
        if (showAdd) ...[
          const SizedBox(height: 12),
          FloatingActionButton(
            heroTag: 'drive_add_fab',
            onPressed: isUploading ? null : onAdd,
            backgroundColor: cs.primary,
            foregroundColor: cs.onPrimary,
            child: isUploading
                ? const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(
                      color: Colors.white,
                      strokeWidth: 2.5,
                    ),
                  )
                : const Icon(Icons.add),
          ),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Shared add sheet
// ---------------------------------------------------------------------------

void _showDriveAddSheet(
  BuildContext context, {
  required VoidCallback onUpload,
  required VoidCallback onNewFolder,
}) {
  final cs = Theme.of(context).colorScheme;
  showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) {
      return Container(
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 12),
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: cs.onSurface.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                child: Column(
                  children: [
                    _OptionTile(
                      icon: Icons.cloud_upload_rounded,
                      label: 'Upload File',
                      subtitle: 'PDF, DOCX, ZIP, images & more',
                      color: cs.primary,
                      onTap: () {
                        Navigator.pop(sheetContext);
                        onUpload();
                      },
                    ),
                    const SizedBox(height: 8),
                    _OptionTile(
                      icon: Icons.create_new_folder_rounded,
                      label: 'New Folder',
                      subtitle: 'Organize files into folders',
                      color: cs.tertiary,
                      onTap: () {
                        Navigator.pop(sheetContext);
                        onNewFolder();
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

// ---------------------------------------------------------------------------
// Root page
// ---------------------------------------------------------------------------

/// Full-screen browser for one firm-connected Google Drive account (mobile).
/// Mirrors the desktop/web Drive browser: My Drive / Shared with me / Trash,
/// search, upload, create folder, rename, trash, restore, delete-forever, and
/// an inline PDF/image preview in the details sheet.
///
/// Folder navigation matches the local File Manager: tapping a folder pushes
/// a full-screen [_DriveFolderPage] onto the navigator (and deeper folders
/// push another one), instead of swapping the list in place.
class DriveFileManagerPhone extends StatefulWidget {
  const DriveFileManagerPhone({
    super.key,
    required this.email,
    this.displayName = '',
  });

  final String email;
  final String displayName;

  @override
  State<DriveFileManagerPhone> createState() => _DriveFileManagerPhoneState();
}

class _DriveFileManagerPhoneState extends State<DriveFileManagerPhone>
    with _DriveBrowserActions {
  DriveView _view = DriveView.myDrive;
  List<DriveFile> _items = [];
  bool _loading = false;
  String? _error;
  bool _isUploading = false;
  bool _isRefreshing = false;
  String _searchQuery = '';
  final TextEditingController _searchCtrl = TextEditingController();
  DriveAccount? _account;

  @override
  String get driveEmail => widget.email;

  @override
  DriveView get driveView => _view;

  @override
  String? get driveParentId => null;

  @override
  bool get driveIsLoading => _loading;

  @override
  bool get driveIsUploading => _isUploading;

  @override
  void driveSetUploading(bool value) {
    if (mounted) setState(() => _isUploading = value);
  }

  @override
  bool get driveIsRefreshing => _isRefreshing;

  @override
  void driveSetRefreshing(bool value) {
    if (mounted) setState(() => _isRefreshing = value);
  }

  @override
  Future<void> driveReload({bool silent = false}) => _loadItems(silent: silent);

  @override
  Future<void> driveRefreshQuota() => _refreshQuota();

  /// Whether this user may see the Trash view of this Drive account. Trash
  /// exposes restore / delete-forever, so it stays editor-and-admin only —
  /// plain viewers never get the tab.
  bool get _canViewTrash =>
      GoogleDriveService.instance.canManageTrash(widget.email);

  @override
  void initState() {
    super.initState();
    _account = GoogleDriveService.instance.accountFor(widget.email);
    final cached = GoogleDriveService.instance.getCachedFiles(
      widget.email,
      view: _view,
      parentId: null,
    );
    if (cached != null) {
      _items = cached;
      _loading = false;
    }
    GoogleDriveService.instance.accountsRevision.addListener(
      _onAccountsChanged,
    );
    // Drive UI is open — quota polls run at the fast cadence while here.
    // Owned by this root page only; folder pages must not toggle it.
    GoogleDriveService.instance.setDriveUiActive(true);
    unawaited(_loadItems());
    unawaited(_refreshQuota());
  }

  @override
  void dispose() {
    GoogleDriveService.instance.accountsRevision.removeListener(
      _onAccountsChanged,
    );
    GoogleDriveService.instance.setDriveUiActive(false);
    _searchCtrl.dispose();
    super.dispose();
  }

  /// Pops this page and everything pushed on top of it (folder pages).
  void _closeBrowser() {
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context);
    if (route != null) navigator.popUntil((r) => r == route);
    navigator.pop();
  }

  /// If an admin disconnects this account while someone is browsing it,
  /// leave the Drive browser entirely instead of showing a dead browser.
  /// Deferred to the end of the frame because the revision notifier can fire
  /// during a build.
  void _onAccountsChanged() {
    final acc = GoogleDriveService.instance.accountFor(widget.email);
    if (!mounted) return;
    if (acc == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ToastService.show(
          'This Drive account was disconnected',
          type: ToastType.error,
        );
        _closeBrowser();
      });
      return;
    }
    setState(() => _account = acc);
    // Access revoked mid-session: leave Trash (or the page entirely) when
    // the signed-in user can no longer see it.
    final lostAll =
        !driveIsAdmin &&
        acc.permissionForAny(GoogleDriveService.currentUserIdentities) == null;
    final inForbiddenTrash = _view == DriveView.bin && !_canViewTrash;
    if (lostAll || inForbiddenTrash) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (lostAll) {
          ToastService.show(
            'Your access to this Drive was removed',
            type: ToastType.error,
          );
          _closeBrowser();
        } else {
          _switchView(DriveView.myDrive);
        }
      });
    }
  }

  Future<void> _refreshQuota() async {
    final acc = GoogleDriveService.instance.accountFor(widget.email);
    if (acc == null) return;
    try {
      await GoogleDriveService.instance.refreshQuota(acc);
      if (!mounted) return;
      setState(
        () => _account = GoogleDriveService.instance.accountFor(widget.email),
      );
    } catch (_) {
      // Keep the last-known snapshot.
    }
  }

  void _switchView(DriveView v) {
    if (v == _view) return;
    // Trash is editor/admin-only (see _canViewTrash).
    if (v == DriveView.bin && !_canViewTrash) {
      ToastService.show(
        "You don't have access to the Drive trash",
        type: ToastType.error,
      );
      return;
    }
    final cached = GoogleDriveService.instance.getCachedFiles(
      widget.email,
      view: v,
      parentId: null,
    );
    setState(() {
      _view = v;
      _items = cached ?? [];
      _loading = cached == null;
      _error = null;
      _searchQuery = '';
      _searchCtrl.clear();
    });
    unawaited(_loadItems());
  }

  Future<void> _loadItems({bool silent = false}) async {
    final cached = GoogleDriveService.instance.getCachedFiles(
      widget.email,
      view: _view,
      parentId: null,
    );
    if (cached != null) {
      if (mounted) {
        driveWarmChildCounts(cached);
        setState(() {
          _items = cached;
          _loading = false;
          _error = null;
        });
      }
    } else if (!silent) {
      if (mounted && !_loading) {
        setState(() => _loading = true);
      }
    }
    try {
      final files = await GoogleDriveService.instance.listFiles(
        widget.email,
        view: _view,
        parentId: null,
      );
      if (!mounted) return;
      driveWarmChildCounts(files);
      setState(() {
        _items = files;
        _loading = false;
        _error = null;
      });
    } on DriveException catch (e) {
      if (!mounted) return;
      if (silent) {
        ToastService.show(
          'Could not refresh Google Drive',
          type: ToastType.error,
        );
        return;
      }
      setState(() {
        _loading = false;
        _error = e.cancelled
            ? null
            : e.friendlyMessage(isDriveAdmin: driveIsAdmin);
      });
      // Reconnecting is an admin-only action; non-admins see the
      // "contact your firm admin" error above instead.
      if (e.needsReauth && driveIsAdmin) await driveHandleNeedsReauth();
    } catch (_) {
      if (!mounted) return;
      if (silent) {
        ToastService.show(
          'Could not refresh Google Drive',
          type: ToastType.error,
        );
        return;
      }
      setState(() {
        _loading = false;
        _error = 'Could not load Google Drive files.';
      });
    }
  }

  /// Pushes a full-screen page for the tapped folder — the Drive equivalent
  /// of the local File Manager's subfolder page. Deeper folders push another
  /// page, so the system back button walks back up level by level.
  void _openFolder(DriveFile folder) {
    // listFiles() only supports children-by-parent inside My Drive; the
    // "Shared with me" and Trash queries ignore parentId, so those views are
    // flat lists and folders in them can't be opened.
    if (_view != DriveView.myDrive) {
      ToastService.show("Folders can't be opened from this view");
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _DriveFolderPage(
          email: widget.email,
          folderId: folder.id,
          folderName: folder.name,
        ),
      ),
    );
  }

  // ── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    var items = _items;
    if (_searchQuery.isNotEmpty) {
      final q = _searchQuery.toLowerCase();
      items = items.where((f) => f.name.toLowerCase().contains(q)).toList();
    }
    final folders = items.where((f) => f.isFolder).toList();
    final files = items.where((f) => !f.isFolder).toList();
    final isTrash = _view == DriveView.bin;

    return PhoneScaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        leading: const AppBackButton(),
        backgroundColor: cs.surface,
        elevation: 0,
        title: Align(
          alignment: Alignment.centerRight,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.displayName.isNotEmpty
                    ? widget.displayName
                    : widget.email,
                style: textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: cs.onSurface,
                ),
              ),
              Text(
                widget.displayName.isNotEmpty ? widget.email : 'Google Drive',
                style: textTheme.bodySmall?.copyWith(
                  color: cs.onSurface.withValues(alpha: 0.5),
                ),
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: _DriveStorageSection(account: _account),
      body: GestureDetector(
        onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
        behavior: HitTestBehavior.opaque,
        child: ListView(
          padding: const EdgeInsets.only(top: 10, bottom: 100),
          children: [
            _DriveSearchField(
              controller: _searchCtrl,
              onChanged: (v) => setState(() => _searchQuery = v),
              hasQuery: _searchQuery.isNotEmpty,
              onClear: () => setState(() {
                _searchQuery = '';
                _searchCtrl.clear();
              }),
            ),
            const SizedBox(height: 12),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  const SizedBox(width: 20),
                  FilterChipWidget(
                    label: 'Files',
                    isSelected: _view == DriveView.myDrive,
                    onTap: () => _switchView(DriveView.myDrive),
                  ),
                  const SizedBox(width: 8),
                  FilterChipWidget(
                    label: 'Shared with me',
                    isSelected: _view == DriveView.sharedWithMe,
                    onTap: () => _switchView(DriveView.sharedWithMe),
                  ),
                  if (_canViewTrash) ...[
                    const SizedBox(width: 8),
                    FilterChipWidget(
                      label: 'Trash',
                      isSelected: _view == DriveView.bin,
                      onTap: () => _switchView(DriveView.bin),
                    ),
                  ],
                  const SizedBox(width: 20),
                ],
              ),
            ),
            const SizedBox(height: 16),
            if (isTrash) ...[
              Container(
                width: double.infinity,
                margin: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 4,
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: Colors.red.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 16,
                      color: Colors.red.withValues(alpha: 0.6),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Files in trash will be permanently deleted by Google after 30 days',
                        style: textTheme.bodySmall?.copyWith(
                          color: Colors.red.withValues(alpha: 0.7),
                          fontSize: 11,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],
            _buildBody(folders, files),
          ],
        ),
      ),
      floatingActionButton: MediaQuery.of(context).viewInsets.bottom > 0
          ? null
          : _DriveFabColumn(
              isRefreshing: _isRefreshing,
              isLoading: _loading,
              onRefresh: () => unawaited(driveRefresh()),
              isUploading: _isUploading,
              showAdd: _view == DriveView.myDrive && driveCanEdit,
              onAdd: driveShowAddSheet,
            ),
    );
  }

  Widget _buildBody(List<DriveFile> folders, List<DriveFile> files) {
    if (_loading) return _driveLoadingBody(context);
    final error = _error;
    if (error != null) {
      return _driveErrorBody(context, error, () => unawaited(_loadItems()));
    }
    if (folders.isEmpty && files.isEmpty) {
      return _driveEmptyBody(context, searching: _searchQuery.isNotEmpty);
    }
    return _driveItemSections(
      context,
      folders: folders,
      files: files,
      buildCard: _buildCard,
    );
  }

  Widget _buildCard(DriveFile f) {
    final cs = Theme.of(context).colorScheme;
    final type = _typeOf(f);

    return FileManagerItemCard(
      itemName: f.name,
      isFolder: f.isFolder,
      isPredefined: true,
      isTrash: f.trashed,
      isSelected: false,
      childCount: f.isFolder ? driveChildCount(f.id) : 0,
      icon: _iconFor(type),
      iconColor: _colorFor(type, cs),
      typeSubtitle: f.isFolder
          ? 'Folder'
          : '${_typeLabel(type)} · ${_formatBytes(f.sizeBytes)}',
      relativeDate: _formatRelativeDate(f.modifiedTime),
      date: _formatDate(f.modifiedTime),
      trashOpacity: 1,
      permissionType: null,
      isTrashMode: _view == DriveView.bin,
      customMenuActions: driveMenuActions(f),
      onTap: () => f.isFolder
          ? _openFolder(f)
          : _showDriveFileDetails(context, email: widget.email, file: f),
      onMenuAction: (value) => driveOnMenuAction(value, f),
    );
  }
}

// ---------------------------------------------------------------------------
// Folder page – pushed when a folder is tapped (mirrors the local File
// Manager's _FileManagerSubfolderPage)
// ---------------------------------------------------------------------------

/// Full-screen listing of one Drive folder. Only ever opened from the My
/// Drive view — the service's "Shared with me" / Trash queries ignore
/// parentId, so folders in those views are not browsable. Tapping a nested
/// folder pushes another [_DriveFolderPage].
class _DriveFolderPage extends StatefulWidget {
  const _DriveFolderPage({
    required this.email,
    required this.folderId,
    required this.folderName,
  });

  final String email;
  final String folderId;
  final String folderName;

  @override
  State<_DriveFolderPage> createState() => _DriveFolderPageState();
}

class _DriveFolderPageState extends State<_DriveFolderPage>
    with _DriveBrowserActions {
  List<DriveFile> _items = [];
  bool _loading = false;
  String? _error;
  bool _isUploading = false;
  bool _isRefreshing = false;
  String _searchQuery = '';
  final TextEditingController _searchCtrl = TextEditingController();
  DriveAccount? _account;

  @override
  String get driveEmail => widget.email;

  @override
  DriveView get driveView => DriveView.myDrive;

  @override
  String? get driveParentId => widget.folderId;

  @override
  bool get driveIsLoading => _loading;

  @override
  bool get driveIsUploading => _isUploading;

  @override
  void driveSetUploading(bool value) {
    if (mounted) setState(() => _isUploading = value);
  }

  @override
  bool get driveIsRefreshing => _isRefreshing;

  @override
  void driveSetRefreshing(bool value) {
    if (mounted) setState(() => _isRefreshing = value);
  }

  @override
  Future<void> driveReload({bool silent = false}) => _loadItems(silent: silent);

  @override
  Future<void> driveRefreshQuota() => _refreshQuota();

  @override
  void initState() {
    super.initState();
    _account = GoogleDriveService.instance.accountFor(widget.email);
    final cached = GoogleDriveService.instance.getCachedFiles(
      widget.email,
      view: DriveView.myDrive,
      parentId: widget.folderId,
    );
    if (cached != null) {
      _items = cached;
      _loading = false;
    }
    GoogleDriveService.instance.accountsRevision.addListener(
      _onAccountsChanged,
    );
    // NOTE: setDriveUiActive is owned by the root DriveFileManagerPhone page.
    // Do not toggle it here — this page's dispose would switch quota polling
    // back to the slow cadence while the root browser is still open.
    unawaited(_loadItems());
    unawaited(_refreshQuota());
  }

  @override
  void dispose() {
    GoogleDriveService.instance.accountsRevision.removeListener(
      _onAccountsChanged,
    );
    _searchCtrl.dispose();
    super.dispose();
  }

  /// The root browser owns the disconnect toast and closing the whole stack;
  /// this is only a fallback in case this page is still on top of the
  /// navigator when the frame ends. Deferred to the end of the frame because
  /// the revision notifier can fire during a build.
  void _onAccountsChanged() {
    final acc = GoogleDriveService.instance.accountFor(widget.email);
    if (!mounted) return;
    if (acc == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      });
      return;
    }
    setState(() => _account = acc);
    final lostAll =
        !driveIsAdmin &&
        acc.permissionForAny(GoogleDriveService.currentUserIdentities) == null;
    if (lostAll) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      });
    }
  }

  Future<void> _refreshQuota() async {
    final acc = GoogleDriveService.instance.accountFor(widget.email);
    if (acc == null) return;
    try {
      await GoogleDriveService.instance.refreshQuota(acc);
      if (!mounted) return;
      setState(
        () => _account = GoogleDriveService.instance.accountFor(widget.email),
      );
    } catch (_) {
      // Keep the last-known snapshot.
    }
  }

  Future<void> _loadItems({bool silent = false}) async {
    final cached = GoogleDriveService.instance.getCachedFiles(
      widget.email,
      view: DriveView.myDrive,
      parentId: widget.folderId,
    );
    if (cached != null) {
      if (mounted) {
        driveWarmChildCounts(cached);
        setState(() {
          _items = cached;
          _loading = false;
          _error = null;
        });
      }
    } else if (!silent) {
      if (mounted && !_loading) {
        setState(() => _loading = true);
      }
    }
    try {
      final files = await GoogleDriveService.instance.listFiles(
        widget.email,
        view: DriveView.myDrive,
        parentId: widget.folderId,
      );
      if (!mounted) return;
      driveWarmChildCounts(files);
      setState(() {
        _items = files;
        _loading = false;
        _error = null;
      });
    } on DriveException catch (e) {
      if (!mounted) return;
      if (silent) {
        ToastService.show(
          'Could not refresh Google Drive',
          type: ToastType.error,
        );
        return;
      }
      setState(() {
        _loading = false;
        _error = e.cancelled
            ? null
            : e.friendlyMessage(isDriveAdmin: driveIsAdmin);
      });
      if (e.needsReauth && driveIsAdmin) await driveHandleNeedsReauth();
    } catch (_) {
      if (!mounted) return;
      if (silent) {
        ToastService.show(
          'Could not refresh Google Drive',
          type: ToastType.error,
        );
        return;
      }
      setState(() {
        _loading = false;
        _error = 'Could not load Google Drive files.';
      });
    }
  }

  /// Deeper folders push another folder page, exactly like the local File
  /// Manager's subfolder page does.
  void _openFolder(DriveFile folder) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _DriveFolderPage(
          email: widget.email,
          folderId: folder.id,
          folderName: folder.name,
        ),
      ),
    );
  }

  // ── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    var items = _items;
    if (_searchQuery.isNotEmpty) {
      final q = _searchQuery.toLowerCase();
      items = items.where((f) => f.name.toLowerCase().contains(q)).toList();
    }
    final folders = items.where((f) => f.isFolder).toList();
    final files = items.where((f) => !f.isFolder).toList();

    return PhoneScaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        leading: const AppBackButton(),
        backgroundColor: cs.surface,
        elevation: 0,
        title: Align(
          alignment: Alignment.centerRight,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.folderName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: cs.onSurface,
                ),
              ),
              Text(
                widget.email,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodySmall?.copyWith(
                  color: cs.onSurface.withValues(alpha: 0.5),
                ),
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: _DriveStorageSection(account: _account),
      body: GestureDetector(
        onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
        behavior: HitTestBehavior.opaque,
        child: ListView(
          padding: const EdgeInsets.only(top: 10, bottom: 100),
          children: [
            _DriveSearchField(
              controller: _searchCtrl,
              onChanged: (v) => setState(() => _searchQuery = v),
              hasQuery: _searchQuery.isNotEmpty,
              onClear: () => setState(() {
                _searchQuery = '';
                _searchCtrl.clear();
              }),
            ),
            const SizedBox(height: 16),
            _buildBody(folders, files),
          ],
        ),
      ),
      floatingActionButton: MediaQuery.of(context).viewInsets.bottom > 0
          ? null
          : _DriveFabColumn(
              isRefreshing: _isRefreshing,
              isLoading: _loading,
              onRefresh: () => unawaited(driveRefresh()),
              isUploading: _isUploading,
              showAdd: driveCanEdit,
              onAdd: driveShowAddSheet,
            ),
    );
  }

  Widget _buildBody(List<DriveFile> folders, List<DriveFile> files) {
    if (_loading) return _driveLoadingBody(context);
    final error = _error;
    if (error != null) {
      return _driveErrorBody(context, error, () => unawaited(_loadItems()));
    }
    if (folders.isEmpty && files.isEmpty) {
      return _driveEmptyBody(context, searching: _searchQuery.isNotEmpty);
    }
    return _driveItemSections(
      context,
      folders: folders,
      files: files,
      buildCard: _buildCard,
    );
  }

  Widget _buildCard(DriveFile f) {
    final cs = Theme.of(context).colorScheme;
    final type = _typeOf(f);

    return FileManagerItemCard(
      itemName: f.name,
      isFolder: f.isFolder,
      isPredefined: true,
      isTrash: f.trashed,
      isSelected: false,
      childCount: f.isFolder ? driveChildCount(f.id) : 0,
      icon: _iconFor(type),
      iconColor: _colorFor(type, cs),
      typeSubtitle: f.isFolder
          ? 'Folder'
          : '${_typeLabel(type)} · ${_formatBytes(f.sizeBytes)}',
      relativeDate: _formatRelativeDate(f.modifiedTime),
      date: _formatDate(f.modifiedTime),
      trashOpacity: 1,
      permissionType: null,
      isTrashMode: false,
      customMenuActions: driveMenuActions(f),
      onTap: () => f.isFolder
          ? _openFolder(f)
          : _showDriveFileDetails(context, email: widget.email, file: f),
      onMenuAction: (value) => driveOnMenuAction(value, f),
    );
  }
}

// ---------------------------------------------------------------------------
// Drive Storage Section Widget
// ---------------------------------------------------------------------------

class _DriveStorageSection extends StatelessWidget {
  const _DriveStorageSection({required this.account});

  final DriveAccount? account;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final acc = account;
    final unknown = acc == null || (acc.totalBytes <= 0 && acc.usedBytes <= 0);
    final unlimited = !unknown && acc.totalBytes <= 0;
    final usedBytes = acc?.usedBytes ?? 0.0;
    final totalBytes = acc?.totalBytes ?? 0.0;
    final pct = unknown ? 0.0 : (acc.usageFraction ?? 0.0).clamp(0.0, 1.0);
    final freeBytes = (totalBytes - usedBytes).clamp(0.0, double.infinity);
    final pctDisplay = (pct * 100).toStringAsFixed(1);
    final isCritical = pct > 0.9;
    final isWarning = pct > 0.75 && !isCritical;
    final statusColor = isCritical
        ? const Color(0xFFEF4444)
        : isWarning
        ? const Color(0xFFF59E0B)
        : cs.primary;
    final barColors = isCritical
        ? const [Color(0xFFEF4444), Color(0xFFDC2626)]
        : isWarning
        ? const [Color(0xFFF59E0B), Color(0xFFD97706)]
        : [cs.primary.withValues(alpha: 0.7), cs.primary];

    return SafeArea(
      top: false,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
        decoration: BoxDecoration(
          color: cs.surface,
          border: Border(
            top: BorderSide(color: cs.outline.withValues(alpha: 0.8)),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: statusColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(Icons.cloud_outlined, size: 18, color: statusColor),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          unknown
                              ? 'Google Drive Storage'
                              : 'Google Drive ($pctDisplay% used)',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            fontSize: 11,
                            color: cs.onSurface,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        unknown
                            ? '—'
                            : unlimited
                            ? 'Unlimited free'
                            : '${_formatBytes(freeBytes)} free',
                        style: textTheme.bodySmall?.copyWith(
                          color: cs.onSurface.withValues(alpha: 0.45),
                          fontSize: 10,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: Container(
                      height: 6,
                      width: double.infinity,
                      color: cs.outlineVariant.withValues(alpha: 0.35),
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: pct,
                        child: Container(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(colors: barColors),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        unknown ? '0 B' : _formatBytes(usedBytes),
                        style: textTheme.bodySmall?.copyWith(
                          color: cs.onSurface.withValues(alpha: 0.35),
                          fontSize: 9,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      Text(
                        unknown
                            ? '—'
                            : unlimited
                            ? '∞'
                            : _formatBytes(totalBytes),
                        style: textTheme.bodySmall?.copyWith(
                          color: cs.onSurface.withValues(alpha: 0.35),
                          fontSize: 9,
                          fontWeight: FontWeight.w500,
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

// ---------------------------------------------------------------------------
// Shared Option Tile
// ---------------------------------------------------------------------------

class _OptionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String subtitle;
  final Color color;
  final VoidCallback onTap;

  const _OptionTile({
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest.withValues(alpha: 0.25),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.2)),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: color, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: tt.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: tt.bodySmall?.copyWith(
                        color: cs.onSurface.withValues(alpha: 0.45),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: cs.onSurface.withValues(alpha: 0.2),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Details sheet
// ---------------------------------------------------------------------------

void _showDriveFileDetails(
  BuildContext context, {
  required String email,
  required DriveFile file,
}) {
  final cs = Theme.of(context).colorScheme;
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: cs.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetContext) {
      return DraggableScrollableSheet(
        initialChildSize: 0.92,
        minChildSize: 0.3,
        maxChildSize: 0.92,
        expand: false,
        builder: (context, scrollController) {
          return SafeArea(
            child: _DriveFileDetailsSheet(
              email: email,
              file: file,
              scrollController: scrollController,
            ),
          );
        },
      );
    },
  );
}

class _DriveFileDetailsSheet extends StatefulWidget {
  const _DriveFileDetailsSheet({
    required this.email,
    required this.file,
    required this.scrollController,
  });

  final String email;
  final DriveFile file;
  final ScrollController scrollController;

  @override
  State<_DriveFileDetailsSheet> createState() => _DriveFileDetailsSheetState();
}

class _DriveFileDetailsSheetState extends State<_DriveFileDetailsSheet> {
  Uint8List? _bytes;
  bool _loadingBytes = false;
  String? _bytesError;
  String? _blobUrl;

  bool get _isPdf => _typeOf(widget.file) == _Type.pdf;
  bool get _isImage => _typeOf(widget.file) == _Type.image;
  bool get _needsBytes => _isPdf || _isImage;

  @override
  void initState() {
    super.initState();
    if (_needsBytes) unawaited(_loadBytes());
  }

  @override
  void dispose() {
    if (_blobUrl != null) platform_viewer.revokeBlobUrl(_blobUrl!);
    super.dispose();
  }

  Future<void> _loadBytes() async {
    final cached = GoogleDriveService.instance.getCachedFileBytes(
      widget.email,
      widget.file.id,
    );
    if (cached != null && cached.isNotEmpty) {
      _bytes = cached;
      if (kIsWeb && _isPdf) {
        _blobUrl = platform_viewer.createBlobUrlFromBytes(cached);
      }
      _loadingBytes = false;
      _bytesError = null;
      return;
    }

    setState(() {
      _loadingBytes = true;
      _bytesError = null;
    });
    try {
      final bytes = await GoogleDriveService.instance.downloadFile(
        email: widget.email,
        fileId: widget.file.id,
      );
      if (!mounted) return;
      setState(() {
        _bytes = bytes;
        if (kIsWeb && _isPdf) {
          _blobUrl = platform_viewer.createBlobUrlFromBytes(bytes);
        }
        _loadingBytes = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingBytes = false;
        _bytesError = 'Could not load this file from Google Drive.';
      });
    }
  }

  Future<void> _download() async {
    try {
      final bytes =
          _bytes ??
          await GoogleDriveService.instance.downloadFile(
            email: widget.email,
            fileId: widget.file.id,
          );
      if (!mounted) return;
      final result = await platform_viewer.downloadPdfBytes(
        bytes,
        widget.file.name,
      );
      if (!mounted) return;
      ToastService.show(
        result != null ? 'Download started' : 'Download failed',
        type: result != null ? ToastType.success : ToastType.error,
      );
    } catch (_) {
      if (!mounted) return;
      ToastService.show('Download failed', type: ToastType.error);
    }
  }

  Future<void> _openInDrive() async {
    final url = widget.file.webViewLink;
    if (url == null || url.isEmpty) return;
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final f = widget.file;
    final type = _typeOf(f);

    return SingleChildScrollView(
      controller: widget.scrollController,
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: cs.outlineVariant,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 24),
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: _colorFor(type, cs).withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  _iconFor(type),
                  color: _colorFor(type, cs),
                  size: 24,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      f.name,
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: cs.onSurface,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${_typeLabel(type)} · ${_formatBytes(f.sizeBytes)}',
                      style: textTheme.bodySmall?.copyWith(
                        color: cs.onSurface.withValues(alpha: 0.5),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          Row(
            children: [
              Icon(
                Icons.schedule_rounded,
                size: 16,
                color: cs.onSurface.withValues(alpha: 0.4),
              ),
              const SizedBox(width: 8),
              Text(
                'Modified: ',
                style: textTheme.bodySmall?.copyWith(
                  color: cs.onSurface.withValues(alpha: 0.5),
                  fontWeight: FontWeight.w500,
                ),
              ),
              Text(
                _formatDate(f.modifiedTime),
                style: textTheme.bodySmall?.copyWith(
                  color: cs.onSurface,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          if (f.ownerName != null && f.ownerName!.isNotEmpty) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Icon(
                  Icons.person_outline_rounded,
                  size: 16,
                  color: cs.onSurface.withValues(alpha: 0.4),
                ),
                const SizedBox(width: 8),
                Text(
                  'Owner: ',
                  style: textTheme.bodySmall?.copyWith(
                    color: cs.onSurface.withValues(alpha: 0.5),
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(
                  f.ownerName!,
                  style: textTheme.bodySmall?.copyWith(
                    color: cs.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 24),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _download,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: cs.primary,
                    foregroundColor: cs.onPrimary,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  icon: const Icon(Icons.download_rounded, size: 18),
                  label: const Text('Download'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _openInDrive,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: cs.primary,
                    side: BorderSide(color: cs.primary),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  label: const Text('Open in Drive'),
                ),
              ),
            ],
          ),
          if (_needsBytes) ...[
            const SizedBox(height: 24),
            Divider(color: cs.outline.withValues(alpha: 0.8)),
            const SizedBox(height: 16),
            Text(
              'Preview',
              style: textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: cs.onSurface,
              ),
            ),
            const SizedBox(height: 12),
            Container(
              height: 470,
              decoration: BoxDecoration(
                border: Border.all(color: cs.outline.withValues(alpha: 0.8)),
                borderRadius: BorderRadius.circular(12),
              ),
              clipBehavior: Clip.antiAlias,
              child: _buildPreview(cs),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPreview(ColorScheme cs) {
    if (_loadingBytes) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: cs.primary),
            const SizedBox(height: 12),
            Text(
              'Loading from Google Drive…',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.5),
              ),
            ),
          ],
        ),
      );
    }

    final error = _bytesError;
    if (error != null || _bytes == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline_rounded, size: 36, color: cs.error),
            const SizedBox(height: 10),
            Text(
              error ?? 'Could not load preview',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.5),
              ),
            ),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: _loadBytes,
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Try Again'),
            ),
          ],
        ),
      );
    }

    if (_isPdf) {
      return kIsWeb
          ? platform_viewer.buildWebPdfViewer(_blobUrl!)
          : SfPdfViewer.memory(
              _bytes!,
              canShowScrollHead: false,
              pageLayoutMode: PdfPageLayoutMode.continuous,
            );
    }

    // Image
    return InteractiveViewer(
      maxScale: 5.0,
      child: Center(child: Image.memory(_bytes!, fit: BoxFit.contain)),
    );
  }
}
