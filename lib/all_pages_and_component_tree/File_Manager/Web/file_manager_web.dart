import 'dart:async';
import '../../../Global/functions/case_folder_sync.dart';
import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:uuid/uuid.dart';
import 'package:rxdart/rxdart.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:avdok/services/globals.dart';
import 'package:avdok/models/firm_model.dart';
import 'package:avdok/database/database.dart';
import 'package:avdok/database/local_to_cloud.dart';
import 'package:avdok/services/supabase_storage_service.dart';
import 'package:avdok/services/google_drive_service.dart';
import 'package:avdok/Global/widgets/custom_textfield.dart';
import 'package:avdok/Global/toast/toast_service.dart';
import 'package:avdok/Global/Components/confirmation_dialog.dart';
import 'package:avdok/Global/Components/google_drive_waiting_dialog.dart';
import 'package:avdok/Global/functions/user_permission.dart';
import '../Common/new_floder_and_permission.dart'
    show NewFolderDialog, showManagePermissionsDialog, showNewFolderDialog;
import '../Common/file_manager_item_card.dart';
import '../Common/move_to_dialog.dart';
import '../Common/drive_permission.dart';
import 'package:avdok/Global/Components/permission_revoked_dialog.dart';
import 'package:avdok/Global/widgets/file_viewer.dart'
    show resolveStorageUrl, storageImageProvider, openFileViewer;
import 'package:avdok/Global/widgets/pdf_viewer.dart' show StoragePdfFrame;
import 'package:avdok/services/download_service.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:syncfusion_flutter_pdfviewer/pdfviewer.dart';
import '../../../Global/widgets/pdf_viewer_web.dart'
    if (dart.library.io) '../../../Global/widgets/pdf_viewer_native.dart'
    as platform_viewer;
import 'package:avdok/services/hierarchy.dart';

// ---------------------------------------------------------------------------
// Dummy data models
// ---------------------------------------------------------------------------

enum _FileType {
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

class _FileItem {
  final String id;
  final String name;
  final _FileType type;
  final double sizeBytes;
  final DateTime modifiedAt;
  final String parentId;
  final bool isPredefined;
  final bool isTrash;
  final String? fileUrl;

  /// True for entries browsed straight from a connected Google Drive account.
  final bool isDrive;

  /// webViewLink that opens the entry on drive.google.com.
  final String? openInDriveUrl;

  /// Owner display name (Google Drive only).
  final String? ownerLabel;

  const _FileItem({
    required this.id,
    required this.name,
    required this.type,
    required this.sizeBytes,
    required this.modifiedAt,
    required this.parentId,
    this.isPredefined = false,
    this.isTrash = false,
    this.fileUrl,
    this.isDrive = false,
    this.openInDriveUrl,
    this.ownerLabel,
  });

  bool get isFolder => type == _FileType.folder;
}

// ---------------------------------------------------------------------------
// Quick-access category
// ---------------------------------------------------------------------------

enum _QuickCategory { allFiles, recent, documents, images, archives, trash }

// ---------------------------------------------------------------------------
// Dummy data
// ---------------------------------------------------------------------------

const String _rootId = 'root';
const String _trashId = 'trash';

// Constant UUIDs for predefined virtual folders
const String _predefinedEmployeesId = '00000000-0000-0000-0000-000000000001';
const String _predefinedClientsId = '00000000-0000-0000-0000-000000000002';
const String _predefinedCasesId = '00000000-0000-0000-0000-000000000003';

// ---------------------------------------------------------------------------
// Public entry point
// ---------------------------------------------------------------------------

void showFileManagerDialog(BuildContext context) {
  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (_) => const _FileManagerDialog(),
  );
}

// ---------------------------------------------------------------------------
// Utility functions
// ---------------------------------------------------------------------------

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
  final now = DateTime.now();
  final diff = now.difference(dt);
  if (diff.inDays == 0) return 'Today';
  if (diff.inDays == 1) return 'Yesterday';
  if (diff.inDays < 7) return '${diff.inDays} days ago';
  if (diff.inDays < 30) return '${diff.inDays ~/ 7} weeks ago';
  return _formatDate(dt);
}

IconData _iconForType(_FileType t) {
  return switch (t) {
    _FileType.folder => Icons.folder_rounded,
    _FileType.pdf => Icons.picture_as_pdf_rounded,
    _FileType.image => Icons.image_rounded,
    _FileType.document => Icons.article_rounded,
    _FileType.spreadsheet => Icons.table_chart_rounded,
    _FileType.video => Icons.play_circle_rounded,
    _FileType.audio => Icons.library_music_rounded,
    _FileType.archive => Icons.folder_zip_rounded,
    _FileType.code => Icons.code_rounded,
    _FileType.other => Icons.insert_drive_file_rounded,
  };
}

Color _colorForType(_FileType t, ColorScheme cs) {
  return switch (t) {
    _FileType.folder => const Color(0xFFF59E0B),
    _FileType.pdf => const Color(0xFFEF4444),
    _FileType.image => const Color(0xFF10B981),
    _FileType.document => const Color(0xFF3B82F6),
    _FileType.spreadsheet => const Color(0xFF22C55E),
    _FileType.video => const Color(0xFF8B5CF6),
    _FileType.audio => const Color(0xFFEC4899),
    _FileType.archive => const Color(0xFF78716C),
    _FileType.code => const Color(0xFF06B6D4),
    _FileType.other => cs.onSurface.withValues(alpha: 0.5),
  };
}

String _typeLabel(_FileType t) {
  return switch (t) {
    _FileType.folder => 'Folder',
    _FileType.pdf => 'PDF Document',
    _FileType.image => 'Image',
    _FileType.document => 'Document',
    _FileType.spreadsheet => 'Spreadsheet',
    _FileType.video => 'Video',
    _FileType.audio => 'Audio',
    _FileType.archive => 'Archive',
    _FileType.code => 'Source Code',
    _FileType.other => 'File',
  };
}

// ---------------------------------------------------------------------------
// Main dialog
// ---------------------------------------------------------------------------

class _FileManagerDialog extends StatefulWidget {
  const _FileManagerDialog();
  @override
  State<_FileManagerDialog> createState() => _FileManagerDialogState();
}

class _FileManagerDialogState extends State<_FileManagerDialog> {
  String _currentFolderId = _rootId;
  _FileItem? _selectedFile;
  _QuickCategory _activeCategory = _QuickCategory.allFiles;
  String _searchQuery = '';
  final TextEditingController _searchCtrl = TextEditingController();
  bool _isUploading = false;

  final List<({String id, String name})> _breadcrumbs = [
    (id: _rootId, name: 'All Files'),
  ];

  // ── Google Drive ──
  List<DriveAccount> _driveAccounts = [];
  bool _loadingDriveAccounts = false;
  bool _connectingDrive = false;
  final Set<String> _expandedDriveEmails = {};

  DriveView? _driveView;
  String? _driveBrowseEmail;
  String? _driveFolderId; // null → My Drive root
  List<_FileItem> _driveItems = [];
  bool _driveLoading = false;
  bool _driveCreatingFolder = false;
  bool _driveUploading = false;
  bool _driveRefreshing = false;
  String? _driveError;
  final List<({String id, String name})> _driveTrail = [];

  // ── Real data from Drift streams ──
  final AppDatabase _db = AppDatabase.instance;
  StreamSubscription? _combinedSub;

  List<FileManagerData> _fileManagerRows = [];
  List<AppUser> _employees = [];
  List<Client> _clients = [];
  List<Case> _cases = [];
  // Partial sync: cases that files are filed under come onto the device.
  final _caseFolders = CaseFolderSync();
  Set<String> _visibleTabIds = {};
  Permission? _casePermission;
  Permission? _clientPermission;
  Permission? _employeePermission;

  // Previous permission state for detecting permission revocation
  bool _permissionsInitialized = false;
  Set<String>? _prevVisibleTabIds;
  Permission? _prevCasePermission;
  Permission? _prevClientPermission;
  Permission? _prevEmployeePermission;
  String? _prevFmPermissionHash; // hash of file_manager.permission columns
  bool _justUpdatedPermissions =
      false; // skip dialog after own permission change

  @override
  void initState() {
    super.initState();
    _setupStreams();
    // Live account changes from Supabase (other members connecting,
    // refreshing quota or removing a Drive account) refresh the dialog too.
    // All of this is skipped while the Drive feature is switched off for
    // this release — see [GoogleDriveService.featureEnabled].
    if (GoogleDriveService.featureEnabled) {
      GoogleDriveService.instance.accountsRevision.addListener(
        _syncDriveFromService,
      );
      // Drive UI is open — quota polls run at the fast cadence while here.
      GoogleDriveService.instance.setDriveUiActive(true);
      unawaited(_loadDriveAccounts());
    }
  }

  void _setupStreams() {
    _combinedSub?.cancel();
    final firmId = Globals.firmDetails?.id;

    // File manager rows for current firm (non-deleted)
    // Include rows with null firmId for backward compatibility
    final fmQuery = _db.select(_db.fileManager)
      ..where((t) => t.rowDeleted.equals(false));
    if (firmId != null) {
      fmQuery.where((t) => t.firmId.equals(firmId) | t.firmId.isNull());
    }

    // Employees of the firm
    Stream<List<AppUser>> empStream;
    Stream<List<Client>> clientStream;
    Stream<List<Case>> caseStream;

    if (firmId != null) {
      empStream =
          (_db.select(_db.appUsers)
                ..where(
                  (t) =>
                      t.firmId.equals(firmId) &
                      t.rowDeleted.equals(false) &
                      t.terminated.equals(false),
                )
                ..orderBy([(t) => OrderingTerm.asc(t.name)]))
              .watch();

      clientStream =
          (_db.select(_db.clients)
                ..where(
                  (t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false),
                )
                ..orderBy([(t) => OrderingTerm.asc(t.name)]))
              .watch();

      caseStream =
          (_db.select(_db.cases)
                ..where(
                  (t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false),
                )
                ..orderBy([(t) => OrderingTerm.asc(t.caseNumber)]))
              .watch();
    } else {
      empStream = Stream<List<AppUser>>.value([]);
      clientStream = Stream<List<Client>>.value([]);
      caseStream = Stream<List<Case>>.value([]);
    }

    // Data streams combined
    final dataStream = CombineLatestStream.combine4(
      fmQuery.watch(),
      empStream,
      clientStream,
      caseStream,
      (rows, users, clients, cases) => (
        fileManagerRows: rows,
        employees: users,
        clients: clients,
        cases: cases,
      ),
    );

    // Permission streams combined (watches permissions table in real-time)
    final permStream = CombineLatestStream.combine4(
      watchVisibleTabIds(),
      watchUserPermission('cases'),
      watchUserPermission('clients'),
      watchUserPermission('users_employees'),
      (tabIds, casePerm, clientPerm, empPerm) => (
        visibleTabIds: tabIds,
        casePermission: casePerm,
        clientPermission: clientPerm,
        employeePermission: empPerm,
      ),
    );

    // Merge data + permission streams so everything updates atomically
    _combinedSub =
        CombineLatestStream.combine2(
          dataStream,
          permStream,
          (data, perm) => (
            fileManagerRows: data.fileManagerRows,
            employees: data.employees,
            clients: data.clients,
            cases: data.cases,
            visibleTabIds: perm.visibleTabIds,
            casePermission: perm.casePermission,
            clientPermission: perm.clientPermission,
            employeePermission: perm.employeePermission,
          ),
        ).listen((result) {
          if (!mounted) return;

          // Compute hash of file_manager.permission columns for change detection
          final fmPermHash = result.fileManagerRows
              .map((r) => '${r.id}:${r.permission ?? ''}')
              .join('|');

          // Detect permission changes (skip first emission). Admins always bypass
          // — they manage permissions and should not see a revocation dialog.
          if (_permissionsInitialized &&
              !_isAdmin &&
              !_justUpdatedPermissions) {
            final permChanged =
                result.visibleTabIds != _prevVisibleTabIds ||
                result.casePermission != _prevCasePermission ||
                result.clientPermission != _prevClientPermission ||
                result.employeePermission != _prevEmployeePermission ||
                fmPermHash != _prevFmPermissionHash;

            if (permChanged) {
              // Capture context before async gap
              final ctx = context;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) {
                  PermissionRevokedDialog.show(
                    ctx,
                    onReload: () {
                      if (mounted) {
                        // Treat the next stream emission as the initial snapshot
                        // so the permission-change detector doesn't fire a false
                        // positive and re-show this dialog.
                        _permissionsInitialized = false;
                        _setupStreams();
                      }
                    },
                  );
                }
              });
              return; // Don't update state — dialog will navigate away
            }
          }

          _caseFolders.ensureCasesOf(result.fileManagerRows, [
            result.fileManagerRows.map((r) => r.id),
            result.clients.map((c) => c.id),
            result.employees.map((e) => e.id),
            result.cases.map((c) => c.id),
          ]);
          setState(() {
            _fileManagerRows = result.fileManagerRows;
            _employees = result.employees;
            _clients = result.clients;
            _cases = result.cases;
            _visibleTabIds = result.visibleTabIds;
            _casePermission = result.casePermission;
            _clientPermission = result.clientPermission;
            _employeePermission = result.employeePermission;
          });

          // Store permission state for next comparison
          _prevVisibleTabIds = result.visibleTabIds;
          _prevCasePermission = result.casePermission;
          _prevClientPermission = result.clientPermission;
          _prevEmployeePermission = result.employeePermission;
          _prevFmPermissionHash = fmPermHash;
          _permissionsInitialized = true;
          _justUpdatedPermissions = false;
        });
  }

  @override
  void dispose() {
    GoogleDriveService.instance.accountsRevision.removeListener(
      _syncDriveFromService,
    );
    GoogleDriveService.instance.setDriveUiActive(false);
    _disposeDrivePreview();
    _searchCtrl.dispose();
    _combinedSub?.cancel();
    super.dispose();
  }

  // ── Data helpers ─────────────────────────────────────────────────────────

  /// Collect all file items from across the entire tree (uploaded + predefined).
  List<_FileItem> _allFiles({bool includeTrash = false}) {
    final all = <_FileItem>[];
    // Uploaded files from all folders (filtered by parent folder permission)
    var rows = _fileManagerRows.where((r) => r.folderOrFile == 'file');
    if (!includeTrash) {
      rows = rows.where((r) => !r.trash);
    }
    for (final r in rows) {
      // Only include if the parent folder is visible to the current user
      if (_isFileAccessible(r)) {
        all.add(_fmRowToItem(r, r.folderId ?? ''));
      }
    }
    // Employee predefined files (never trash, permission-filtered)
    if (_visibleTabIds.contains('users_employees')) {
      for (final emp in _employees) {
        if (emp.adharFilePath != null && emp.adharFilePath!.isNotEmpty) {
          all.add(
            _FileItem(
              id: 'predefined_emp_${emp.id}_adhar',
              name: '${emp.name} - Aadhaar Card',
              type: _typeFromUrl(emp.adharFilePath!),
              sizeBytes: emp.adharFilePathSize ?? 0,
              modifiedAt: emp.updatedAt ?? emp.createdAt,
              parentId: 'emp_${emp.id}',
              isPredefined: true,
              fileUrl: emp.adharFilePath,
            ),
          );
        }
        if (emp.enrolementFilePath != null &&
            emp.enrolementFilePath!.isNotEmpty) {
          all.add(
            _FileItem(
              id: 'predefined_emp_${emp.id}_enrolement',
              name: '${emp.name} - Enrolment Certificate',
              type: _typeFromUrl(emp.enrolementFilePath!),
              sizeBytes: emp.enrolementFilePathSize ?? 0,
              modifiedAt: emp.updatedAt ?? emp.createdAt,
              parentId: 'emp_${emp.id}',
              isPredefined: true,
              fileUrl: emp.enrolementFilePath,
            ),
          );
        }
      }
    }
    // Case predefined files (never trash, permission-filtered)
    if (_visibleTabIds.contains('cases')) {
      for (final c in _filteredCases()) {
        if (c.finalOrderJudgementFile != null &&
            c.finalOrderJudgementFile!.isNotEmpty) {
          all.add(
            _FileItem(
              id: 'predefined_case_${c.id}_judgment',
              name: '${c.caseNumber ?? 'N/A'} - Final Order / Judgement',
              type: _typeFromUrl(c.finalOrderJudgementFile!),
              sizeBytes: c.finalOrderJudgementFileSize ?? 0,
              modifiedAt: c.updatedAt ?? c.createdAt,
              parentId: 'case_${c.id}',
              isPredefined: true,
              fileUrl: c.finalOrderJudgementFile,
            ),
          );
        }
      }
    }
    return all;
  }

  /// Whether the current user is an admin (sees everything).
  bool get _isAdmin =>
      Globals.userDetails?.admin == true ||
      Globals.userDetails?.adminAdvocate == true ||
      Globals.userDetails?.designationId == null;

  /// Whether the current user can view all cases (admin or has canViewAll).
  bool get _canViewAllCases =>
      _isAdmin || (_casePermission?.hasCanViewAll ?? false);

  /// Build a set of all subordinate user IDs (direct and indirect) for a given user.
  Set<String> _getAllSubordinateIds(String userId) {
    final Set<String> subordinateIds = {};
    final List<String> queue = [userId];
    while (queue.isNotEmpty) {
      final currentId = queue.removeLast();
      final directSubordinates = _employees.where(
        (u) => !u.rowDeleted && u.managerIdList.contains(currentId),
      );
      for (final subordinate in directSubordinates) {
        if (!subordinateIds.contains(subordinate.id)) {
          subordinateIds.add(subordinate.id);
          queue.add(subordinate.id);
        }
      }
    }
    return subordinateIds;
  }

  /// Returns only the cases visible to the current user based on canViewAll permission.
  List<Case> _filteredCases() {
    if (_canViewAllCases) return _cases;
    final currentUserId = Globals.userDetails?.userId;
    if (currentUserId == null) return [];
    final visibleUserIds = {
      currentUserId,
      ..._getAllSubordinateIds(currentUserId),
    };
    return _cases.where((c) {
      return visibleUserIds.contains(c.applicantAdvocateId) ||
          visibleUserIds.contains(c.respondentAdvocateId);
    }).toList();
  }

  /// Whether the upload/new-folder buttons should be shown in the current folder.
  /// Returns false when inside a predefined folder without can_create permission.
  bool _canUploadInCurrentFolder() {
    // Inside Cases folder or a specific case sub-folder
    if (_currentFolderId == _predefinedCasesId ||
        _currentFolderId.startsWith('case_')) {
      if (_isAdmin) return true;
      return _casePermission?.hasCanCreate ?? false;
    }
    // Inside Clients folder or a specific client sub-folder
    if (_currentFolderId == _predefinedClientsId ||
        _currentFolderId.startsWith('client_')) {
      if (_isAdmin) return true;
      return _clientPermission?.hasCanCreate ?? false;
    }
    // Inside Employees folder or a specific employee sub-folder
    if (_currentFolderId == _predefinedEmployeesId ||
        _currentFolderId.startsWith('emp_')) {
      if (_isAdmin) return true;
      return _employeePermission?.hasCanCreate ?? false;
    }
    // User-created folders: editors and managers can upload/create.
    if (_currentFolderId != _rootId) {
      final type = _getFolderPermissionType(_currentFolderId);
      return type == 'editor' || type == 'manager';
    }
    return true;
  }

  List<Map<String, String>> _parseFolderPermissions(String? permissionJson) {
    if (permissionJson == null || permissionJson.isEmpty) return [];

    try {
      final List<dynamic> decoded = jsonDecode(permissionJson);
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(
            (p) => {
              'user_id': p['user_id']?.toString() ?? '',
              'type': p['type']?.toString() ?? 'viewer',
            },
          )
          .where((p) => p['user_id']!.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  FileManagerData? _getFolderRowById(String? folderId) {
    if (folderId == null ||
        folderId.isEmpty ||
        folderId == _rootId ||
        folderId.startsWith('case_') ||
        folderId.startsWith('client_') ||
        folderId.startsWith('emp_') ||
        folderId.startsWith('predefined_')) {
      return null;
    }

    return _fileManagerRows.cast<FileManagerData?>().firstWhere(
      (r) => r?.id == folderId && r?.folderOrFile == 'folder',
      orElse: () => null,
    );
  }

  List<Map<String, String>> _buildDefaultRootFolderPermissionsForNonAdmin() {
    return _employees
        .where(
          (u) =>
              u.isUser == true &&
              u.rowDeleted == false &&
              u.terminated == false &&
              u.admin != true &&
              u.adminAdvocate != true &&
              u.designationId != null,
        )
        .map((u) => <String, String>{'user_id': u.id, 'type': 'viewer'})
        .toList();
  }

  List<Map<String, String>> _resolvePermissionsForNewFolder(
    List<Map<String, String>> requestedPermissions,
  ) {
    if (_isAdmin) return requestedPermissions;

    if (_currentFolderId == _rootId) {
      return _buildDefaultRootFolderPermissionsForNonAdmin();
    }

    final parentFolder = _getFolderRowById(_currentFolderId);
    final parentPermissions = _parseFolderPermissions(parentFolder?.permission);
    if (parentPermissions.isNotEmpty) {
      return parentPermissions;
    }

    return requestedPermissions;
  }

  /// Returns the current user's permission type for the given folder ID.
  /// One of: "viewer", "editor", "manager", or null (no permission / not found).
  String? _getFolderPermissionType(String? folderId) {
    if (_isAdmin) return 'manager';
    if (folderId == null) return null;

    final userId = Globals.userDetails?.id;
    if (userId == null) return null;

    final folder = _getFolderRowById(folderId);
    if (folder == null) return null;

    // No permission set → only admins can see (admin already returns above)
    if (folder.permission == null || folder.permission!.isEmpty) {
      return null;
    }

    final perms = _parseFolderPermissions(folder.permission);
    for (final p in perms) {
      if (p['user_id'] == userId) {
        return p['type'];
      }
    }

    return null;
  }

  /// Whether a user-created folder should be visible to the current user.
  /// Admins always see everything. For non-admins: null permission → hidden;
  /// otherwise the user must be in the permission list.
  bool _isFolderVisibleToUser(FileManagerData row) {
    if (_isAdmin) return true;
    if (row.permission == null || row.permission!.isEmpty) return false;
    final userId = Globals.userDetails?.id;
    if (userId == null) return false;
    final perms = _parseFolderPermissions(row.permission);
    return perms.any((p) => p['user_id'] == userId);
  }

  /// Whether a file is accessible to the current user based on its parent
  /// folder's permissions. Files at root (no folderId) are always accessible.
  /// Files inside predefined folders are filtered by _visibleTabIds.
  /// Files inside user-created folders require the user to be in the
  /// folder's permission list.
  bool _isFileAccessible(FileManagerData fileRow) {
    if (_isAdmin) return true;
    final folderId = fileRow.folderId;
    // Root-level files (no parent folder) are always accessible
    if (folderId == null || folderId.isEmpty || folderId == _rootId) {
      return true;
    }
    // Inside a predefined folder — check _visibleTabIds
    if (folderId == _predefinedEmployeesId) {
      return _visibleTabIds.contains('users_employees');
    }
    if (folderId == _predefinedClientsId) {
      return _visibleTabIds.contains('clients');
    }
    if (folderId == _predefinedCasesId) {
      return _visibleTabIds.contains('cases');
    }
    // Inside a specific predefined sub-folder (emp_, client_, case_)
    if (folderId.startsWith('emp_')) {
      return _visibleTabIds.contains('users_employees');
    }
    if (folderId.startsWith('client_')) {
      return _visibleTabIds.contains('clients');
    }
    if (folderId.startsWith('case_')) {
      return _visibleTabIds.contains('cases');
    }
    // Inside a user-created folder — look up the folder's permission row
    final folderRow = _fileManagerRows.cast<FileManagerData?>().firstWhere(
      (r) => r?.id == folderId && r?.folderOrFile == 'folder',
      orElse: () => null,
    );
    if (folderRow == null) return true; // folder not found, allow by default
    return _isFolderVisibleToUser(folderRow);
  }

  /// Build the virtual folder tree from real database data.
  List<_FileItem> _currentItems() {
    // ── Trash mode ──
    if (_activeCategory == _QuickCategory.trash) {
      var trashed = _fileManagerRows.where((r) => r.trash).toList();
      if (_searchQuery.isNotEmpty) {
        trashed = trashed
            .where(
              (r) => (r.fileName ?? r.folderName ?? '').toLowerCase().contains(
                _searchQuery.toLowerCase(),
              ),
            )
            .toList();
      }
      trashed.sort(
        (a, b) => (a.fileName ?? a.folderName ?? '').toLowerCase().compareTo(
          (b.fileName ?? b.folderName ?? '').toLowerCase(),
        ),
      );
      return trashed.map((r) => _fmRowToItem(r, _trashId)).toList();
    }

    final List<_FileItem> items = [];

    // ── Root level ──
    if (_currentFolderId == _rootId) {
      // Predefined folders (visibility based on user permissions)
      if (_visibleTabIds.contains('users_employees')) {
        items.add(
          _FileItem(
            id: _predefinedEmployeesId,
            name: 'Employees',
            type: _FileType.folder,
            sizeBytes: 0,
            modifiedAt: DateTime.now(),
            parentId: _rootId,
            isPredefined: true,
          ),
        );
      }
      if (_visibleTabIds.contains('clients')) {
        items.add(
          _FileItem(
            id: _predefinedClientsId,
            name: 'Clients',
            type: _FileType.folder,
            sizeBytes: 0,
            modifiedAt: DateTime.now(),
            parentId: _rootId,
            isPredefined: true,
          ),
        );
      }
      if (_visibleTabIds.contains('cases')) {
        items.add(
          _FileItem(
            id: _predefinedCasesId,
            name: 'Cases',
            type: _FileType.folder,
            sizeBytes: 0,
            modifiedAt: DateTime.now(),
            parentId: _rootId,
            isPredefined: true,
          ),
        );
      }

      // User-created folders at root (folderId == null or set to root)
      final rootFolders = _fileManagerRows.where(
        (r) =>
            r.folderOrFile == 'folder' &&
            (r.folderId == null ||
                r.folderId!.isEmpty ||
                r.folderId == _rootId) &&
            !r.trash &&
            _isFolderVisibleToUser(r),
      );
      for (final f in rootFolders) {
        items.add(_fmRowToItem(f, _rootId));
      }

      // User-uploaded files at root (folderId == null or set to root)
      final rootFiles = _fileManagerRows.where(
        (r) =>
            r.folderOrFile == 'file' &&
            !r.trash &&
            (r.folderId == null ||
                r.folderId!.isEmpty ||
                r.folderId == _rootId),
      );
      for (final f in rootFiles) {
        items.add(_fmRowToItem(f, _rootId));
      }
    }
    // ── Inside Employees predefined folder ──
    else if (_currentFolderId == _predefinedEmployeesId) {
      for (final emp in _employees) {
        items.add(
          _FileItem(
            id: 'emp_${emp.id}',
            name: emp.name ?? 'Unknown',
            type: _FileType.folder,
            sizeBytes: 0,
            modifiedAt: emp.updatedAt ?? emp.createdAt,
            parentId: _predefinedEmployeesId,
            isPredefined: true,
          ),
        );
      }
      // User-created folders inside Employees
      final empUserFolders = _fileManagerRows.where(
        (r) =>
            r.folderOrFile == 'folder' &&
            r.folderId == _predefinedEmployeesId &&
            !r.trash &&
            _isFolderVisibleToUser(r),
      );
      for (final f in empUserFolders) {
        items.add(_fmRowToItem(f, _currentFolderId));
      }
    }
    // ── Inside a specific employee sub-folder ──
    else if (_currentFolderId.startsWith('emp_')) {
      final empId = _currentFolderId.substring(4);
      final emp = _employees.cast<AppUser?>().firstWhere(
        (e) => e!.id == empId,
        orElse: () => null,
      );
      if (emp != null) {
        // Predefined files from users table
        if (emp.adharFilePath != null && emp.adharFilePath!.isNotEmpty) {
          items.add(
            _FileItem(
              id: 'predefined_emp_${emp.id}_adhar',
              name: 'Aadhaar Card',
              type: _typeFromUrl(emp.adharFilePath!),
              sizeBytes: emp.adharFilePathSize ?? 0,
              modifiedAt: emp.updatedAt ?? emp.createdAt,
              parentId: _currentFolderId,
              isPredefined: true,
              fileUrl: emp.adharFilePath,
            ),
          );
        }
        if (emp.enrolementFilePath != null &&
            emp.enrolementFilePath!.isNotEmpty) {
          items.add(
            _FileItem(
              id: 'predefined_emp_${emp.id}_enrolement',
              name: 'Enrolment Certificate',
              type: _typeFromUrl(emp.enrolementFilePath!),
              sizeBytes: emp.enrolementFilePathSize ?? 0,
              modifiedAt: emp.updatedAt ?? emp.createdAt,
              parentId: _currentFolderId,
              isPredefined: true,
              fileUrl: emp.enrolementFilePath,
            ),
          );
        }
        // Uploaded files for this employee (folderId == empId)
        final empFiles = _fileManagerRows.where(
          (r) => r.folderId == empId && r.folderOrFile == 'file' && !r.trash,
        );
        for (final f in empFiles) {
          items.add(_fmRowToItem(f, _currentFolderId));
        }
        // User-created sub-folders inside this employee folder
        final empSubFolders = _fileManagerRows.where(
          (r) =>
              r.folderId == empId &&
              r.folderOrFile == 'folder' &&
              !r.trash &&
              _isFolderVisibleToUser(r),
        );
        for (final f in empSubFolders) {
          items.add(_fmRowToItem(f, _currentFolderId));
        }
      }
    }
    // ── Inside Clients predefined folder ──
    else if (_currentFolderId == _predefinedClientsId) {
      for (final client in _clients) {
        items.add(
          _FileItem(
            id: 'client_${client.id}',
            name: client.name ?? 'Unknown',
            type: _FileType.folder,
            sizeBytes: 0,
            modifiedAt: client.updatedAt ?? client.createdAt,
            parentId: _predefinedClientsId,
            isPredefined: true,
          ),
        );
      }
      // User-created folders inside Clients
      final clientUserFolders = _fileManagerRows.where(
        (r) =>
            r.folderOrFile == 'folder' &&
            r.folderId == _predefinedClientsId &&
            !r.trash &&
            _isFolderVisibleToUser(r),
      );
      for (final f in clientUserFolders) {
        items.add(_fmRowToItem(f, _currentFolderId));
      }
    }
    // ── Inside a specific client sub-folder ──
    else if (_currentFolderId.startsWith('client_')) {
      final clientId = _currentFolderId.substring(7);
      // User-created sub-folders
      final clientSubFolders = _fileManagerRows.where(
        (r) =>
            r.folderOrFile == 'folder' &&
            r.folderId == clientId &&
            !r.trash &&
            _isFolderVisibleToUser(r),
      );
      for (final f in clientSubFolders) {
        items.add(_fmRowToItem(f, _currentFolderId));
      }
      // Files inside this client folder
      final clientFiles = _fileManagerRows.where(
        (r) => r.folderId == clientId && r.folderOrFile == 'file' && !r.trash,
      );
      for (final f in clientFiles) {
        items.add(_fmRowToItem(f, _currentFolderId));
      }
    }
    // ── Inside Cases predefined folder ──
    else if (_currentFolderId == _predefinedCasesId) {
      for (final c in _filteredCases()) {
        final caseNum = c.caseNumber ?? 'N/A';
        final names = _getCasePartyNames(c);
        items.add(
          _FileItem(
            id: 'case_${c.id}',
            name: '$caseNum - ${names.applicant} vs ${names.respondent}',
            type: _FileType.folder,
            sizeBytes: 0,
            modifiedAt: c.updatedAt ?? c.createdAt,
            parentId: _predefinedCasesId,
            isPredefined: true,
          ),
        );
      }
      // User-created folders inside Cases
      final caseUserFolders = _fileManagerRows.where(
        (r) =>
            r.folderOrFile == 'folder' &&
            r.folderId == _predefinedCasesId &&
            !r.trash &&
            _isFolderVisibleToUser(r),
      );
      for (final f in caseUserFolders) {
        items.add(_fmRowToItem(f, _currentFolderId));
      }
    }
    // ── Inside a specific case sub-folder ──
    else if (_currentFolderId.startsWith('case_')) {
      final caseId = _currentFolderId.substring(5);
      // Find the case to show predefined judgment file
      final caseData = _cases.cast<Case?>().firstWhere(
        (c) => c!.id == caseId,
        orElse: () => null,
      );
      if (caseData != null &&
          caseData.finalOrderJudgementFile != null &&
          caseData.finalOrderJudgementFile!.isNotEmpty) {
        items.add(
          _FileItem(
            id: 'predefined_case_${caseData.id}_judgment',
            name: 'Final Order / Judgement',
            type: _typeFromUrl(caseData.finalOrderJudgementFile!),
            sizeBytes: caseData.finalOrderJudgementFileSize ?? 0,
            modifiedAt: caseData.updatedAt ?? caseData.createdAt,
            parentId: _currentFolderId,
            isPredefined: true,
            fileUrl: caseData.finalOrderJudgementFile,
          ),
        );
      }
      final caseFiles = _fileManagerRows.where(
        (r) => r.folderId == caseId && r.folderOrFile == 'file' && !r.trash,
      );
      for (final f in caseFiles) {
        items.add(_fmRowToItem(f, _currentFolderId));
      }
      // User-created sub-folders inside this case folder
      final caseFolders = _fileManagerRows.where(
        (r) =>
            r.folderOrFile == 'folder' &&
            r.folderId == caseId &&
            !r.trash &&
            _isFolderVisibleToUser(r),
      );
      for (final f in caseFolders) {
        items.add(_fmRowToItem(f, _currentFolderId));
      }
    }
    // ── Inside a user-created folder ──
    else {
      // Sub-folders
      final subFolders = _fileManagerRows.where(
        (r) =>
            r.folderOrFile == 'folder' &&
            r.folderId == _currentFolderId &&
            !r.trash &&
            _isFolderVisibleToUser(r),
      );
      for (final f in subFolders) {
        items.add(_fmRowToItem(f, _currentFolderId));
      }
      // Files in this folder
      final folderFiles = _fileManagerRows.where(
        (r) =>
            r.folderOrFile == 'file' &&
            r.folderId == _currentFolderId &&
            !r.trash,
      );
      for (final f in folderFiles) {
        items.add(_fmRowToItem(f, _currentFolderId));
      }
    }

    // Global search across all files + folders (including trash) at root
    if (_searchQuery.isNotEmpty && _currentFolderId == _rootId) {
      final query = _searchQuery.toLowerCase();
      final results = <_FileItem>[
        ..._allFiles(includeTrash: true),
        // User-created folders from all folders (including trash)
        for (final r in _fileManagerRows.where(
          (r) => r.folderOrFile == 'folder' && _isFolderVisibleToUser(r),
        ))
          _FileItem(
            id: r.id,
            name: r.folderName ?? 'Untitled Folder',
            type: _FileType.folder,
            sizeBytes: 0,
            modifiedAt: r.updatedAt ?? r.createdAt,
            parentId: r.folderId ?? _rootId,
            isTrash: r.trash,
          ),
        // Predefined root folders (permission-filtered)
        if (_visibleTabIds.contains('users_employees'))
          _FileItem(
            id: _predefinedEmployeesId,
            name: 'Employees',
            type: _FileType.folder,
            sizeBytes: 0,
            modifiedAt: DateTime.now(),
            parentId: _rootId,
            isPredefined: true,
          ),
        if (_visibleTabIds.contains('clients'))
          _FileItem(
            id: _predefinedClientsId,
            name: 'Clients',
            type: _FileType.folder,
            sizeBytes: 0,
            modifiedAt: DateTime.now(),
            parentId: _rootId,
            isPredefined: true,
          ),
        if (_visibleTabIds.contains('cases'))
          _FileItem(
            id: _predefinedCasesId,
            name: 'Cases',
            type: _FileType.folder,
            sizeBytes: 0,
            modifiedAt: DateTime.now(),
            parentId: _rootId,
            isPredefined: true,
          ),
        // Individual employee sub-folders (permission-filtered)
        if (_visibleTabIds.contains('users_employees'))
          for (final emp in _employees)
            _FileItem(
              id: 'emp_${emp.id}',
              name: emp.name ?? 'Unknown',
              type: _FileType.folder,
              sizeBytes: 0,
              modifiedAt: emp.updatedAt ?? emp.createdAt,
              parentId: _predefinedEmployeesId,
              isPredefined: true,
            ),
        // Individual client sub-folders (permission-filtered)
        if (_visibleTabIds.contains('clients'))
          for (final client in _clients)
            _FileItem(
              id: 'client_${client.id}',
              name: client.name ?? 'Unknown',
              type: _FileType.folder,
              sizeBytes: 0,
              modifiedAt: client.updatedAt ?? client.createdAt,
              parentId: _predefinedClientsId,
              isPredefined: true,
            ),
        // Individual case sub-folders (permission-filtered)
        if (_visibleTabIds.contains('cases'))
          for (final c in _filteredCases())
            _FileItem(
              id: 'case_${c.id}',
              name:
                  '${c.caseNumber ?? 'N/A'} - ${_getCasePartyNames(c).applicant} vs ${_getCasePartyNames(c).respondent}',
              type: _FileType.folder,
              sizeBytes: 0,
              modifiedAt: c.updatedAt ?? c.createdAt,
              parentId: _predefinedCasesId,
              isPredefined: true,
            ),
      ];
      return results
          .where((f) => f.name.toLowerCase().contains(query))
          .toList();
    }

    // Filter by quick category (only at root)
    if (_activeCategory != _QuickCategory.allFiles &&
        _currentFolderId == _rootId) {
      if (_activeCategory == _QuickCategory.documents ||
          _activeCategory == _QuickCategory.images ||
          _activeCategory == _QuickCategory.archives) {
        return _allFiles().where((f) {
          return switch (_activeCategory) {
            _QuickCategory.documents =>
              f.type == _FileType.pdf ||
                  f.type == _FileType.document ||
                  f.type == _FileType.spreadsheet,
            _QuickCategory.images => f.type == _FileType.image,
            _QuickCategory.archives => f.type == _FileType.archive,
            _ => true,
          };
        }).toList();
      }
      return items.where((f) {
        return switch (_activeCategory) {
          _QuickCategory.recent => true,
          _QuickCategory.trash => true,
          _ => true,
        };
      }).toList();
    }

    // Recent: sort by date desc, take top items
    if (_activeCategory == _QuickCategory.recent &&
        _currentFolderId == _rootId) {
      items.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
      return items.take(8).toList();
    }

    // Default sort: folders first, then alphabetical
    items.sort((a, b) {
      if (a.isFolder && !b.isFolder) return -1;
      if (!a.isFolder && b.isFolder) return 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return items;
  }

  /// Count children of a folder (used in file card subtitle).
  int _childCount(String folderId) {
    // Predefined root folders
    if (folderId == _predefinedEmployeesId) return _employees.length;
    if (folderId == _predefinedClientsId) return _clients.length;
    if (folderId == _predefinedCasesId) return _filteredCases().length;

    // Employee sub-folder
    if (folderId.startsWith('emp_')) {
      final empId = folderId.substring(4);
      final emp = _employees.cast<AppUser?>().firstWhere(
        (e) => e!.id == empId,
        orElse: () => null,
      );
      int count = 0;
      if (emp != null) {
        if (emp.adharFilePath != null && emp.adharFilePath!.isNotEmpty) count++;
        if (emp.enrolementFilePath != null &&
            emp.enrolementFilePath!.isNotEmpty) {
          count++;
        }
        count += _fileManagerRows
            .where(
              (r) =>
                  r.folderId == folderId &&
                  r.folderOrFile == 'file' &&
                  !r.trash,
            )
            .length;
      }
      return count;
    }

    // Client sub-folder
    if (folderId.startsWith('client_')) {
      return _fileManagerRows
          .where(
            (r) =>
                r.folderId == folderId && r.folderOrFile == 'file' && !r.trash,
          )
          .length;
    }

    // Case sub-folder
    if (folderId.startsWith('case_')) {
      final caseId = folderId.substring(5);
      int count = 0;
      final caseData = _cases.cast<Case?>().firstWhere(
        (c) => c!.id == caseId,
        orElse: () => null,
      );
      if (caseData != null &&
          caseData.finalOrderJudgementFile != null &&
          caseData.finalOrderJudgementFile!.isNotEmpty) {
        count++;
      }
      count += _fileManagerRows
          .where(
            (r) =>
                r.folderId == folderId && r.folderOrFile == 'file' && !r.trash,
          )
          .length;
      return count;
    }

    // User-created folder
    return _fileManagerRows
        .where((r) => r.folderId == folderId && !r.trash)
        .length;
  }

  /// Convert a FileManagerData row to a _FileItem.
  _FileItem _fmRowToItem(FileManagerData row, String parentId) {
    final isFolder = row.folderOrFile == 'folder';
    final name = isFolder
        ? (row.folderName ?? 'Untitled Folder')
        : (row.fileName ?? 'Untitled');
    return _FileItem(
      id: row.id,
      name: name,
      type: isFolder
          ? _FileType.folder
          : _typeFromUrl(row.fileUrl ?? row.fileName ?? ''),
      sizeBytes: row.fileSize ?? 0,
      modifiedAt: row.updatedAt ?? row.createdAt,
      parentId: parentId,
      isTrash: row.trash,
      fileUrl: row.fileUrl,
    );
  }

  /// Determine _FileType from a URL or filename extension.
  _FileType _typeFromUrl(String urlOrName) {
    final ext = urlOrName.split('.').last.toLowerCase().split('?').first;
    return _typeFromExtension(ext);
  }

  /// Resolves case applicant/respondent names using the same logic as cases_web.dart.
  /// When courtProceeding == 'Applicant': applicant name comes from clients table,
  /// respondent name from the respondentName field.
  /// When courtProceeding == 'Respondent': applicant name from applicantName field,
  /// respondent name from clients table.
  ({String applicant, String respondent}) _getCasePartyNames(Case c) {
    String? applicantName;
    String? respondentName;

    if (c.courtProceeding == 'Applicant') {
      // Applicant name from clients table
      if (c.applicantClientId != null) {
        final client = _clients.cast<Client?>().firstWhere(
          (cl) => cl!.id == c.applicantClientId,
          orElse: () => null,
        );
        applicantName = client?.name;
      }
      respondentName = c.respondentName;
    } else if (c.courtProceeding == 'Respondent') {
      applicantName = c.applicantName;
      // Respondent name from clients table
      if (c.respondentClientId != null) {
        final client = _clients.cast<Client?>().firstWhere(
          (cl) => cl!.id == c.respondentClientId,
          orElse: () => null,
        );
        respondentName = client?.name;
      }
    } else {
      applicantName = c.applicantName;
      respondentName = c.respondentName;
    }

    return (
      applicant: applicantName ?? 'Unknown',
      respondent: respondentName ?? 'Unknown',
    );
  }

  void _openFolder(_FileItem folder) {
    setState(() {
      _currentFolderId = folder.id;
      _selectedFile = null;
      _searchQuery = '';
      _searchCtrl.clear();
      _breadcrumbs.add((id: folder.id, name: folder.name));
    });
  }

  void _navigateToBreadcrumb(int index) {
    setState(() {
      _currentFolderId = _breadcrumbs[index].id;
      _selectedFile = null;
      _breadcrumbs.removeRange(index + 1, _breadcrumbs.length);
    });
  }

  void _selectCategory(_QuickCategory cat) {
    setState(() {
      if (_driveView != null) _exitDriveMode();
      _activeCategory = cat;
      _currentFolderId = _rootId;
      _selectedFile = null;
      _breadcrumbs
        ..clear()
        ..add((id: _rootId, name: 'All Files'));
    });
  }

  // ── Upload ──────────────────────────────────────────────────────────────

  _FileType _typeFromExtension(String ext) {
    final e = ext.toLowerCase();
    if (['pdf'].contains(e)) return _FileType.pdf;
    if (['jpg', 'jpeg', 'png'].contains(e)) {
      return _FileType.image;
    }
    if (['doc', 'docx', 'txt', 'rtf', 'odt'].contains(e)) {
      return _FileType.document;
    }
    if (['xls', 'xlsx'].contains(e)) {
      return _FileType.spreadsheet;
    }
    if (['mp4', 'mov', 'avi', 'mkv', 'webm'].contains(e)) {
      return _FileType.video;
    }
    if (['mp3', 'wav', 'flac', 'aac', 'ogg', 'm4a'].contains(e)) {
      return _FileType.audio;
    }
    if (['zip'].contains(e)) {
      return _FileType.archive;
    }
    if ([
      'dart',
      'js',
      'py',
      'html',
      'css',
      'json',
      'xml',
      'yaml',
    ].contains(e)) {
      return _FileType.code;
    }
    return _FileType.other;
  }

  static const List<String> _allowedExtensions = [
    'pdf',
    'docx',
    'zip',
    'png',
    'jpg',
    'xlsx',
  ];
  static const double _maxFileSizeBytes = 15 * 1024 * 1024; // 15 MB

  Future<void> _pickAndUpload() async {
    setState(() => _isUploading = true);
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: _allowedExtensions,
        allowMultiple: true,
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;

      final List<String> skipped = [];
      final List<PlatformFile> valid = [];

      for (final pf in result.files) {
        if (pf.size > _maxFileSizeBytes) {
          skipped.add(pf.name);
        } else {
          valid.add(pf);
        }
      }

      if (skipped.isNotEmpty && mounted) {
        _showFileSizeError(skipped);
      }

      if (valid.isEmpty) return;

      // Check available storage space
      final firm = Globals.firmDetails;
      final allocated = firm?.allocatedStorage ?? 0;
      final used = firm?.usedStorage ?? 0;
      final availableSpace = allocated - used;
      final totalUploadSize = valid.fold<double>(0, (sum, pf) => sum + pf.size);
      if (totalUploadSize > availableSpace) {
        if (mounted) {
          _showStorageLimitError(
            totalUploadSize,
            availableSpace,
            valid.map((pf) => pf.name).toList(),
          );
        }
        return;
      }

      // Upload each file to Supabase Storage and persist to database
      final List<SyncOp> uploadOps = [];
      final List<String> failedFiles = [];
      int successCount = 0;

      for (final pf in valid) {
        final ext = pf.extension ?? '';
        final id = const Uuid().v4();
        final now = DateTime.now();
        final firmId = Globals.firmDetails?.id;

        // Determine parent folder_id from current folder context
        String? folderId;
        if (_currentFolderId != _rootId) {
          if (_currentFolderId.startsWith('case_')) {
            folderId = _currentFolderId.substring(5); // Extract actual case ID
          } else if (_currentFolderId.startsWith('emp_')) {
            folderId = _currentFolderId.substring(
              4,
            ); // Extract actual employee ID
          } else if (_currentFolderId.startsWith('client_')) {
            folderId = _currentFolderId.substring(
              7,
            ); // Extract actual client ID
          } else if (_currentFolderId == _predefinedCasesId) {
            folderId = _predefinedCasesId;
          } else if (_currentFolderId == _predefinedEmployeesId) {
            folderId = _predefinedEmployeesId;
          } else if (_currentFolderId == _predefinedClientsId) {
            folderId = _predefinedClientsId;
          } else if (_currentFolderId.startsWith('predefined_')) {
            folderId = null;
          } else {
            folderId = _currentFolderId;
          }
        }

        // Compute a unique file name (auto-version if a duplicate exists)
        final fileName = _uniqueFileName(pf.name, folderId);

        // Read file bytes (withData: true ensures bytes are available)
        final Uint8List? bytes = pf.bytes;

        // Upload to Supabase Storage
        String? fileUrl;
        double fileSize = pf.size.toDouble();
        if (bytes != null) {
          try {
            final objectKey =
                'fileManager/${firmId ?? "unknown"}/$id/$fileName';
            final contentType = SupabaseStorageService.inferContentType(
              fileName,
            );
            fileUrl = await SupabaseStorageService.uploadFile(
              objectKey: objectKey,
              bytes: bytes,
              contentType: contentType,
            );
            fileSize = bytes.length.toDouble();
          } catch (e) {
            debugPrint('Upload failed for ${pf.name}: $e');
            failedFiles.add(pf.name);
            continue; // Skip this file, don't insert into database
          }
        } else {
          // No bytes available — can't upload
          failedFiles.add(pf.name);
          continue;
        }

        final fileType = switch (_typeFromExtension(ext)) {
          _FileType.pdf => 'pdf',
          _FileType.image => 'image',
          _FileType.document => 'document',
          _FileType.spreadsheet => 'spreadsheet',
          _FileType.video => 'video',
          _FileType.audio => 'audio',
          _FileType.archive => 'archive',
          _FileType.code => 'code',
          _ => 'other',
        };

        await _db
            .into(_db.fileManager)
            .insertOnConflictUpdate(
              FileManagerCompanion(
                id: Value(id),
                createdAt: Value(now),
                updatedAt: Value(now),
                folderOrFile: const Value('file'),
                fileName: Value(fileName),
                fileType: Value(fileType),
                fileSize: Value(fileSize),
                fileUrl: Value(fileUrl),
                folderId: Value(folderId),
                firmId: Value(firmId),
              ),
            );

        uploadOps.add(
          SyncOp(
            tableName: 'file_manager',
            type: SyncType.insert,
            data: {
              'id': id,
              'created_at': now.toUtc().toIso8601String(),
              'updated_at': now.toUtc().toIso8601String(),
              'row_deleted': false,
              'folder_or_file': 'file',
              'file_name': fileName,
              'file_type': fileType,
              'file_size': fileSize,
              'file_url': fileUrl,
              'folder_id': folderId,
              'firm_id': firmId,
              'trash': false,
            },
            description: 'Uploaded file: $fileName',
          ),
        );

        successCount++;
      }

      if (uploadOps.isNotEmpty) {
        await LocalToCloud.syncData(ops: uploadOps);
      }

      if (mounted) {
        if (failedFiles.isNotEmpty) {
          _showUploadFailedError(failedFiles);
        }
        if (successCount > 0) {
          ToastService.show(
            '$successCount file${successCount == 1 ? '' : 's'} uploaded successfully',
          );
        }
      }
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }
  }

  void _showFileSizeError(List<String> fileNames) {
    showDialog(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.5),
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        final textTheme = Theme.of(ctx).textTheme;
        return Dialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          backgroundColor: cs.surface,
          elevation: 0,
          insetPadding: const EdgeInsets.symmetric(horizontal: 40),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 400),
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: cs.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: cs.outline.withValues(alpha: 0.2)),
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
                    color: Colors.orange.withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.info_outline_rounded,
                    color: Colors.orange,
                    size: 32,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'File Too Large',
                  textAlign: TextAlign.center,
                  style: textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: cs.onSurface,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'The following file${fileNames.length == 1 ? ' exceeds' : 's exceed'} the 15 MB upload limit:',
                  textAlign: TextAlign.center,
                  style: textTheme.bodyMedium?.copyWith(
                    color: cs.onSurface.withValues(alpha: 0.7),
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.orange.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: Colors.orange.withValues(alpha: 0.15),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final name in fileNames)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.insert_drive_file_outlined,
                                size: 14,
                                color: Colors.orange,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  name,
                                  style: textTheme.bodySmall?.copyWith(
                                    color: cs.onSurface.withValues(alpha: 0.7),
                                    fontWeight: FontWeight.w500,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Please select smaller files to upload.',
                  textAlign: TextAlign.center,
                  style: textTheme.bodySmall?.copyWith(
                    color: cs.onSurface.withValues(alpha: 0.5),
                  ),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: cs.primary,
                      foregroundColor: cs.onPrimary,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(
                      'Got it',
                      style: textTheme.titleMedium?.copyWith(
                        color: cs.onPrimary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showStorageLimitError(
    double totalUploadSize,
    double availableSpace,
    List<String> fileNames,
  ) {
    showDialog(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.5),
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        final textTheme = Theme.of(ctx).textTheme;
        return Dialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          backgroundColor: cs.surface,
          elevation: 0,
          insetPadding: const EdgeInsets.symmetric(horizontal: 40),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 400),
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: cs.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: cs.outline.withValues(alpha: 0.2)),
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
                    color: Colors.orange.withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.storage_rounded,
                    color: Colors.orange,
                    size: 32,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Not Enough Storage',
                  textAlign: TextAlign.center,
                  style: textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: cs.onSurface,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'You need ${_formatBytes(totalUploadSize)} to upload ${fileNames.length == 1 ? 'this file' : 'these files'}, but only ${_formatBytes(availableSpace)} is available.',
                  textAlign: TextAlign.center,
                  style: textTheme.bodyMedium?.copyWith(
                    color: cs.onSurface.withValues(alpha: 0.7),
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.orange.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: Colors.orange.withValues(alpha: 0.15),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final name in fileNames)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.insert_drive_file_outlined,
                                size: 14,
                                color: Colors.orange,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  name,
                                  style: textTheme.bodySmall?.copyWith(
                                    color: cs.onSurface.withValues(alpha: 0.7),
                                    fontWeight: FontWeight.w500,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Please free up space or select smaller files.',
                  textAlign: TextAlign.center,
                  style: textTheme.bodySmall?.copyWith(
                    color: cs.onSurface.withValues(alpha: 0.5),
                  ),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: cs.primary,
                      foregroundColor: cs.onPrimary,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(
                      'Got it',
                      style: textTheme.titleMedium?.copyWith(
                        color: cs.onPrimary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showUploadFailedError(List<String> fileNames) {
    showDialog(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.5),
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        final textTheme = Theme.of(ctx).textTheme;
        return Dialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          backgroundColor: cs.surface,
          elevation: 0,
          insetPadding: const EdgeInsets.symmetric(horizontal: 40),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 400),
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: cs.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: cs.outline.withValues(alpha: 0.2)),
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
                    color: Colors.red.withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.error_outline_rounded,
                    color: Colors.red,
                    size: 32,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Upload Failed',
                  textAlign: TextAlign.center,
                  style: textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: cs.onSurface,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'The following file${fileNames.length == 1 ? ' could' : 's could'} not be uploaded to the cloud:',
                  textAlign: TextAlign.center,
                  style: textTheme.bodyMedium?.copyWith(
                    color: cs.onSurface.withValues(alpha: 0.7),
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.red.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: Colors.red.withValues(alpha: 0.15),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final name in fileNames)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.insert_drive_file_outlined,
                                size: 14,
                                color: Colors.red,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  name,
                                  style: textTheme.bodySmall?.copyWith(
                                    color: cs.onSurface.withValues(alpha: 0.7),
                                    fontWeight: FontWeight.w500,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Please check your internet connection and try again.',
                  textAlign: TextAlign.center,
                  style: textTheme.bodySmall?.copyWith(
                    color: cs.onSurface.withValues(alpha: 0.5),
                  ),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: cs.primary,
                      foregroundColor: cs.onPrimary,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(
                      'Got it',
                      style: textTheme.titleMedium?.copyWith(
                        color: cs.onPrimary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Compute a unique file name by appending (1), (2), … when a duplicate exists.
  String _uniqueFileName(String name, String? folderId) {
    final existing = _fileManagerRows
        .where(
          (r) =>
              r.folderOrFile == 'file' &&
              !r.trash &&
              (folderId == null
                  ? (r.folderId == null ||
                        r.folderId!.isEmpty ||
                        r.folderId == _rootId)
                  : r.folderId == folderId),
        )
        .map((r) => (r.fileName ?? '').toLowerCase())
        .toSet();

    if (!existing.contains(name.toLowerCase())) return name;

    final dot = name.lastIndexOf('.');
    final base = dot > 0 ? name.substring(0, dot) : name;
    final ext = dot > 0 ? name.substring(dot) : '';

    var counter = 1;
    while (existing.contains('$base ($counter)$ext'.toLowerCase())) {
      counter++;
    }
    return '$base ($counter)$ext';
  }

  Future<void> _createNewFolder() async {
    final result = await showNewFolderDialog(context);
    if (result == null || result.name.isEmpty) return;

    final name = result.name;
    final permissions = _resolvePermissionsForNewFolder(result.permissions);

    final id = const Uuid().v4();
    final now = DateTime.now();
    final firmId = Globals.firmDetails?.id;

    // Determine parent folder
    String? folderId;
    if (_currentFolderId != _rootId) {
      if (_currentFolderId.startsWith('case_')) {
        folderId = _currentFolderId.substring(5); // Extract actual case ID
      } else if (_currentFolderId.startsWith('emp_')) {
        folderId = _currentFolderId.substring(4); // Extract actual employee ID
      } else if (_currentFolderId.startsWith('client_')) {
        folderId = _currentFolderId.substring(7); // Extract actual client ID
      } else if (_currentFolderId == _predefinedCasesId) {
        folderId = _predefinedCasesId;
      } else if (_currentFolderId == _predefinedEmployeesId) {
        folderId = _predefinedEmployeesId;
      } else if (_currentFolderId == _predefinedClientsId) {
        folderId = _predefinedClientsId;
      } else if (_currentFolderId.startsWith('predefined_')) {
        folderId = null;
      } else {
        folderId = _currentFolderId;
      }
    }

    // Reject if a folder with the same name already exists in this parent
    final duplicate = _fileManagerRows.any(
      (r) =>
          r.folderOrFile == 'folder' &&
          !r.trash &&
          (folderId == null
              ? (r.folderId == null ||
                    r.folderId!.isEmpty ||
                    r.folderId == _rootId)
              : r.folderId == folderId) &&
          (r.folderName ?? '').toLowerCase() == name.toLowerCase(),
    );
    if (duplicate) {
      if (mounted) {
        ToastService.show(
          'A folder named "$name" already exists here',
          type: ToastType.error,
        );
      }
      return;
    }

    _justUpdatedPermissions = true;

    // Encode permissions as JSON string
    final permissionJson = permissions.isNotEmpty
        ? jsonEncode(permissions)
        : null;

    await _db
        .into(_db.fileManager)
        .insertOnConflictUpdate(
          FileManagerCompanion(
            id: Value(id),
            createdAt: Value(now),
            updatedAt: Value(now),
            folderOrFile: const Value('folder'),
            folderName: Value(name),
            folderId: Value(folderId),
            firmId: Value(firmId),
            permission: Value(permissionJson),
          ),
        );

    // Sync to Supabase via LocalToCloud
    await LocalToCloud.syncData(
      ops: [
        SyncOp(
          tableName: 'file_manager',
          type: SyncType.insert,
          data: {
            'id': id,
            'created_at': now.toUtc().toIso8601String(),
            'updated_at': now.toUtc().toIso8601String(),
            'row_deleted': false,
            'folder_or_file': 'folder',
            'folder_name': name,
            'folder_id': folderId,
            'firm_id': firmId,
            'trash': false,
            if (permissionJson != null)
              'permission': jsonDecode(permissionJson),
          },
          description: 'Created folder: $name',
        ),
      ],
    );

    if (mounted) {
      ToastService.show('Folder "$name" created successfully');
    }
  }

  void _handleMenuAction(String action, _FileItem item) {
    // Delay to let the popup menu finish closing before showing a dialog
    Future.delayed(const Duration(milliseconds: 150), () {
      if (!mounted) return;
      switch (action) {
        case 'rename':
          _renameItem(item);
        case 'move':
          _moveItem(item);
        case 'delete':
          _deleteItem(item);
        case 'restore':
          _restoreItem(item);
        case 'delete_permanent':
          _deleteFromTrash(item);
        case 'manage_permissions':
          _managePermissions(item);
      }
    });
  }

  Future<void> _renameItem(_FileItem item) async {
    final newName = await NewFolderDialog.showRename(
      context,
      currentName: item.name,
    );
    if (newName == null || newName.isEmpty || newName == item.name) return;

    // Reject if another item with the same name already exists in this parent
    final parentFolderId = item.parentId == _rootId ? null : item.parentId;
    final duplicate = _fileManagerRows.any((r) {
      if (r.id == item.id || r.trash) return false;
      final sameParent = parentFolderId == null
          ? (r.folderId == null || r.folderId!.isEmpty || r.folderId == _rootId)
          : r.folderId == parentFolderId;
      final rName = r.folderOrFile == 'folder' ? r.folderName : r.fileName;
      return sameParent && (rName ?? '').toLowerCase() == newName.toLowerCase();
    });
    if (duplicate) {
      if (mounted) {
        ToastService.show(
          '"$newName" already exists here',
          type: ToastType.error,
        );
      }
      return;
    }

    final now = DateTime.now();
    await (_db.update(
      _db.fileManager,
    )..where((t) => t.id.equals(item.id))).write(
      FileManagerCompanion(
        updatedAt: Value(now),
        folderName: item.isFolder ? Value(newName) : const Value.absent(),
        fileName: !item.isFolder ? Value(newName) : const Value.absent(),
      ),
    );

    // Sync to Supabase via LocalToCloud
    final updateData = <String, dynamic>{
      'id': item.id,
      'updated_at': now.toUtc().toIso8601String(),
    };
    if (item.isFolder) {
      updateData['folder_name'] = newName;
    } else {
      updateData['file_name'] = newName;
    }
    await LocalToCloud.syncData(
      ops: [
        SyncOp(
          tableName: 'file_manager',
          type: SyncType.update,
          data: updateData,
          description: 'Renamed to "$newName"',
        ),
      ],
    );

    if (_selectedFile?.id == item.id) setState(() => _selectedFile = null);
    if (mounted) ToastService.show('Renamed to "$newName"');
  }

  Future<void> _managePermissions(_FileItem item) async {
    final folderId = item.isFolder ? item.id : item.parentId;

    final folder = _fileManagerRows.firstWhere(
      (r) => r.id == folderId,
      orElse: () => throw StateError('Folder not found'),
    );

    // Parse existing permissions
    List<Map<String, String>> existingPerms = [];
    if (folder.permission != null && folder.permission!.isNotEmpty) {
      try {
        final List<dynamic> decoded = jsonDecode(folder.permission!);
        existingPerms = decoded
            .whereType<Map<String, dynamic>>()
            .map(
              (p) => {
                'user_id': p['user_id']?.toString() ?? '',
                'type': p['type']?.toString() ?? 'viewer',
              },
            )
            .where((p) => p['user_id']!.isNotEmpty)
            .toList();
      } catch (_) {}
    }

    final result = await showManagePermissionsDialog(
      context,
      initialPermissions: existingPerms,
    );
    if (result == null) return;

    _justUpdatedPermissions = true;

    final permissionJson = result.permissions.isNotEmpty
        ? jsonEncode(result.permissions)
        : null;

    final now = DateTime.now();
    await (_db.update(
      _db.fileManager,
    )..where((t) => t.id.equals(folderId))).write(
      FileManagerCompanion(
        updatedAt: Value(now),
        permission: Value(permissionJson),
      ),
    );

    await LocalToCloud.syncData(
      ops: [
        SyncOp(
          tableName: 'file_manager',
          type: SyncType.update,
          data: {
            'id': folderId,
            'updated_at': now.toUtc().toIso8601String(),
            if (permissionJson != null)
              'permission': jsonDecode(permissionJson)
            else
              'permission': null,
          },
          description: 'Updated permissions for "${item.name}"',
        ),
      ],
    );

    if (mounted) ToastService.show('Permissions updated');
  }

  Future<void> _moveItem(_FileItem item) async {
    // Build list of all folders (predefined + user-created) for the move dialog
    final allItems =
        <({String id, String name, String parentId, bool isFolder})>[];

    // Predefined root folders (permission-filtered)
    if (_visibleTabIds.contains('users_employees')) {
      allItems.add((
        id: _predefinedEmployeesId,
        name: 'Employees',
        parentId: _rootId,
        isFolder: true,
      ));
    }
    if (_visibleTabIds.contains('clients')) {
      allItems.add((
        id: _predefinedClientsId,
        name: 'Clients',
        parentId: _rootId,
        isFolder: true,
      ));
    }
    if (_visibleTabIds.contains('cases')) {
      allItems.add((
        id: _predefinedCasesId,
        name: 'Cases',
        parentId: _rootId,
        isFolder: true,
      ));
    }

    // Predefined employee sub-folders (permission-filtered)
    if (_visibleTabIds.contains('users_employees')) {
      for (final emp in _employees) {
        allItems.add((
          id: 'emp_${emp.id}',
          name: emp.name ?? 'Unknown',
          parentId: _predefinedEmployeesId,
          isFolder: true,
        ));
      }
    }

    // Predefined client sub-folders (permission-filtered)
    if (_visibleTabIds.contains('clients')) {
      for (final client in _clients) {
        allItems.add((
          id: 'client_${client.id}',
          name: client.name ?? 'Unknown',
          parentId: _predefinedClientsId,
          isFolder: true,
        ));
      }
    }

    // Predefined case sub-folders (permission-filtered)
    if (_visibleTabIds.contains('cases')) {
      for (final c in _filteredCases()) {
        final caseNum = c.caseNumber ?? 'N/A';
        final names = _getCasePartyNames(c);
        allItems.add((
          id: 'case_${c.id}',
          name: '$caseNum - ${names.applicant} vs ${names.respondent}',
          parentId: _predefinedCasesId,
          isFolder: true,
        ));
      }
    }

    // User-created folders
    allItems.addAll(
      _fileManagerRows
          .where((r) => r.folderOrFile == 'folder' && !r.trash)
          .map(
            (f) => (
              id: f.id,
              name: f.folderName ?? 'Untitled',
              parentId: f.folderId ?? _rootId,
              isFolder: true,
            ),
          ),
    );

    final destinationId = await MoveToDialog.show(
      context,
      sourceItemParentId: item.parentId,
      sourceItemId: item.id,
      allItems: allItems,
    );
    if (destinationId == null || destinationId == item.parentId) return;

    final now = DateTime.now();

    // Determine the folder_id to store in the database (same logic as _pickAndUpload / _createNewFolder)
    String? newFolderId;
    if (destinationId == _rootId) {
      newFolderId = null;
    } else if (destinationId == _predefinedCasesId ||
        destinationId == _predefinedEmployeesId ||
        destinationId == _predefinedClientsId) {
      newFolderId = destinationId;
    } else if (destinationId.startsWith('case_')) {
      newFolderId = destinationId.substring(5);
    } else if (destinationId.startsWith('emp_')) {
      newFolderId = destinationId.substring(4);
    } else if (destinationId.startsWith('client_')) {
      newFolderId = destinationId.substring(7);
    } else {
      newFolderId = destinationId;
    }

    await (_db.update(
      _db.fileManager,
    )..where((t) => t.id.equals(item.id))).write(
      FileManagerCompanion(updatedAt: Value(now), folderId: Value(newFolderId)),
    );

    await LocalToCloud.syncData(
      ops: [
        SyncOp(
          tableName: 'file_manager',
          type: SyncType.update,
          data: {
            'id': item.id,
            'updated_at': now.toUtc().toIso8601String(),
            'folder_id': newFolderId,
          },
          description: 'Moved item',
        ),
      ],
    );

    if (_selectedFile?.id == item.id) setState(() => _selectedFile = null);
    if (mounted) {
      // Resolve destination name for the toast
      String destName;
      if (destinationId == _rootId) {
        destName = 'All Files';
      } else if (destinationId == _predefinedEmployeesId) {
        destName = 'Employees';
      } else if (destinationId == _predefinedClientsId) {
        destName = 'Clients';
      } else if (destinationId == _predefinedCasesId) {
        destName = 'Cases';
      } else if (destinationId.startsWith('emp_')) {
        final empId = destinationId.substring(4);
        final emp = _employees.cast<AppUser?>().firstWhere(
          (e) => e!.id == empId,
          orElse: () => null,
        );
        destName = emp?.name ?? 'Employees';
      } else if (destinationId.startsWith('client_')) {
        final clientId = destinationId.substring(7);
        final client = _clients.cast<Client?>().firstWhere(
          (c) => c!.id == clientId,
          orElse: () => null,
        );
        destName = client?.name ?? 'Clients';
      } else if (destinationId.startsWith('case_')) {
        final caseId = destinationId.substring(5);
        final caseData = _cases.cast<Case?>().firstWhere(
          (c) => c!.id == caseId,
          orElse: () => null,
        );
        destName = caseData?.caseNumber ?? 'N/A';
      } else {
        // User-created folder
        final match = _fileManagerRows.where((f) => f.id == destinationId);
        destName = match.isNotEmpty
            ? (match.first.folderName ?? 'Untitled')
            : 'Untitled';
      }
      ToastService.show('Moved to "$destName"');
    }
  }

  /// Recursively collect all descendant IDs of a folder (not rowDeleted).
  List<String> _descendantIds(String folderId) {
    final ids = <String>[];
    for (final r in _fileManagerRows.where(
      (r) => r.folderId == folderId && !r.rowDeleted,
    )) {
      ids.add(r.id);
      if (r.folderOrFile == 'folder') {
        ids.addAll(_descendantIds(r.id));
      }
    }
    return ids;
  }

  /// Cascade trash/restore/delete to all descendants of a folder.
  Future<void> _cascadeToChildren(
    String folderId,
    FileManagerCompanion Function(DateTime now) companionFn,
    String syncField,
    dynamic syncValue,
    String syncDesc,
  ) async {
    final descendants = _descendantIds(folderId);
    if (descendants.isEmpty) return;
    final now = DateTime.now();
    await (_db.update(
      _db.fileManager,
    )..where((t) => t.id.isIn(descendants))).write(companionFn(now));
    await LocalToCloud.syncData(
      ops: descendants
          .map(
            (id) => SyncOp(
              tableName: 'file_manager',
              type: SyncType.update,
              data: {
                'id': id,
                syncField: syncValue,
                'updated_at': now.toUtc().toIso8601String(),
              },
              description: syncDesc,
            ),
          )
          .toList(),
    );
  }

  Future<void> _deleteItem(_FileItem item) async {
    final result = await showDialog<String>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.5),
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        final textTheme = Theme.of(ctx).textTheme;
        return Dialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          backgroundColor: cs.surface,
          elevation: 0,
          insetPadding: const EdgeInsets.symmetric(horizontal: 40),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 400),
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: cs.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: cs.outline.withValues(alpha: 0.2)),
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
                    color: Colors.red.withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.delete_outline_rounded,
                    color: Colors.red,
                    size: 32,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  item.isFolder ? 'Delete Folder' : 'Delete File',
                  textAlign: TextAlign.center,
                  style: textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: cs.onSurface,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'What would you like to do with "${item.name}"?',
                  textAlign: TextAlign.center,
                  style: textTheme.bodyMedium?.copyWith(
                    color: cs.onSurface.withValues(alpha: 0.7),
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 24),
                // Move to Trash button
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: () => Navigator.of(ctx).pop('trash'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: cs.primary,
                      foregroundColor: cs.onPrimary,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    label: Text(
                      'Move to Trash',
                      style: textTheme.bodyMedium?.copyWith(
                        color: cs.onPrimary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                // Delete Permanently button
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: () => Navigator.of(ctx).pop('permanent'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.red,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.delete_forever_rounded, size: 18),
                    label: Text(
                      'Delete Permanently',
                      style: textTheme.bodyMedium?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                // Cancel
                SizedBox(
                  width: double.infinity,
                  child: TextButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(
                          color: cs.outline.withValues(alpha: 0.3),
                        ),
                      ),
                    ),
                    child: Text(
                      'Cancel',
                      style: textTheme.bodyMedium?.copyWith(
                        color: cs.onSurface.withValues(alpha: 0.7),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (result == null || !mounted) return;

    if (result == 'trash') {
      // Move to trash: set trash = true
      final now = DateTime.now();
      await (_db.update(
        _db.fileManager,
      )..where((t) => t.id.equals(item.id))).write(
        FileManagerCompanion(trash: const Value(true), updatedAt: Value(now)),
      );
      await LocalToCloud.syncData(
        ops: [
          SyncOp(
            tableName: 'file_manager',
            type: SyncType.update,
            data: {
              'id': item.id,
              'trash': true,
              'updated_at': now.toUtc().toIso8601String(),
            },
            description: 'Moved "${item.name}" to trash',
          ),
        ],
      );
      // Cascade to children for folders
      if (item.isFolder) {
        await _cascadeToChildren(
          item.id,
          (t) => FileManagerCompanion(
            trash: const Value(true),
            updatedAt: Value(t),
          ),
          'trash',
          true,
          'Cascade trash for children of "${item.name}"',
        );
      }
      if (_selectedFile?.id == item.id) setState(() => _selectedFile = null);
      if (mounted) ToastService.show('"${item.name}" moved to trash');
    } else if (result == 'permanent') {
      // Delete permanently: soft-delete
      final now = DateTime.now();
      await (_db.update(
        _db.fileManager,
      )..where((t) => t.id.equals(item.id))).write(
        FileManagerCompanion(
          rowDeleted: const Value(true),
          updatedAt: Value(now),
        ),
      );
      await LocalToCloud.syncData(
        ops: [
          SyncOp(
            tableName: 'file_manager',
            type: SyncType.update,
            data: {
              'id': item.id,
              'row_deleted': true,
              'updated_at': now.toUtc().toIso8601String(),
            },
            description: 'Deleted "${item.name}" permanently',
          ),
        ],
      );
      // Cascade to children for folders
      if (item.isFolder) {
        await _cascadeToChildren(
          item.id,
          (t) => FileManagerCompanion(
            rowDeleted: const Value(true),
            updatedAt: Value(t),
          ),
          'row_deleted',
          true,
          'Cascade permanent delete for children of "${item.name}"',
        );
      }
      if (_selectedFile?.id == item.id) setState(() => _selectedFile = null);
      if (mounted) ToastService.show('"${item.name}" deleted permanently');
    }
  }

  Future<void> _deleteFromTrash(_FileItem item) async {
    final confirmed = await ConfirmationDialog.show(
      context: context,
      title: 'Delete Permanently',
      message:
          '"${item.name}" will be permanently deleted. This action cannot be undone.',
      confirmText: 'Delete',
      isDestructive: true,
      icon: Icons.delete_forever_rounded,
      onConfirm: () {},
    );

    if (confirmed == true && mounted) {
      final now = DateTime.now();
      await (_db.update(
        _db.fileManager,
      )..where((t) => t.id.equals(item.id))).write(
        FileManagerCompanion(
          rowDeleted: const Value(true),
          updatedAt: Value(now),
        ),
      );
      await LocalToCloud.syncData(
        ops: [
          SyncOp(
            tableName: 'file_manager',
            type: SyncType.update,
            data: {
              'id': item.id,
              'row_deleted': true,
              'updated_at': now.toUtc().toIso8601String(),
            },
            description: 'Deleted "${item.name}" permanently from trash',
          ),
        ],
      );
      // Cascade to children for folders
      if (item.isFolder) {
        await _cascadeToChildren(
          item.id,
          (t) => FileManagerCompanion(
            rowDeleted: const Value(true),
            updatedAt: Value(t),
          ),
          'row_deleted',
          true,
          'Cascade permanent delete for children of "${item.name}"',
        );
      }
      if (_selectedFile?.id == item.id) setState(() => _selectedFile = null);
      if (mounted) ToastService.show('"${item.name}" deleted permanently');
    }
  }

  Future<void> _restoreItem(_FileItem item) async {
    final now = DateTime.now();
    await (_db.update(
      _db.fileManager,
    )..where((t) => t.id.equals(item.id))).write(
      FileManagerCompanion(trash: const Value(false), updatedAt: Value(now)),
    );
    await LocalToCloud.syncData(
      ops: [
        SyncOp(
          tableName: 'file_manager',
          type: SyncType.update,
          data: {
            'id': item.id,
            'trash': false,
            'updated_at': now.toUtc().toIso8601String(),
          },
          description: 'Restored "${item.name}"',
        ),
      ],
    );
    // Cascade to children for folders
    if (item.isFolder) {
      await _cascadeToChildren(
        item.id,
        (t) => FileManagerCompanion(
          trash: const Value(false),
          updatedAt: Value(t),
        ),
        'trash',
        false,
        'Cascade restore for children of "${item.name}"',
      );
    }
    if (_selectedFile?.id == item.id) setState(() => _selectedFile = null);
    if (mounted) ToastService.show('"${item.name}" restored to All Files');
  }

  Future<void> _emptyTrash() async {
    final trashedCount = _fileManagerRows.where((r) => r.trash).length;
    if (trashedCount == 0) {
      ToastService.show('Trash is already empty');
      return;
    }

    final confirmed = await ConfirmationDialog.show(
      context: context,
      title: 'Empty Trash',
      message:
          'All $trashedCount items in trash will be permanently deleted. This action cannot be undone.',
      confirmText: 'Empty Trash',
      isDestructive: true,
      icon: Icons.delete_forever_rounded,
      onConfirm: () {},
    );

    if (confirmed == true && mounted) {
      final now = DateTime.now();
      final trashedIds = _fileManagerRows
          .where((r) => r.trash)
          .map((r) => r.id)
          .toList();
      // Soft-delete all trashed items
      await (_db.update(
        _db.fileManager,
      )..where((t) => t.trash.equals(true))).write(
        FileManagerCompanion(
          rowDeleted: const Value(true),
          updatedAt: Value(now),
        ),
      );
      await LocalToCloud.syncData(
        ops: trashedIds
            .map(
              (id) => SyncOp(
                tableName: 'file_manager',
                type: SyncType.update,
                data: {
                  'id': id,
                  'row_deleted': true,
                  'updated_at': now.toUtc().toIso8601String(),
                },
                description: 'Empty trash',
              ),
            )
            .toList(),
      );
      if (_selectedFile != null) setState(() => _selectedFile = null);
      if (mounted) ToastService.show('$trashedCount items permanently deleted');
    }
  }

  // ── Build ────────────────────────────────────────────────────────────────

  // ── GOOGLE DRIVE ────────────────────────────────────────────────────────

  /// Copies the service's live account registry into the local list so the
  /// Drive section rebuilds when Supabase realtime delivers changes made by
  /// any firm member.
  void _syncDriveFromService() {
    if (!mounted) return;
    setState(() {
      _driveAccounts = List.of(GoogleDriveService.instance.accounts);
    });
    // Permissions may have changed underneath us: if the signed-in user lost
    // access to the account they are browsing (or to its Trash view), leave
    // that view instead of showing content they can no longer see.
    if (_driveView == null || _driveBrowseEmail == null) return;
    final acc = GoogleDriveService.instance.accountFor(_driveBrowseEmail!);
    // Account removed entirely, or (for non-admins) access revoked.
    final lostAccount =
        acc == null ||
        (!_isDriveAdmin &&
            acc.permissionForAny(
              GoogleDriveService.currentUserIdentities,
            ) == null);
    if (lostAccount) {
      setState(_exitDriveMode);
      return;
    }
    if (_driveView == DriveView.bin &&
        !GoogleDriveService.instance.canManageTrash(_driveBrowseEmail)) {
      _openDriveView(acc, DriveView.myDrive);
    }
  }

  Future<void> _loadDriveAccounts() async {
    setState(() => _loadingDriveAccounts = true);
    await GoogleDriveService.instance.loadSavedAccounts();
    if (!mounted) return;
    setState(() {
      _driveAccounts = List.of(GoogleDriveService.instance.accounts);
      _loadingDriveAccounts = false;
    });
    // Stored quota snapshots go stale (or were saved as zeros when a fetch
    // once failed) — silently pull fresh numbers for every account so the
    // storage bars are correct without any user action. Failures keep the
    // last-known snapshot.
    for (final acc in List.of(_driveAccounts)) {
      unawaited(_refreshDriveQuota(acc));
    }
  }

  Future<void> _connectDriveAccount({String? expectedEmail}) async {
    if (_connectingDrive) return;
    setState(() => _connectingDrive = true);

    // Blocking "waiting for Google" dialog. It closes itself only via its
    // Cancel button; we pop it automatically once the connect future settles.
    // Cancelling only stops the waiting — the browser flow keeps running, so
    // finishing sign-in later still registers the account silently.
    var dialogOpen = true;
    unawaited(
      GoogleDriveWaitingDialog.show(context).then((_) => dialogOpen = false),
    );

    try {
      final acc = await GoogleDriveService.instance.connectAccount(
        expectedEmail: expectedEmail,
      );
      if (!mounted) return;
      if (dialogOpen) Navigator.of(context, rootNavigator: true).pop();
      setState(() {
        _driveAccounts = List.of(GoogleDriveService.instance.accounts);
        _connectingDrive = false;
      });
      ToastService.show('Google Drive connected');

      if (_isDriveAdmin) {
        await _showDrivePermissions(acc, isDismissible: false);
      }
    } on DriveException catch (e) {
      if (!mounted) return;
      if (dialogOpen) Navigator.of(context, rootNavigator: true).pop();
      setState(() => _connectingDrive = false);
      // Stay silent when the user just closed the account picker.
      if (!e.cancelled) {
        ToastService.show(e.message, type: ToastType.error);
      }
    } catch (_) {
      if (!mounted) return;
      if (dialogOpen) Navigator.of(context, rootNavigator: true).pop();
      setState(() => _connectingDrive = false);
      ToastService.show(
        'Could not connect Google Drive',
        type: ToastType.error,
      );
    }
  }

  Future<void> _disconnectDriveAccount(DriveAccount acc) async {
    final confirmed = await ConfirmationDialog.show(
      context: context,
      title: 'Disconnect Google Drive',
      message: '${acc.email} will be disconnected from Avdok.',
      confirmText: 'Disconnect',
      isDestructive: true,
      icon: Icons.link_off_rounded,
      onConfirm: () {},
    );
    if (confirmed != true || !mounted) return;

    if (_driveBrowseEmail?.toLowerCase() == acc.email.toLowerCase()) {
      setState(_exitDriveMode);
    }
    await GoogleDriveService.instance.removeAccount(acc.email);
    if (!mounted) return;
    setState(
      () => _driveAccounts = List.of(GoogleDriveService.instance.accounts),
    );
    ToastService.show('${acc.email} disconnected');
  }

  /// Opens the permissions UI for a connected Google Drive account.
  ///
  /// Permission types are restricted to viewer / editor (see
  /// `drive_permission.dart`).
  Future<void> _showDrivePermissions(
    DriveAccount acc, {
    bool isDismissible = true,
  }) async {
    final result = await showDrivePermissionsDialog(
      context,
      initialPermissions: acc.permissions,
      accountEmail: acc.email,
      isDismissible: isDismissible,
    );
    if (result == null || !mounted) return;
    try {
      await GoogleDriveService.instance.updateAccountPermissions(
        acc.email,
        result.permissions,
      );
    } on DriveException catch (e) {
      if (!mounted) return;
      ToastService.show(e.message, type: ToastType.error);
      return;
    }
    if (!mounted) return;
    setState(
      () => _driveAccounts = List.of(GoogleDriveService.instance.accounts),
    );
    ToastService.show('Drive permissions updated');
  }

  /// Best-effort silent refresh of the account's storage numbers.
  Future<void> _refreshDriveQuota(DriveAccount acc) async {
    try {
      await GoogleDriveService.instance.refreshQuota(acc);
      if (!mounted) return;
      setState(
        () => _driveAccounts = List.of(GoogleDriveService.instance.accounts),
      );
    } on DriveException {
      // Needs interactive re-auth — keep the persisted snapshot as-is.
    } catch (_) {}
  }

  void _toggleDriveExpanded(String email) {
    final wasExpanded = _expandedDriveEmails.contains(email);
    setState(() {
      if (wasExpanded) {
        _expandedDriveEmails.remove(email);
      } else {
        _expandedDriveEmails.add(email);
      }
    });
    if (!wasExpanded) {
      final acc = GoogleDriveService.instance.accountFor(email);
      if (acc != null) unawaited(_refreshDriveQuota(acc));
    }
  }

  String _driveViewTitle(DriveView view) => switch (view) {
    DriveView.myDrive => 'My Drive',
    DriveView.sharedWithMe => 'Shared with me',
    DriveView.bin => 'Trash',
  };

  IconData _driveViewIcon(DriveView view) => switch (view) {
    DriveView.myDrive => Icons.folder_rounded,
    DriveView.sharedWithMe => Icons.group_rounded,
    DriveView.bin => Icons.delete_outline_rounded,
  };

  void _openDriveView(DriveAccount acc, DriveView view) {
    // Defense-in-depth: never enter a view the signed-in user cannot see.
    if (!_isDriveAdmin &&
        acc.permissionForAny(GoogleDriveService.currentUserIdentities) == null) {
      return;
    }
    if (view == DriveView.bin &&
        !GoogleDriveService.instance.canManageTrash(acc.email)) {
      return;
    }
    final cached = GoogleDriveService.instance.getCachedFiles(
      acc.email,
      view: view,
      parentId: null,
    );
    setState(() {
      _activeCategory = _QuickCategory.allFiles;
      _selectedFile = null;
      _searchQuery = '';
      _searchCtrl.clear();
      _currentFolderId = _rootId;
      _breadcrumbs
        ..clear()
        ..add((id: _rootId, name: 'All Files'));
      _driveBrowseEmail = acc.email;
      _driveView = view;
      _driveFolderId = null;
      _driveItems = cached?.map(_driveFileToItem).toList() ?? [];
      _driveLoading = cached == null;
      _driveError = null;
      _driveTrail
        ..clear()
        ..add((id: '', name: _driveViewTitle(view)));
    });
    unawaited(_loadDriveItems());
  }

  void _exitDriveMode() {
    _driveView = null;
    _driveBrowseEmail = null;
    _driveFolderId = null;
    _driveItems = [];
    _driveError = null;
    _selectedFile = null;
    _driveTrail.clear();
    _driveChildCounts.clear();
    _driveChildCountInFlight.clear();
  }

  // ── Per-folder Drive item counts ("N items" subtitle) ────────────────────

  final Map<String, int> _driveChildCounts = {};
  final Set<String> _driveChildCountInFlight = {};

  /// Fills the "N items" subtitle under each folder card in the Drive
  /// browser. My Drive only — "Shared with me" and Trash are flat lists
  /// whose folders can't be opened (see GoogleDriveService.listFiles).
  /// Counts come from the service's folder cache when it has one; folders
  /// never opened are counted in the background, which also warms that
  /// cache so opening the folder then is instant. Every Drive write
  /// invalidates the service cache, so the next load re-counts and the
  /// numbers stay fresh.
  void _warmDriveChildCounts(List<DriveFile> items) {
    final email = _driveBrowseEmail;
    if (email == null || _driveView != DriveView.myDrive) return;
    for (final f in items) {
      if (!f.isFolder) continue;
      final cached = GoogleDriveService.instance.getCachedFiles(
        email,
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
            email,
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

  /// Reloads the items of the currently opened Drive folder/view.
  ///
  /// With [silent] the full-body loading state (and error screen) is skipped
  /// so an already-visible list is updated in place — used right after a
  /// folder create / file upload, where the action button itself shows the
  /// progress indicator.
  Future<void> _loadDriveItems({bool silent = false}) async {
    final email = _driveBrowseEmail;
    final view = _driveView;
    if (email == null || view == null) return;
    final cached = GoogleDriveService.instance.getCachedFiles(
      email,
      view: view,
      parentId: _driveFolderId,
    );
    if (cached != null) {
      if (mounted) {
        _warmDriveChildCounts(cached);
        setState(() {
          _driveItems = cached.map(_driveFileToItem).toList();
          _driveLoading = false;
          _driveError = null;
        });
      }
    } else if (!silent) {
      if (mounted && !_driveLoading) {
        setState(() => _driveLoading = true);
      }
    }
    try {
      final files = await GoogleDriveService.instance.listFiles(
        email,
        view: view,
        parentId: _driveFolderId,
      );
      if (!mounted || _driveBrowseEmail != email || _driveView != view) return;
      _warmDriveChildCounts(files);
      setState(() {
        _driveItems = files.map(_driveFileToItem).toList();
        _driveLoading = false;
        _driveError = null;
      });
    } on DriveException catch (e) {
      if (!mounted) return;
      if (silent) {
        // Keep the visible list; a background refresh failure should not
        // blank out the body the user is looking at.
        ToastService.show(
          'Could not refresh Google Drive',
          type: ToastType.error,
        );
        return;
      }
      setState(() {
        _driveLoading = false;
        _driveError = e.cancelled
            ? null
            : e.friendlyMessage(isDriveAdmin: _isDriveAdmin);
      });
      // Reconnecting is an admin-only action; non-admins see the
      // "contact your firm admin" error above instead.
      if (e.needsReauth && _isDriveAdmin) {
        await _handleDriveNeedsReauth(email);
      }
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
        _driveLoading = false;
        _driveError = 'Could not load Google Drive files.';
      });
    }
  }

  Future<void> _handleDriveNeedsReauth(String email) async {
    final confirmed = await ConfirmationDialog.show(
      context: context,
      title: 'Reconnect Google Drive',
      message:
          '"$email" needs to be reconnected. Please sign in with the same '
          'Google account to continue browsing its files.',
      confirmText: 'Reconnect',
      icon: Icons.refresh_rounded,
      onConfirm: () {},
    );
    if (confirmed != true || !mounted) return;
    try {
      await GoogleDriveService.instance.reconnectAccount(email);
      if (!mounted) return;
      setState(
        () => _driveAccounts = List.of(GoogleDriveService.instance.accounts),
      );
      await _loadDriveItems();
    } on DriveException catch (e) {
      if (mounted && !e.cancelled) {
        ToastService.show(
          e.friendlyMessage(isDriveAdmin: _isDriveAdmin),
          type: ToastType.error,
        );
      }
    } catch (_) {
      if (mounted) {
        ToastService.show('Reconnection failed', type: ToastType.error);
      }
    }
  }

  _FileItem _driveFileToItem(DriveFile f) {
    return _FileItem(
      id: f.id,
      name: f.name,
      type: _driveFileType(f),
      sizeBytes: f.sizeBytes,
      modifiedAt: f.modifiedTime,
      parentId: _driveFolderId ?? 'drive:${_driveView!.name}',
      isPredefined: true,
      isTrash: f.trashed,
      isDrive: true,
      openInDriveUrl: f.webViewLink,
      ownerLabel: f.ownerName,
    );
  }

  _FileType _driveFileType(DriveFile f) {
    if (f.isFolder) return _FileType.folder;
    final mime = f.mimeType;
    if (mime == 'application/pdf') return _FileType.pdf;
    if (mime.startsWith('image/')) return _FileType.image;
    if (mime.startsWith('video/')) return _FileType.video;
    if (mime.startsWith('audio/')) return _FileType.audio;
    if (mime.contains('wordprocessing') ||
        mime.contains('msword') ||
        mime.contains('opendocument.text') ||
        mime == 'application/vnd.google-apps.document') {
      return _FileType.document;
    }
    if (mime.contains('spreadsheet') ||
        mime.contains('ms-excel') ||
        mime == 'application/vnd.google-apps.spreadsheet') {
      return _FileType.spreadsheet;
    }
    if (mime.contains('zip') || mime.contains('compressed')) {
      return _FileType.archive;
    }
    return _typeFromExtension(f.name.split('.').last.toLowerCase());
  }

  void _openDriveFolder(_FileItem folder) {
    if (_driveBrowseEmail == null || _driveView == null) return;
    final cached = GoogleDriveService.instance.getCachedFiles(
      _driveBrowseEmail!,
      view: _driveView!,
      parentId: folder.id,
    );
    setState(() {
      _driveFolderId = folder.id;
      _selectedFile = null;
      _driveItems = cached?.map(_driveFileToItem).toList() ?? [];
      _driveLoading = cached == null;
      _driveError = null;
      _driveTrail.add((id: folder.id, name: folder.name));
    });
    unawaited(_loadDriveItems());
  }

  void _driveGoBack() {
    if (_driveTrail.length <= 1 ||
        _driveBrowseEmail == null ||
        _driveView == null) {
      return;
    }
    final targetId = _driveTrail[_driveTrail.length - 2].id;
    final parentId = targetId.isEmpty ? null : targetId;
    final cached = GoogleDriveService.instance.getCachedFiles(
      _driveBrowseEmail!,
      view: _driveView!,
      parentId: parentId,
    );
    setState(() {
      _driveTrail.removeLast();
      _driveFolderId = parentId;
      _selectedFile = null;
      _driveItems = cached?.map(_driveFileToItem).toList() ?? [];
      _driveLoading = cached == null;
      _driveError = null;
    });
    unawaited(_loadDriveItems());
  }

  void _navigateToDriveTrail(int index) {
    if (index >= _driveTrail.length - 1 ||
        _driveBrowseEmail == null ||
        _driveView == null) {
      return;
    }
    final targetId = _driveTrail[index].id;
    final parentId = targetId.isEmpty ? null : targetId;
    final cached = GoogleDriveService.instance.getCachedFiles(
      _driveBrowseEmail!,
      view: _driveView!,
      parentId: parentId,
    );
    setState(() {
      _driveTrail.removeRange(index + 1, _driveTrail.length);
      _driveFolderId = parentId;
      _selectedFile = null;
      _driveItems = cached?.map(_driveFileToItem).toList() ?? [];
      _driveLoading = cached == null;
      _driveError = null;
    });
    unawaited(_loadDriveItems());
  }

  Future<void> _openExternalLink(String? url) async {
    if (url == null || url.isEmpty) return;
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('Could not open $url: $e');
    }
  }

  // ── Drive item actions (rename / trash / restore / delete) ─────────────

  List<({String value, String label, IconData icon, bool destructive})>?
  _driveMenuActions(_FileItem item) {
    // Viewers are read-only: hide the whole menu (and therefore the
    // "Move to trash" entry) unless the user may edit or is a firm admin.
    if (!_driveCanEdit) return null;
    // "Shared with me" items belong to other people — rename/trash would
    // fail, so no menu button at all for them.
    if (_driveView == DriveView.sharedWithMe) return null;
    if (_driveView == DriveView.bin) {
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

  void _handleDriveMenuAction(String action, _FileItem item) {
    if (!_driveCanEdit) {
      ToastService.show(
        'You have view-only access to this Drive',
        type: ToastType.error,
      );
      return;
    }
    switch (action) {
      case 'rename':
        unawaited(_renameDriveItem(item));
      case 'trash':
        unawaited(_trashDriveItem(item));
      case 'restore':
        unawaited(_restoreDriveItem(item));
      case 'delete_forever':
        unawaited(_deleteDriveItemForever(item));
    }
  }

  Future<void> _renameDriveItem(_FileItem item) async {
    final email = _driveBrowseEmail;
    if (email == null) return;
    final newName = await NewFolderDialog.showRename(
      context,
      currentName: item.name,
    );
    if (newName == null || newName.isEmpty || newName == item.name) return;
    if (!mounted) return;
    try {
      await GoogleDriveService.instance.rename(
        email: email,
        fileId: item.id,
        newName: newName,
      );
      if (!mounted) return;
      if (_selectedFile?.id == item.id) {
        setState(() => _selectedFile = null);
      }
      ToastService.show('Renamed to "$newName"');
      unawaited(_loadDriveItems());
    } on DriveException catch (e) {
      if (mounted && !e.cancelled) {
        ToastService.show(
          e.friendlyMessage(isDriveAdmin: _isDriveAdmin),
          type: ToastType.error,
        );
      }
    } catch (_) {
      if (mounted) {
        ToastService.show('Rename failed', type: ToastType.error);
      }
    }
  }

  Future<void> _trashDriveItem(_FileItem item) async {
    final email = _driveBrowseEmail;
    if (email == null) return;
    try {
      await GoogleDriveService.instance.setTrashed(
        email: email,
        fileId: item.id,
        trashed: true,
      );
      if (!mounted) return;
      if (_selectedFile?.id == item.id) {
        setState(() => _selectedFile = null);
      }
      ToastService.show('"${item.name}" moved to trash');
      unawaited(_loadDriveItems());
    } on DriveException catch (e) {
      if (mounted && !e.cancelled) {
        ToastService.show(
          e.friendlyMessage(isDriveAdmin: _isDriveAdmin),
          type: ToastType.error,
        );
      }
    } catch (_) {
      if (mounted) {
        ToastService.show('Could not move to trash', type: ToastType.error);
      }
    }
  }

  Future<void> _restoreDriveItem(_FileItem item) async {
    final email = _driveBrowseEmail;
    if (email == null) return;
    try {
      await GoogleDriveService.instance.setTrashed(
        email: email,
        fileId: item.id,
        trashed: false,
      );
      if (!mounted) return;
      if (_selectedFile?.id == item.id) {
        setState(() => _selectedFile = null);
      }
      ToastService.show('"${item.name}" restored');
      unawaited(_loadDriveItems());
    } on DriveException catch (e) {
      if (mounted && !e.cancelled) {
        ToastService.show(
          e.friendlyMessage(isDriveAdmin: _isDriveAdmin),
          type: ToastType.error,
        );
      }
    } catch (_) {
      if (mounted) {
        ToastService.show('Could not restore', type: ToastType.error);
      }
    }
  }

  Future<void> _deleteDriveItemForever(_FileItem item) async {
    final email = _driveBrowseEmail;
    if (email == null) return;
    final confirmed = await ConfirmationDialog.show(
      context: context,
      title: 'Delete forever',
      message:
          '"${item.name}" will be permanently deleted from Google Drive. '
          'This action cannot be undone.',
      confirmText: 'Delete forever',
      isDestructive: true,
      icon: Icons.delete_forever_rounded,
      onConfirm: () {},
    );
    if (confirmed != true || !mounted) return;
    try {
      await GoogleDriveService.instance.deleteForever(
        email: email,
        fileId: item.id,
      );
      if (!mounted) return;
      if (_selectedFile?.id == item.id) {
        setState(() => _selectedFile = null);
      }
      ToastService.show('"${item.name}" deleted permanently');
      unawaited(_loadDriveItems());
    } on DriveException catch (e) {
      if (mounted && !e.cancelled) {
        ToastService.show(
          e.friendlyMessage(isDriveAdmin: _isDriveAdmin),
          type: ToastType.error,
        );
      }
    } catch (_) {
      if (mounted) {
        ToastService.show('Could not delete', type: ToastType.error);
      }
    }
  }

  // ── Drive create / upload ────────────────────────────────────────────

  Future<void> _createDriveFolder() async {
    final email = _driveBrowseEmail;
    if (email == null || _driveView != DriveView.myDrive) return;
    if (!_driveCanEdit) {
      ToastService.show(
        'You have view-only access to this Drive',
        type: ToastType.error,
      );
      return;
    }
    final name = await NewFolderDialog.show(context);
    if (name == null || name.isEmpty) return;
    if (!mounted) return;
    setState(() => _driveCreatingFolder = true);
    try {
      await GoogleDriveService.instance.createFolder(
        email: email,
        name: name,
        parentId: _driveFolderId,
      );
      if (!mounted) return;
      ToastService.show('Folder "$name" created');
      unawaited(_loadDriveItems(silent: true));
    } on DriveException catch (e) {
      if (mounted && !e.cancelled) {
        ToastService.show(
          e.friendlyMessage(isDriveAdmin: _isDriveAdmin),
          type: ToastType.error,
        );
      }
    } catch (_) {
      if (mounted) {
        ToastService.show('Could not create folder', type: ToastType.error);
      }
    } finally {
      if (mounted) setState(() => _driveCreatingFolder = false);
    }
  }

  Future<void> _uploadToDrive() async {
    final email = _driveBrowseEmail;
    if (email == null || _driveView != DriveView.myDrive) return;
    if (!_driveCanEdit) {
      ToastService.show(
        'You have view-only access to this Drive',
        type: ToastType.error,
      );
      return;
    }
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: _allowedExtensions,
      allowMultiple: true,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    if (!mounted) return;
    setState(() => _driveUploading = true);

    const maxBytes = 100 * 1024 * 1024; // 100 MB per file
    var uploaded = 0;
    final failed = <String>[];
    try {
      for (final pf in result.files) {
        if (pf.size > maxBytes) {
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
            email: email,
            fileName: pf.name,
            bytes: bytes,
            parentId: _driveFolderId,
          );
          uploaded++;
        } on DriveException catch (e) {
          failed.add(pf.name);
          if (!e.cancelled && mounted) {
            ToastService.show(
              e.friendlyMessage(isDriveAdmin: _isDriveAdmin),
              type: ToastType.error,
            );
          }
          if (e.needsReauth && mounted && _isDriveAdmin) {
            await _handleDriveNeedsReauth(email);
          }
        } catch (_) {
          failed.add(pf.name);
        }
      }
    } finally {
      if (mounted) setState(() => _driveUploading = false);
    }
    if (!mounted) return;
    if (uploaded > 0) {
      ToastService.show(
        '$uploaded file${uploaded == 1 ? '' : 's'} uploaded to Google Drive',
      );
      unawaited(_loadDriveItems(silent: true));
      final acc = GoogleDriveService.instance.accountFor(email);
      if (acc != null) unawaited(_refreshDriveQuota(acc));
    }
    if (failed.isNotEmpty) {
      ToastService.show('Failed: ${failed.join(', ')}', type: ToastType.error);
    }
  }

  // ── GOOGLE DRIVE WIDGETS ────────────────────────────────────────────────

  /// Whether the signed-in user may connect/disconnect firm Drive accounts.
  /// Mirrors the `drive_connections` RLS policies: only firm admins manage
  /// connections; everyone else just browses what is connected.
  bool get _isDriveAdmin =>
      Globals.userDetails?.admin == true ||
      Globals.userDetails?.adminAdvocate == true;

  /// Whether the signed-in user may modify files in the Drive account they are
  /// currently browsing. Firm admins always can; everyone else needs the
  /// `editor` permission — a plain `viewer` gets no write affordances at all
  /// (no row menu, no upload / new-folder).
  bool get _driveCanEdit =>
      GoogleDriveService.instance.canEditDrive(_driveBrowseEmail);

  /// Drive accounts the signed-in user may see. Admins see every connection;
  /// everyone else only the accounts they hold a permission entry on — a
  /// blank permission list grants no access to that account at all.
  List<DriveAccount> get _driveVisibleAccounts => _isDriveAdmin
      ? _driveAccounts
      : _driveAccounts
            .where(
              (a) =>
                  a.permissionForAny(
                    GoogleDriveService.currentUserIdentities,
                  ) !=
                  null,
            )
            .toList();

  Widget _buildDriveSection(ColorScheme cs) {
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              Image.asset(
                'assets/google_drive_logo.png',
                width: 16,
                height: 16,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'GOOGLE DRIVE',
                  style: textTheme.labelMedium?.copyWith(
                    color: cs.onSurface.withValues(alpha: 0.45),
                    fontWeight: FontWeight.w600,
                    fontSize: 11,
                    letterSpacing: 0.3,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (_loadingDriveAccounts)
          Center(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: cs.onSurface.withValues(alpha: 0.3),
                ),
              ),
            ),
          )
        else ...[
          for (final acc in _driveVisibleAccounts)
            _buildDriveAccountTile(cs, acc),
          const SizedBox(height: 6),
          if (_isDriveAdmin)
            ElevatedButton.icon(
              onPressed: _connectDriveAccount,
              style: ElevatedButton.styleFrom(
                backgroundColor: cs.primary,
                foregroundColor: cs.onPrimary,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              icon: const Icon(Icons.add_to_drive, size: 16),
              label: Text(
                _driveAccounts.isEmpty
                    ? 'Connect account'
                    : 'Add another account',
                style: textTheme.bodySmall?.copyWith(
                  color: cs.onPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            )
          else if (_driveAccounts.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                'No Drive connected yet. Ask a firm admin to connect '
                'Google Drive.',
                style: textTheme.bodySmall?.copyWith(
                  fontSize: 10.5,
                  color: cs.onSurface.withValues(alpha: 0.4),
                ),
              ),
            ),
        ],
      ],
    );
  }

  Widget _buildDriveAccountTile(ColorScheme cs, DriveAccount acc) {
    final textTheme = Theme.of(context).textTheme;
    final expanded = _expandedDriveEmails.contains(acc.email);
    final isBrowsing =
        _driveView != null &&
        _driveBrowseEmail?.toLowerCase() == acc.email.toLowerCase();
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: expanded || isBrowsing
            ? cs.tertiary.withValues(alpha: 0.05)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isBrowsing
              ? cs.tertiary.withValues(alpha: 0.35)
              : cs.outlineVariant.withValues(alpha: 0.25),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => _toggleDriveExpanded(acc.email),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(10),
              ),
              hoverColor: cs.tertiary.withValues(alpha: 0.06),
              mouseCursor: SystemMouseCursors.click,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 12,
                      backgroundColor: cs.primary.withValues(alpha: 0.15),
                      backgroundImage:
                          acc.photoUrl != null && acc.photoUrl!.isNotEmpty
                          ? storageImageProvider(acc.photoUrl!)
                          : null,
                      child: acc.photoUrl == null || acc.photoUrl!.isEmpty
                          ? Text(
                              acc.name.isNotEmpty
                                  ? acc.name[0].toUpperCase()
                                  : (acc.email.isNotEmpty
                                        ? acc.email[0].toUpperCase()
                                        : '?'),
                              style: textTheme.labelSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: cs.primary,
                              ),
                            )
                          : null,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            acc.name.isNotEmpty ? acc.name : acc.email,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              fontSize: 12,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            acc.email,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall?.copyWith(
                              color: cs.onSurface.withValues(alpha: 0.45),
                              fontSize: 10,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (isBrowsing)
                      Container(
                        width: 6,
                        height: 6,
                        margin: const EdgeInsets.only(right: 6),
                        decoration: BoxDecoration(
                          color: cs.tertiary,
                          shape: BoxShape.circle,
                        ),
                      ),
                    AnimatedRotation(
                      turns: expanded ? 0.5 : 0,
                      duration: const Duration(milliseconds: 150),
                      child: Icon(
                        Icons.expand_more_rounded,
                        size: 18,
                        color: cs.onSurface.withValues(alpha: 0.4),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 2, 10, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildDriveStorageBar(cs, acc),
                  const SizedBox(height: 8),
                  _buildDriveOptionRow(
                    cs,
                    icon: _driveViewIcon(DriveView.myDrive),
                    label: 'Files',
                    active: isBrowsing && _driveView == DriveView.myDrive,
                    onTap: () => _openDriveView(acc, DriveView.myDrive),
                  ),
                  const SizedBox(height: 2),
                  _buildDriveOptionRow(
                    cs,
                    icon: _driveViewIcon(DriveView.sharedWithMe),
                    label: 'Shared with me',
                    active: isBrowsing && _driveView == DriveView.sharedWithMe,
                    onTap: () => _openDriveView(acc, DriveView.sharedWithMe),
                  ),
                  // Trash is a destructive surface — viewers (and users
                  // without a permission entry) never see it.
                  if (GoogleDriveService.instance.canManageTrash(
                    acc.email,
                  )) ...[
                    const SizedBox(height: 2),
                    _buildDriveOptionRow(
                      cs,
                      icon: _driveViewIcon(DriveView.bin),
                      label: 'Trash',
                      active: isBrowsing && _driveView == DriveView.bin,
                      onTap: () => _openDriveView(acc, DriveView.bin),
                    ),
                  ],
                  if (_isDriveAdmin) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Divider(
                        height: 1,
                        color: cs.outlineVariant.withValues(alpha: 0.12),
                      ),
                    ),
                    Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: () => _showDrivePermissions(acc),
                        borderRadius: BorderRadius.circular(8),
                        hoverColor: cs.tertiary.withValues(alpha: 0.06),
                        mouseCursor: SystemMouseCursors.click,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 7,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.admin_panel_settings_outlined,
                                size: 15,
                                color: cs.onSurface.withValues(alpha: 0.7),
                              ),
                              const SizedBox(width: 10),
                              Text(
                                'Permissions',
                                style: textTheme.bodySmall?.copyWith(
                                  color: cs.onSurface.withValues(alpha: 0.7),
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: () => _disconnectDriveAccount(acc),
                        borderRadius: BorderRadius.circular(8),
                        hoverColor: Colors.red.withValues(alpha: 0.05),
                        mouseCursor: SystemMouseCursors.click,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 7,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.link_off_rounded,
                                size: 15,
                                color: Colors.red.withValues(alpha: 0.7),
                              ),
                              const SizedBox(width: 10),
                              Text(
                                'Disconnect',
                                style: textTheme.bodySmall?.copyWith(
                                  color: Colors.red.withValues(alpha: 0.7),
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildDriveStorageBar(ColorScheme cs, DriveAccount acc) {
    final textTheme = Theme.of(context).textTheme;
    final pct = acc.usageFraction;

    // Unknown snapshot (quota was never fetched): em-dash placeholder and no
    // bar. A silent background refresh (_loadDriveAccounts / expanding the
    // card) fills real values in shortly after.
    final unknownQuota = acc.totalBytes <= 0 && acc.usedBytes <= 0;
    // Unlimited plans (Workspace): Google reports usage but sends no limit.
    final unlimitedQuota = !unknownQuota && acc.totalBytes <= 0;

    final Color barStart;
    final Color barEnd;
    if (pct != null && pct > 0.75) {
      barStart = pct > 0.9 ? const Color(0xFFEF4444) : const Color(0xFFF59E0B);
      barEnd = pct > 0.9 ? const Color(0xFFDC2626) : const Color(0xFFD97706);
    } else {
      barStart = cs.primary.withValues(alpha: 0.7);
      barEnd = cs.primary;
    }

    // Same "used / total" convention as every other storage card in the app.
    final label = unknownQuota
        ? '—'
        : '${_formatBytes(acc.usedBytes)} / '
              '${unlimitedQuota ? '∞' : _formatBytes(acc.totalBytes)}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: textTheme.bodySmall?.copyWith(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            color: cs.onSurface.withValues(alpha: 0.55),
          ),
        ),
        if (!unknownQuota && !unlimitedQuota) ...[
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: Container(
              height: 4,
              color: cs.outline.withValues(alpha: 0.15),
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: pct,
                child: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(colors: [barStart, barEnd]),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildDriveOptionRow(
    ColorScheme cs, {
    required IconData icon,
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        hoverColor: cs.tertiary.withValues(alpha: 0.06),
        mouseCursor: SystemMouseCursors.click,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: active
                ? cs.tertiary.withValues(alpha: 0.08)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: 16,
                color: active
                    ? cs.tertiary
                    : cs.onSurface.withValues(alpha: 0.5),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                    color: active
                        ? cs.tertiary
                        : cs.onSurface.withValues(alpha: 0.65),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDriveBrowser(ColorScheme cs) {
    final driveBusy = _driveLoading || _driveCreatingFolder || _driveUploading;
    var items = _driveItems;
    if (_searchQuery.isNotEmpty) {
      final q = _searchQuery.toLowerCase();
      items = items.where((i) => i.name.toLowerCase().contains(q)).toList();
    }
    final folders = items.where((f) => f.isFolder).toList();
    final files = items.where((f) => !f.isFolder).toList();
    final textTheme = Theme.of(context).textTheme;

    Widget body;
    if (_driveLoading) {
      body = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: cs.primary),
            const SizedBox(height: 12),
            Text(
              'Loading Google Drive…',
              style: textTheme.bodyMedium?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.45),
              ),
            ),
          ],
        ),
      );
    } else if (_driveError != null) {
      body = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.cloud_off_rounded,
              size: 36,
              color: cs.onSurface.withValues(alpha: 0.25),
            ),
            const SizedBox(height: 12),
            Text(
              _driveError!,
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.45),
              ),
            ),
            const SizedBox(height: 14),
            ElevatedButton.icon(
              onPressed: () => unawaited(_loadDriveItems()),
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
      );
    } else if (items.isEmpty) {
      body = Center(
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
                _searchQuery.isNotEmpty
                    ? Icons.folder_off_rounded
                    : Icons.folder_open_rounded,
                size: 32,
                color: cs.onSurface.withValues(alpha: 0.25),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              _searchQuery.isNotEmpty
                  ? 'No files match your search'
                  : 'Nothing here',
              style: textTheme.bodyMedium?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.45),
              ),
            ),
          ],
        ),
      );
    } else {
      body = ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
        children: [
          if (folders.isNotEmpty) ...[
            _sectionLabel(cs, 'Folders', folders.length),
            const SizedBox(height: 6),
            ...folders.map((f) => _buildDriveCard(cs, f)),
          ],
          if (folders.isNotEmpty && files.isNotEmpty)
            const SizedBox(height: 16),
          if (files.isNotEmpty) ...[
            _sectionLabel(cs, 'Files', files.length),
            const SizedBox(height: 6),
            ...files.map((f) => _buildDriveCard(cs, f)),
          ],
        ],
      );
    }

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: cs.outlineVariant.withValues(alpha: 0.15),
              ),
            ),
          ),
          child: Row(
            children: [
              if (_driveTrail.length > 1)
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: InkWell(
                    onTap: _driveGoBack,
                    borderRadius: BorderRadius.circular(8),
                    mouseCursor: SystemMouseCursors.click,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.arrow_back_rounded,
                            size: 16,
                            color: cs.onSurface.withValues(alpha: 0.6),
                          ),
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
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: cs.tertiary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _driveViewIcon(_driveView!),
                      size: 14,
                      color: cs.tertiary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _driveViewTitle(_driveView!),
                      style: textTheme.bodySmall?.copyWith(
                        color: cs.tertiary,
                        fontWeight: FontWeight.w600,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(child: _buildDriveTrail(cs)),
              if (_driveView == DriveView.myDrive) ...[
                const SizedBox(width: 8),
                IconButton(
                  onPressed:
                      driveBusy || _driveRefreshing ? null : _refreshDrive,
                  tooltip: 'Refresh',
                  style: IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    // Sized to match the height of the Upload / New Folder
                    // buttons next to it so the action bar reads as one row.
                    minimumSize: const Size(36, 36),
                    padding: EdgeInsets.zero,
                    foregroundColor: cs.tertiary,
                    backgroundColor: cs.tertiary.withValues(alpha: 0.08),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  icon: _driveRefreshing
                      ? SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: cs.tertiary,
                          ),
                        )
                      : const Icon(Icons.refresh_rounded, size: 16),
                ),
                const SizedBox(width: 8),
                _driveBarActionButton(
                  cs,
                  icon: Icons.cloud_upload_rounded,
                  label: 'Upload',
                  bg: cs.tertiary,
                  fg: cs.onTertiary,
                  onTap: _uploadToDrive,
                  enabled: !driveBusy && _driveCanEdit,
                  loading: _driveUploading,
                ),
                const SizedBox(width: 8),
                _driveBarActionButton(
                  cs,
                  icon: Icons.create_new_folder_outlined,
                  label: 'New Folder',
                  bg: cs.primary,
                  fg: cs.onPrimary,
                  onTap: _createDriveFolder,
                  enabled: !driveBusy && _driveCanEdit,
                  loading: _driveCreatingFolder,
                ),
              ],
            ],
          ),
        ),
        Expanded(child: body),
      ],
    );
  }

  Widget _buildDriveTrail(ColorScheme cs) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (int i = 0; i < _driveTrail.length; i++) ...[
            if (i > 0)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Icon(
                  Icons.chevron_right_rounded,
                  size: 16,
                  color: cs.onSurface.withValues(alpha: 0.3),
                ),
              ),
            InkWell(
              onTap: i < _driveTrail.length - 1
                  ? () => _navigateToDriveTrail(i)
                  : null,
              borderRadius: BorderRadius.circular(6),
              mouseCursor: i < _driveTrail.length - 1
                  ? SystemMouseCursors.click
                  : SystemMouseCursors.basic,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: i == _driveTrail.length - 1
                      ? cs.tertiary.withValues(alpha: 0.08)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  _driveTrail[i].name,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: i == _driveTrail.length - 1
                        ? cs.tertiary
                        : cs.onSurface.withValues(alpha: 0.55),
                    fontWeight: i == _driveTrail.length - 1
                        ? FontWeight.w600
                        : FontWeight.w500,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDriveCard(ColorScheme cs, _FileItem item) {
    return FileManagerItemCard(
      itemName: item.name,
      isFolder: item.isFolder,
      isPredefined: true,
      isTrash: item.isTrash,
      isSelected: false,
      childCount: item.isFolder ? _driveChildCounts[item.id] : 0,
      icon: _iconForType(item.type),
      iconColor: _colorForType(item.type, cs),
      typeSubtitle: item.isFolder
          ? 'Folder'
          : '${_typeLabel(item.type)} · ${_formatBytes(item.sizeBytes)}',
      relativeDate: _formatRelativeDate(item.modifiedAt),
      date: _formatDate(item.modifiedAt),
      trashOpacity: 1,
      permissionType: null,
      isTrashMode: false,
      customMenuActions: _driveMenuActions(item),
      onTap: () => item.isFolder
          ? _openDriveFolder(item)
          : setState(() => _selectedFile = item),
      onMenuAction: (value) => _handleDriveMenuAction(value, item),
    );
  }

  /// Reloads the currently opened Drive folder/view from the server.
  ///
  /// A manual refresh runs silently: the visible list is kept and updated in
  /// place, and only this button's spinner shows progress — the body must not
  /// flash its full-screen loading state on a refresh.
  Future<void> _refreshDrive() async {
    final email = _driveBrowseEmail;
    if (email == null || _driveView != DriveView.myDrive) return;
    if (_driveRefreshing ||
        _driveLoading ||
        _driveCreatingFolder ||
        _driveUploading) {
      return;
    }
    if (mounted) setState(() => _driveRefreshing = true);
    if (mounted) ToastService.show('Refreshing Google Drive…');
    try {
      final sw = Stopwatch()..start();
      await _loadDriveItems(silent: true);
      // Keep the button loader visible long enough to register the refresh —
      // a fast response would otherwise flash the spinner imperceptibly.
      const minVisible = Duration(milliseconds: 600);
      final remaining = minVisible - sw.elapsed;
      if (remaining > Duration.zero) {
        await Future<void>.delayed(remaining);
      }
    } finally {
      if (mounted) setState(() => _driveRefreshing = false);
    }
  }

  /// Compact action button for the Drive browser bar (Upload / New Folder).
  /// Styled exactly like the regular file browser's action buttons
  /// (`_buildUploadButton` / `_buildNewFolderButton`): [bg]/[fg] carry the
  /// active colors, and while [loading] the icon is replaced by a spinner
  /// and the button stays styled active but untappable — shown until the
  /// folder is created or the upload finishes.
  Widget _driveBarActionButton(
    ColorScheme cs, {
    required IconData icon,
    required String label,
    required Color bg,
    required Color fg,
    required VoidCallback onTap,
    bool enabled = true,
    bool loading = false,
  }) {
    final active = enabled && !loading;
    final textTheme = Theme.of(context).textTheme;
    return ElevatedButton.icon(
      onPressed: active ? onTap : null,
      style: ElevatedButton.styleFrom(
        backgroundColor: active || loading
            ? bg
            : cs.onSurface.withValues(alpha: 0.08),
        foregroundColor: active || loading
            ? fg
            : cs.onSurface.withValues(alpha: 0.35),
        elevation: 0,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      icon: loading
          ? SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2, color: fg),
            )
          : Icon(icon, size: 16),
      label: Text(
        label,
        style: textTheme.bodySmall?.copyWith(
          fontWeight: FontWeight.w600,
          color: active || loading
              ? fg
              : cs.onSurface.withValues(alpha: 0.35),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final sw = MediaQuery.of(context).size.width;
    final sh = MediaQuery.of(context).size.height;
    final isPreviewOpen = _selectedFile != null;

    return Dialog(
      insetPadding: EdgeInsets.symmetric(
        horizontal: sw < 700 ? 8 : 28,
        vertical: sh < 500 ? 8 : 20,
      ),
      backgroundColor: cs.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: SizedBox(
        width: sw * 0.90,
        height: sh * 0.90,
        child: Column(
          children: [
            _buildHeader(cs),
            Divider(height: 1, color: cs.outlineVariant.withValues(alpha: 0.2)),
            Expanded(
              child: Row(
                children: [
                  // Quick-access sidebar
                  SizedBox(width: 200, child: _buildSidebar(cs)),
                  VerticalDivider(
                    width: 1,
                    thickness: 1,
                    color: cs.outlineVariant.withValues(alpha: 0.2),
                  ),
                  // File browser
                  Expanded(
                    flex: isPreviewOpen ? 55 : 100,
                    child: _buildFileBrowser(cs),
                  ),
                  // Preview panel
                  if (isPreviewOpen) ...[
                    VerticalDivider(
                      width: 1,
                      thickness: 1,
                      color: cs.outlineVariant.withValues(alpha: 0.2),
                    ),
                    Expanded(flex: 45, child: _buildPreviewPanel(cs)),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── HEADER ───────────────────────────────────────────────────────────────

  Widget _buildHeader(ColorScheme cs) {
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 18, 16, 14),
      child: Row(
        children: [
          // Left: Icon + Title
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: cs.onSurface.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.storage_rounded, color: cs.onSurface, size: 20),
          ),
          const SizedBox(width: 14),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'File Manager',
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 1),
              Text(
                '${_fileManagerRows.where((r) => r.folderOrFile == 'file' && !r.trash && !r.rowDeleted).length} files · ${_fileManagerRows.where((r) => r.folderOrFile == 'folder' && !r.trash && !r.rowDeleted).length} folders',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: cs.onSurface.withValues(alpha: 0.45),
                  fontSize: 11,
                ),
              ),
            ],
          ),
          // Center: Search bar
          Expanded(
            child: Center(
              child: SizedBox(
                width: 460,
                child: CustomTextField(
                  controller: _searchCtrl,
                  hintText: 'Search files...',
                  showLeadingIcon: true,
                  leadingIcon: Icons.search_rounded,
                  validate: false,
                  fillColor: cs.primary.withValues(alpha: 0.05),
                  onChanged: (v) => setState(() {
                    _searchQuery = v;
                    if (v.isNotEmpty &&
                        _activeCategory != _QuickCategory.allFiles) {
                      _activeCategory = _QuickCategory.allFiles;
                      _currentFolderId = _rootId;
                      _selectedFile = null;
                      _breadcrumbs
                        ..clear()
                        ..add((id: _rootId, name: 'All Files'));
                    }
                  }),
                  suffix: _searchQuery.isNotEmpty
                      ? InkWell(
                          onTap: () => setState(() {
                            _searchQuery = '';
                            _searchCtrl.clear();
                          }),
                          borderRadius: BorderRadius.circular(6),
                          mouseCursor: SystemMouseCursors.click,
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
              ),
            ),
          ),
          const SizedBox(width: 8),
          TextButton.icon(
            onPressed: () => Navigator.of(context).pop(),
            style: TextButton.styleFrom(
              backgroundColor: Colors.red.withValues(alpha: 0.15),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
                side: BorderSide(color: Colors.red.withValues(alpha: 0.3)),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            ),
            icon: const Icon(Icons.close_rounded, size: 16, color: Colors.red),
            label: Text(
              'Close',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Colors.red,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── BREADCRUMB (used inside file browser action bar) ──────────────────

  Widget _buildBreadcrumbTrail(ColorScheme cs) {
    // Only show breadcrumbs when inside a folder (not at root)
    if (_breadcrumbs.length <= 1) return const SizedBox.shrink();

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          // Show "All Files" as home icon
          InkWell(
            onTap: () => _navigateToBreadcrumb(0),
            borderRadius: BorderRadius.circular(6),
            mouseCursor: SystemMouseCursors.click,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Icon(
                Icons.home_rounded,
                size: 16,
                color: cs.onSurface.withValues(alpha: 0.55),
              ),
            ),
          ),
          // Show remaining path
          for (int i = 1; i < _breadcrumbs.length; i++) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Icon(
                Icons.chevron_right_rounded,
                size: 16,
                color: cs.onSurface.withValues(alpha: 0.3),
              ),
            ),
            InkWell(
              onTap: i < _breadcrumbs.length - 1
                  ? () => _navigateToBreadcrumb(i)
                  : null,
              borderRadius: BorderRadius.circular(6),
              mouseCursor: i < _breadcrumbs.length - 1
                  ? SystemMouseCursors.click
                  : SystemMouseCursors.basic,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: i == _breadcrumbs.length - 1
                      ? cs.tertiary.withValues(alpha: 0.08)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  _breadcrumbs[i].name,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: i == _breadcrumbs.length - 1
                        ? cs.tertiary
                        : cs.onSurface.withValues(alpha: 0.55),
                    fontWeight: i == _breadcrumbs.length - 1
                        ? FontWeight.w600
                        : FontWeight.w500,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ── UPLOAD BUTTON ──────────────────────────────────────────────────────

  Widget _buildUploadButton(ColorScheme cs) {
    return ElevatedButton.icon(
      onPressed: _isUploading ? null : _pickAndUpload,
      style: ElevatedButton.styleFrom(
        backgroundColor: cs.tertiary,
        foregroundColor: cs.onTertiary,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      icon: _isUploading
          ? SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: cs.onTertiary,
              ),
            )
          : const Icon(Icons.cloud_upload_rounded, size: 16),
      label: Text(
        _isUploading ? 'Uploading...' : 'Upload',
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: cs.onTertiary,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildNewFolderButton(ColorScheme cs) {
    return ElevatedButton.icon(
      onPressed: _createNewFolder,
      style: ElevatedButton.styleFrom(
        backgroundColor: cs.primary,
        foregroundColor: cs.onPrimary,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      icon: const Icon(Icons.create_new_folder_outlined, size: 16),
      label: Text(
        'New Folder',
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: cs.onPrimary,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildEmptyTrashButton(ColorScheme cs) {
    return ElevatedButton.icon(
      onPressed: _emptyTrash,
      style: ElevatedButton.styleFrom(
        backgroundColor: Colors.red,
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      icon: const Icon(Icons.delete_forever_rounded, size: 16),
      label: Text(
        'Empty Trash',
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: Colors.white,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildSidebar(ColorScheme cs) {
    return Container(
      color: cs.surfaceContainerHighest.withValues(alpha: 0.12),
      child: ListView(
        // Horizontal padding lives on the two groups below so the divider
        // between them can span the sidebar edge-to-edge.
        padding: const EdgeInsets.symmetric(vertical: 12),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Column(
              children: [
                _sidebarItem(
                  cs,
                  _QuickCategory.allFiles,
                  Icons.folder_open_rounded,
                  'All Files',
                ),
                _sidebarItem(
                  cs,
                  _QuickCategory.recent,
                  Icons.schedule_rounded,
                  'Recent',
                ),
                _sidebarItem(
                  cs,
                  _QuickCategory.documents,
                  Icons.article_outlined,
                  'Documents',
                ),
                _sidebarItem(
                  cs,
                  _QuickCategory.images,
                  Icons.image_outlined,
                  'Images',
                ),
                _sidebarItem(
                  cs,
                  _QuickCategory.archives,
                  Icons.folder_zip_outlined,
                  'Archives',
                ),
                _sidebarItem(
                  cs,
                  _QuickCategory.trash,
                  Icons.delete_outline_rounded,
                  'Trash',
                ),
                Card(
                  margin: const EdgeInsets.only(top: 8, bottom: 8),
                  color: cs.outline.withValues(alpha: 0.4),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(
                      color: cs.outlineVariant.withValues(alpha: 0.15),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: _buildStorageSection(cs),
                  ),
                ),
              ],
            ),
          ),
          // The Drive section (and its divider) is permission-gated: users
          // without any Drive permission never see it at all. The whole
          // feature is additionally switched off this release (see
          // [GoogleDriveService.featureEnabled]).
          if (GoogleDriveService.featureEnabled &&
              GoogleDriveService.instance.hasDriveAccess) ...[
            // Full-bleed divider (no spacing left/right).
            Container(
              height: 1,
              color: cs.outlineVariant.withValues(alpha: 0.2),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 12, left: 10, right: 10),
              child: _buildDriveSection(cs),
            ),
          ],
        ],
      ),
    );
  }

  Widget _sidebarItem(
    ColorScheme cs,
    _QuickCategory cat,
    IconData icon,
    String label,
  ) {
    final isActive =
        _activeCategory == cat &&
        (_currentFolderId == _rootId ||
            cat == _QuickCategory.allFiles ||
            cat == _QuickCategory.trash);
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => _selectCategory(cat),
          borderRadius: BorderRadius.circular(8),
          hoverColor: cs.tertiary.withValues(alpha: 0.06),
          mouseCursor: SystemMouseCursors.click,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: isActive
                  ? cs.tertiary.withValues(alpha: 0.08)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 18,
                  color: isActive
                      ? cs.tertiary
                      : cs.onSurface.withValues(alpha: 0.5),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontWeight: isActive ? FontWeight.w600 : FontWeight.w500,
                      color: isActive
                          ? cs.tertiary
                          : cs.onSurface.withValues(alpha: 0.65),
                    ),
                  ),
                ),
                if (isActive)
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: cs.tertiary,
                      shape: BoxShape.circle,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── FILE BROWSER ─────────────────────────────────────────────────────────

  String get _activeTabName {
    return switch (_activeCategory) {
      _QuickCategory.allFiles => 'All Files',
      _QuickCategory.recent => 'Recent',
      _QuickCategory.documents => 'Documents',
      _QuickCategory.images => 'Images',
      _QuickCategory.archives => 'Archives',
      _QuickCategory.trash => 'Trash',
    };
  }

  IconData get _activeTabIcon {
    return switch (_activeCategory) {
      _QuickCategory.allFiles => Icons.folder_open_rounded,
      _QuickCategory.recent => Icons.schedule_rounded,
      _QuickCategory.documents => Icons.article_outlined,
      _QuickCategory.images => Icons.image_outlined,
      _QuickCategory.archives => Icons.folder_zip_outlined,
      _QuickCategory.trash => Icons.delete_outline_rounded,
    };
  }

  bool get _isTrashMode => _activeCategory == _QuickCategory.trash;

  Widget _buildFileBrowser(ColorScheme cs) {
    if (_driveView != null) return _buildDriveBrowser(cs);
    final items = _currentItems();

    final canGoBack = _breadcrumbs.length > 1;

    return Column(
      children: [
        // Action bar: [Back] [Breadcrumb] ... [Items] [Upload/New Folder or Empty Trash]
        Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: cs.outlineVariant.withValues(alpha: 0.15),
              ),
            ),
          ),
          child: Row(
            children: [
              // Back button
              if (canGoBack && !_isTrashMode)
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: () =>
                          _navigateToBreadcrumb(_breadcrumbs.length - 2),
                      borderRadius: BorderRadius.circular(8),
                      mouseCursor: SystemMouseCursors.click,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.arrow_back_rounded,
                              size: 16,
                              color: cs.onSurface.withValues(alpha: 0.6),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Back',
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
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
              if (canGoBack && !_isTrashMode)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Container(
                    width: 1,
                    height: 20,
                    color: cs.outlineVariant.withValues(alpha: 0.3),
                  ),
                ),
              // Current tab name (only show when at root or in trash)
              if (_currentFolderId == _rootId || _isTrashMode)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: _isTrashMode
                        ? Colors.red.withValues(alpha: 0.08)
                        : cs.tertiary.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _activeTabIcon,
                        size: 14,
                        color: _isTrashMode ? Colors.red : cs.tertiary,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _activeTabName,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: _isTrashMode ? Colors.red : cs.tertiary,
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              // Breadcrumb path (only when not in trash and inside a folder)
              if (!_isTrashMode) ...[
                if (_breadcrumbs.length > 1) const SizedBox(width: 8),
                Expanded(child: _buildBreadcrumbTrail(cs)),
              ] else
                const Spacer(),
              const SizedBox(width: 8),
              if (_isTrashMode)
                _buildEmptyTrashButton(cs)
              else if (_activeCategory == _QuickCategory.allFiles &&
                  _canUploadInCurrentFolder()) ...[
                _buildUploadButton(cs),
                const SizedBox(width: 8),
                _buildNewFolderButton(cs),
              ],
            ],
          ),
        ),
        // Trash info banner
        if (_isTrashMode)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            color: Colors.red.withValues(alpha: 0.05),
            child: Row(
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 16,
                  color: Colors.red.withValues(alpha: 0.6),
                ),
                const SizedBox(width: 8),
                Text(
                  'Files in trash will be permanently deleted after 15 days',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Colors.red.withValues(alpha: 0.7),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
        // Content
        Expanded(
          child: items.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 72,
                        height: 72,
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerHighest.withValues(
                            alpha: 0.4,
                          ),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.folder_off_rounded,
                          size: 32,
                          color: cs.onSurface.withValues(alpha: 0.25),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        _searchQuery.isNotEmpty
                            ? 'No files match your search'
                            : 'This folder is empty',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: cs.onSurface.withValues(alpha: 0.45),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _searchQuery.isNotEmpty
                            ? 'Try a different keyword'
                            : 'Upload files to get started',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: cs.onSurface.withValues(alpha: 0.3),
                        ),
                      ),
                    ],
                  ),
                )
              : _buildFileList(cs, items),
        ),
      ],
    );
  }

  Widget _buildFileList(ColorScheme cs, List<_FileItem> items) {
    // Separate folders and files for section headers
    final folders = items.where((f) => f.isFolder).toList();
    final files = items.where((f) => !f.isFolder).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
      children: [
        if (folders.isNotEmpty) ...[
          _sectionLabel(cs, 'Folders', folders.length),
          const SizedBox(height: 6),
          ...folders.map((f) => _buildFileCard(cs, f)),
        ],
        if (folders.isNotEmpty && files.isNotEmpty) const SizedBox(height: 16),
        if (files.isNotEmpty) ...[
          _sectionLabel(cs, 'Files', files.length),
          const SizedBox(height: 6),
          ...files.map((f) => _buildFileCard(cs, f)),
        ],
      ],
    );
  }

  Widget _sectionLabel(ColorScheme cs, String label, int count) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Row(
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
      ),
    );
  }

  Widget _buildFileCard(ColorScheme cs, _FileItem item) {
    final isSelected = _selectedFile?.id == item.id;
    final icon = _iconForType(item.type);
    final color = _colorForType(item.type, cs);
    final childCount = item.isFolder ? _childCount(item.id) : 0;
    final trashOpacity = item.isTrash && _activeCategory != _QuickCategory.trash
        ? 0.35
        : 1.0;
    final folderId = item.isFolder ? item.id : item.parentId;

    return FileManagerItemCard(
      itemName: item.name,
      isFolder: item.isFolder,
      isPredefined: item.isPredefined,
      isTrash: item.isTrash,
      isSelected: isSelected,
      childCount: childCount,
      icon: icon,
      iconColor: color,
      typeSubtitle:
          '${_typeLabel(item.type)} · ${_formatBytes(item.sizeBytes)}',
      relativeDate: _formatRelativeDate(item.modifiedAt),
      date: _formatDate(item.modifiedAt),
      trashOpacity: trashOpacity,
      permissionType: item.isFolder
          ? _getFolderPermissionType(folderId)
          : _getFolderPermissionType(item.parentId),
      isTrashMode: _isTrashMode,
      onTap: () => item.isFolder
          ? _openFolder(item)
          : setState(() => _selectedFile = item),
      onMenuAction: (value) => _handleMenuAction(value, item),
    );
  }

  // ── PREVIEW PANEL ────────────────────────────────────────────────────────

  // ── Drive PDF preview (mirrors the app-file preview panel) ────────────

  Uint8List? _drivePreviewBytes;
  String? _drivePreviewBlobUrl;
  bool _drivePreviewLoading = false;
  String? _drivePreviewError;
  String? _drivePreviewKey;

  /// Releases cached Drive-preview bytes and the web blob URL, if any.
  void _disposeDrivePreview() {
    final blobUrl = _drivePreviewBlobUrl;
    if (blobUrl != null) platform_viewer.revokeBlobUrl(blobUrl);
    _drivePreviewBytes = null;
    _drivePreviewBlobUrl = null;
    _drivePreviewLoading = false;
    _drivePreviewError = null;
    _drivePreviewKey = null;
  }

  /// Fetches the selected Drive PDF's bytes once per selection. Re-invoked on
  /// every build of the preview panel; a matching key means work is already
  /// in flight or done.
  void _ensureDrivePreviewLoaded(_FileItem file) {
    final key = '${_driveBrowseEmail ?? ''}|${file.id}';
    if (_drivePreviewKey == key) return;

    _disposeDrivePreview();
    _drivePreviewKey = key;
    final email = _driveBrowseEmail;
    if (email == null) {
      _drivePreviewError = 'No Google Drive account selected.';
      return;
    }
    final cached = GoogleDriveService.instance.getCachedFileBytes(
      email,
      file.id,
    );
    if (cached != null && cached.isNotEmpty) {
      _drivePreviewBytes = cached;
      if (kIsWeb) {
        _drivePreviewBlobUrl = platform_viewer.createBlobUrlFromBytes(cached);
      }
      _drivePreviewLoading = false;
      _drivePreviewError = null;
      return;
    }
    _drivePreviewLoading = true;
    unawaited(() async {
      try {
        final bytes = await GoogleDriveService.instance.downloadFile(
          email: email,
          fileId: file.id,
        );
        if (!mounted || _drivePreviewKey != key) return;
        setState(() {
          _drivePreviewBytes = bytes;
          if (kIsWeb) {
            _drivePreviewBlobUrl = platform_viewer.createBlobUrlFromBytes(
              bytes,
            );
          }
          _drivePreviewLoading = false;
        });
      } on DriveException catch (e) {
        if (!mounted || _drivePreviewKey != key) return;
        setState(() {
          _drivePreviewLoading = false;
          _drivePreviewError = e.friendlyMessage(isDriveAdmin: _isDriveAdmin);
        });
      } catch (_) {
        if (!mounted || _drivePreviewKey != key) return;
        setState(() {
          _drivePreviewLoading = false;
          _drivePreviewError = 'Could not load this PDF from Google Drive.';
        });
      }
    }());
  }

  /// Inline Drive PDF viewer body — loading / error / rendered states.
  Widget _buildDrivePdfBody(ColorScheme cs, _FileItem file) {
    if (_drivePreviewLoading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: cs.primary),
            const SizedBox(height: 12),
            Text(
              'Loading PDF from Google Drive…',
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
        ),
      );
    }

    final error = _drivePreviewError;
    if (error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, size: 40, color: cs.error),
            const SizedBox(height: 12),
            SizedBox(
              width: MediaQuery.of(context).size.width * 0.3,
              child: Text(
                error,
                textAlign: TextAlign.center,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton.icon(
                  onPressed: () => setState(() => _drivePreviewKey = null),
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text('Try Again'),
                ),
                const SizedBox(width: 4),
                TextButton.icon(
                  onPressed: () => _openExternalLink(file.openInDriveUrl),
                  icon: const Icon(Icons.open_in_new_rounded, size: 16),
                  label: const Text('Open in Drive'),
                ),
              ],
            ),
          ],
        ),
      );
    }

    final bytes = _drivePreviewBytes;
    if (bytes == null) return const SizedBox.shrink();

    return Column(
      children: [
        Expanded(
          child: kIsWeb
              ? platform_viewer.buildWebPdfViewer(_drivePreviewBlobUrl!)
              : SfPdfViewer.memory(
                  bytes,
                  canShowScrollHead: false,
                  pageLayoutMode: PdfPageLayoutMode.continuous,
                ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest.withValues(alpha: 0.15),
            border: Border(
              top: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.2)),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  file.name,
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPreviewPanel(ColorScheme cs) {
    final file = _selectedFile!;
    final icon = _iconForType(file.type);
    final color = _colorForType(file.type, cs);
    final hasUrl = file.fileUrl != null && file.fileUrl!.isNotEmpty;
    final isPdf = file.type == _FileType.pdf;
    final isImage = file.type == _FileType.image;
    final canPreview = hasUrl && (isPdf || isImage);
    final secureUrl = canPreview ? resolveStorageUrl(file.fileUrl!) : null;
    final isDrivePdf = file.isDrive && !file.isFolder && isPdf;
    if (isDrivePdf) {
      _ensureDrivePreviewLoaded(file);
    } else if (_drivePreviewKey != null) {
      // Selection moved away from a Drive PDF — release cached bytes/blob.
      _disposeDrivePreview();
    }

    return Column(
      children: [
        // Header
        Container(
          padding: const EdgeInsets.fromLTRB(20, 14, 12, 14),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: cs.outlineVariant.withValues(alpha: 0.2),
              ),
            ),
          ),
          child: Row(
            children: [
              Text(
                'Preview',
                style: Theme.of(
                  context,
                ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              // Open in full viewer button
              if (canPreview)
                IconButton(
                  icon: Icon(
                    Icons.open_in_new_rounded,
                    size: 18,
                    color: cs.onSurface.withValues(alpha: 0.5),
                  ),
                  tooltip: 'Open in full viewer',
                  onPressed: () {
                    Navigator.of(context).pop();
                    openFileViewer(context, file.fileUrl!, title: file.name);
                  },
                  style: IconButton.styleFrom(
                    backgroundColor: cs.surfaceContainerHighest.withValues(
                      alpha: 0.3,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    minimumSize: const Size(32, 32),
                  ),
                ),
              // Download button
              if (hasUrl)
                IconButton(
                  icon: Icon(
                    Icons.download_rounded,
                    size: 18,
                    color: cs.onSurface.withValues(alpha: 0.5),
                  ),
                  tooltip: 'Download',
                  onPressed: () async {
                    // downloadFile resolves the URL internally — pass the raw fileUrl
                    final result = await downloadFile(
                      file.fileUrl!,
                      fileName: file.name,
                    );
                    if (mounted) {
                      if (result != null) {
                        ToastService.show('Download started');
                      } else {
                        ToastService.show(
                          'Download failed',
                          type: ToastType.error,
                        );
                      }
                    }
                  },
                  style: IconButton.styleFrom(
                    backgroundColor: cs.surfaceContainerHighest.withValues(
                      alpha: 0.3,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    minimumSize: const Size(32, 32),
                  ),
                ),
              if (isDrivePdf && _drivePreviewBytes != null)
                IconButton(
                  icon: Icon(
                    Icons.download_rounded,
                    size: 18,
                    color: cs.onSurface.withValues(alpha: 0.5),
                  ),
                  tooltip: 'Download',
                  onPressed: () async {
                    final result = await platform_viewer.downloadPdfBytes(
                      _drivePreviewBytes!,
                      file.name,
                    );
                    if (mounted) {
                      ToastService.show(
                        result != null
                            ? 'Downloaded successfully'
                            : 'Download failed',
                        type: result != null
                            ? ToastType.success
                            : ToastType.error,
                      );
                    }
                  },
                  style: IconButton.styleFrom(
                    backgroundColor: cs.surfaceContainerHighest.withValues(
                      alpha: 0.3,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    minimumSize: const Size(32, 32),
                  ),
                ),
              const SizedBox(width: 4),
              IconButton(
                icon: Icon(
                  Icons.close_rounded,
                  size: 18,
                  color: cs.onSurface.withValues(alpha: 0.5),
                ),
                onPressed: () => setState(() {
                  _disposeDrivePreview();
                  _selectedFile = null;
                }),
                style: IconButton.styleFrom(
                  backgroundColor: cs.surfaceContainerHighest.withValues(
                    alpha: 0.3,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  minimumSize: const Size(32, 32),
                ),
              ),
            ],
          ),
        ),
        // Body
        if (isDrivePdf)
          Expanded(child: _buildDrivePdfBody(cs, file))
        else if (canPreview && isPdf && secureUrl != null)
          Expanded(
            child: Column(
              children: [
                // Inline PDF viewer
                Expanded(
                  child: StoragePdfFrame(url: secureUrl),
                ),
                // Compact info bar below PDF
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest.withValues(alpha: 0.15),
                    border: Border(
                      top: BorderSide(
                        color: cs.outlineVariant.withValues(alpha: 0.2),
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          file.name,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(fontWeight: FontWeight.w600),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (!file.isPredefined)
                        _actionIconBtn(
                          cs,
                          Icons.delete_outline_rounded,
                          Colors.red,
                          onTap: () {
                            _deleteItem(file);
                          },
                        ),
                    ],
                  ),
                ),
              ],
            ),
          )
        else if (canPreview && isImage && secureUrl != null)
          Expanded(
            child: Column(
              children: [
                // Inline image viewer
                Expanded(
                  child: InteractiveViewer(
                    minScale: 0.5,
                    maxScale: 5.0,
                    child: Center(
                      // Through the image cache: decrypts encrypted files.
                      child: Image(
                        image: storageImageProvider(secureUrl),
                        fit: BoxFit.contain,
                        errorBuilder: (_, e, s) => Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.broken_image_rounded,
                              size: 48,
                              color: cs.onSurface.withValues(alpha: 0.3),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Failed to load image',
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: cs.onSurface.withValues(alpha: 0.4),
                                  ),
                            ),
                          ],
                        ),
                        loadingBuilder: (context, child, loadingProgress) {
                          if (loadingProgress == null) return child;
                          return Center(
                            child: CircularProgressIndicator(
                              value: loadingProgress.expectedTotalBytes != null
                                  ? loadingProgress.cumulativeBytesLoaded /
                                        loadingProgress.expectedTotalBytes!
                                  : null,
                              color: cs.primary,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
                // Compact info bar below image
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest.withValues(alpha: 0.15),
                    border: Border(
                      top: BorderSide(
                        color: cs.outlineVariant.withValues(alpha: 0.2),
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          file.name,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(fontWeight: FontWeight.w600),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text(
                        _formatBytes(file.sizeBytes),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: cs.onSurface.withValues(alpha: 0.4),
                          fontSize: 11,
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (!file.isPredefined)
                        _actionIconBtn(
                          cs,
                          Icons.delete_outline_rounded,
                          Colors.red,
                          onTap: () {
                            _deleteItem(file);
                          },
                        ),
                    ],
                  ),
                ),
              ],
            ),
          )
        else
          // Non-previewable file: show details view
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  Container(
                    width: 88,
                    height: 88,
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: color.withValues(alpha: 0.15)),
                    ),
                    child: Icon(icon, size: 44, color: color),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    file.name,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      _typeLabel(file.type),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: color,
                        fontWeight: FontWeight.w600,
                        fontSize: 11,
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  _detailCard(cs, [
                    ('Size', _formatBytes(file.sizeBytes)),
                    ('Type', _typeLabel(file.type)),
                    ('Modified', _formatDate(file.modifiedAt)),
                    ('Relative', _formatRelativeDate(file.modifiedAt)),
                    if (file.ownerLabel != null && file.ownerLabel!.isNotEmpty)
                      ('Owner', file.ownerLabel!),
                  ]),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      if (file.isDrive)
                        Expanded(
                          child: _actionBtn(
                            cs,
                            Icons.open_in_new_rounded,
                            'Open in Google Drive',
                            cs.tertiary,
                            onTap: () => _openExternalLink(file.openInDriveUrl),
                          ),
                        )
                      else ...[
                        if (hasUrl)
                          Expanded(
                            child: _actionBtn(
                              cs,
                              Icons.download_rounded,
                              'Download',
                              cs.tertiary,
                              onTap: () async {
                                final result = await downloadFile(
                                  file.fileUrl!,
                                  fileName: file.name,
                                );
                                if (mounted) {
                                  if (result != null) {
                                    ToastService.show('Download started');
                                  } else {
                                    ToastService.show(
                                      'Download failed',
                                      type: ToastType.error,
                                    );
                                  }
                                }
                              },
                            ),
                          ),
                        if (hasUrl) const SizedBox(width: 8),
                        if (!file.isPredefined)
                          _actionIconBtn(
                            cs,
                            Icons.delete_outline_rounded,
                            Colors.red,
                            onTap: () {
                              _deleteItem(file);
                            },
                          ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _detailCard(ColorScheme cs, List<(String, String)> rows) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.2)),
      ),
      child: Column(
        children: [
          for (int i = 0; i < rows.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                color: cs.outlineVariant.withValues(alpha: 0.08),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  Text(
                    rows[i].$1,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: cs.onSurface.withValues(alpha: 0.4),
                      fontSize: 12,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    rows[i].$2,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _actionBtn(
    ColorScheme cs,
    IconData icon,
    String label,
    Color color, {
    VoidCallback? onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap ?? () {},
        borderRadius: BorderRadius.circular(10),
        mouseCursor: SystemMouseCursors.click,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: color.withValues(alpha: 0.15)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 6),
              Text(
                label,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _actionIconBtn(
    ColorScheme cs,
    IconData icon,
    Color color, {
    VoidCallback? onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap ?? () {},
        borderRadius: BorderRadius.circular(10),
        mouseCursor: SystemMouseCursors.click,
        child: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: color.withValues(alpha: 0.12)),
          ),
          child: Icon(icon, size: 18, color: color.withValues(alpha: 0.7)),
        ),
      ),
    );
  }

  // ── STORAGE SECTION (compact block in the quick-access sidebar) ─────────

  Widget _buildStorageSection(ColorScheme cs) {
    final textTheme = Theme.of(context).textTheme;
    return ValueListenableBuilder<FirmModel?>(
      valueListenable: Globals.firmDetailsListenable,
      builder: (context, firm, _) {
        final usedBytes = firm?.usedStorage ?? 2_450_000_000.0;
        final allocatedBytes = firm?.allocatedStorage ?? 10_737_418_240.0;
        final pct = allocatedBytes > 0
            ? (usedBytes / allocatedBytes).clamp(0.0, 1.0)
            : 0.0;
        final freeBytes = allocatedBytes - usedBytes;
        final pctDisplay = (pct * 100).toStringAsFixed(1);

        final barColor = pct > 0.9
            ? [const Color(0xFFEF4444), const Color(0xFFDC2626)]
            : pct > 0.75
            ? [const Color(0xFFF59E0B), const Color(0xFFD97706)]
            : [cs.primary.withValues(alpha: 0.7), cs.primary];

        final statusColor = pct > 0.9
            ? Colors.red
            : pct > 0.75
            ? Colors.orange
            : cs.onSurface;

        return Padding(
          padding: const EdgeInsets.fromLTRB(8, 2, 8, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: Icon(
                      Icons.cloud_outlined,
                      size: 15,
                      color: statusColor,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Storage',
                          style: textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          '$pctDisplay% used · ${_formatBytes(freeBytes)} free',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(
                            color: cs.onSurface.withValues(alpha: 0.4),
                            fontSize: 9.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                height: 5,
                decoration: BoxDecoration(
                  color: cs.outline.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(3),
                ),
                child: LayoutBuilder(
                  builder: (ctx, c) {
                    return Align(
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: pct,
                        child: Container(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(colors: barColor),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 5),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    _formatBytes(usedBytes),
                    style: textTheme.bodySmall?.copyWith(
                      color: cs.onSurface.withValues(alpha: 0.35),
                      fontSize: 10,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  Text(
                    _formatBytes(allocatedBytes),
                    style: textTheme.bodySmall?.copyWith(
                      color: cs.onSurface.withValues(alpha: 0.35),
                      fontSize: 10,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
