import 'package:avdok/Global/widgets/app_back_button.dart';
import '../../../Global/functions/case_folder_sync.dart';
import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'dart:async';
import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:uuid/uuid.dart';
import 'package:rxdart/rxdart.dart';

import 'package:avdok/services/globals.dart';
import 'package:avdok/models/firm_model.dart';
import 'package:avdok/database/database.dart';
import 'package:avdok/database/local_to_cloud.dart';
import 'package:avdok/services/supabase_storage_service.dart';
import 'package:avdok/Global/widgets/custom_textfield.dart';
import 'package:avdok/Global/widgets/filter_chip_widget.dart';
import 'package:avdok/Global/toast/toast_service.dart';
import 'package:avdok/Global/Components/confirmation_dialog.dart';
import 'package:avdok/Global/functions/user_permission.dart';
import 'package:avdok/Global/Components/permission_revoked_dialog.dart';
import 'package:avdok/Global/widgets/file_viewer.dart'
    show resolveStorageUrl, storageImageProvider, openFileViewer;
import 'package:avdok/Global/widgets/pdf_viewer.dart' show StoragePdfFrame;
import 'package:avdok/services/download_service.dart';

import '../Common/new_floder_and_permission.dart'
    show NewFolderDialog, showManagePermissionsDialog, showNewFolderDialog;
import '../Common/file_manager_item_card.dart';
import '../Common/move_to_dialog.dart';
import 'package:avdok/services/hierarchy.dart';

// ---------------------------------------------------------------------------
// Data models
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
  });

  bool get isFolder => type == _FileType.folder;
}

enum _QuickCategory { allFiles, recent, documents, images, archives, trash }

const String _rootId = 'root';
const String _trashId = 'trash';

const String _predefinedEmployeesId = '00000000-0000-0000-0000-000000000001';
const String _predefinedClientsId = '00000000-0000-0000-0000-000000000002';
const String _predefinedCasesId = '00000000-0000-0000-0000-000000000003';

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
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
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
// Mixin for shared file-manager logic
// ---------------------------------------------------------------------------

mixin _FileManagerLogic<T extends StatefulWidget> on State<T> {
  String get currentFolderId;

  final AppDatabase _db = AppDatabase.instance;

  List<FileManagerData> fileManagerRows = [];
  List<AppUser> employees = [];
  List<Client> clients = [];
  List<Case> cases = [];
  Set<String> visibleTabIds = {};
  Permission? casePermission;
  Permission? clientPermission;
  Permission? employeePermission;

  bool get _isAdmin =>
      Globals.userDetails?.admin == true ||
      Globals.userDetails?.adminAdvocate == true ||
      Globals.userDetails?.designationId == null;

  bool get _canViewAllCases =>
      _isAdmin || (casePermission?.hasCanViewAll ?? false);

  Set<String> _getAllSubordinateIds(String userId) {
    final Set<String> subordinateIds = {};
    final List<String> queue = [userId];
    while (queue.isNotEmpty) {
      final currentId = queue.removeLast();
      final directSubordinates = employees.where(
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

  List<Case> filteredCases() {
    if (_canViewAllCases) return cases;
    final currentUserId = Globals.userDetails?.userId;
    if (currentUserId == null) return [];
    final visibleUserIds = {
      currentUserId,
      ..._getAllSubordinateIds(currentUserId),
    };
    return cases.where((c) {
      return visibleUserIds.contains(c.applicantAdvocateId) ||
          visibleUserIds.contains(c.respondentAdvocateId);
    }).toList();
  }

  bool canUploadInCurrentFolder() {
    if (currentFolderId == _predefinedCasesId ||
        currentFolderId.startsWith('case_')) {
      if (_isAdmin) return true;
      return casePermission?.hasCanCreate ?? false;
    }
    if (currentFolderId == _predefinedClientsId ||
        currentFolderId.startsWith('client_')) {
      if (_isAdmin) return true;
      return clientPermission?.hasCanCreate ?? false;
    }
    if (currentFolderId == _predefinedEmployeesId ||
        currentFolderId.startsWith('emp_')) {
      if (_isAdmin) return true;
      return employeePermission?.hasCanCreate ?? false;
    }
    if (currentFolderId != _rootId) {
      final type = getFolderPermissionType(currentFolderId);
      return type == 'editor' || type == 'manager';
    }
    return true;
  }

  List<Map<String, String>> parseFolderPermissions(String? permissionJson) {
    if (permissionJson == null || permissionJson.isEmpty) return [];
    try {
      final List<dynamic> decoded = jsonDecode(permissionJson);
      return decoded
          .whereType<Map<String, dynamic>>()
          .map((p) => {
                'user_id': p['user_id']?.toString() ?? '',
                'type': p['type']?.toString() ?? 'viewer',
              })
          .where((p) => p['user_id']!.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  FileManagerData? getFolderRowById(String? folderId) {
    if (folderId == null ||
        folderId.isEmpty ||
        folderId == _rootId ||
        folderId.startsWith('case_') ||
        folderId.startsWith('client_') ||
        folderId.startsWith('emp_') ||
        folderId.startsWith('predefined_')) {
      return null;
    }
    return fileManagerRows.cast<FileManagerData?>().firstWhere(
          (r) => r?.id == folderId && r?.folderOrFile == 'folder',
          orElse: () => null,
        );
  }

  String? getFolderPermissionType(String? folderId) {
    if (_isAdmin) return 'manager';
    if (folderId == null) return null;
    final userId = Globals.userDetails?.id;
    if (userId == null) return null;
    final folder = getFolderRowById(folderId);
    if (folder == null) return null;
    if (folder.permission == null || folder.permission!.isEmpty) {
      return null;
    }
    final perms = parseFolderPermissions(folder.permission);
    for (final p in perms) {
      if (p['user_id'] == userId) {
        return p['type'];
      }
    }
    return null;
  }

  bool isFolderVisibleToUser(FileManagerData row) {
    if (_isAdmin) return true;
    if (row.permission == null || row.permission!.isEmpty) return false;
    final userId = Globals.userDetails?.id;
    if (userId == null) return false;
    final perms = parseFolderPermissions(row.permission);
    return perms.any((p) => p['user_id'] == userId);
  }

  bool isFileAccessible(FileManagerData fileRow) {
    if (_isAdmin) return true;
    final folderId = fileRow.folderId;
    if (folderId == null || folderId.isEmpty || folderId == _rootId) return true;
    if (folderId == _predefinedEmployeesId || folderId.startsWith('emp_')) {
      return visibleTabIds.contains('users_employees');
    }
    if (folderId == _predefinedClientsId || folderId.startsWith('client_')) {
      return visibleTabIds.contains('clients');
    }
    if (folderId == _predefinedCasesId || folderId.startsWith('case_')) {
      return visibleTabIds.contains('cases');
    }
    final folderRow = fileManagerRows.cast<FileManagerData?>().firstWhere(
          (r) => r?.id == folderId && r?.folderOrFile == 'folder',
          orElse: () => null,
        );
    if (folderRow == null) return true;
    return isFolderVisibleToUser(folderRow);
  }

  ({String applicant, String respondent}) getCasePartyNames(Case c) {
    String? applicantName;
    String? respondentName;

    if (c.courtProceeding == 'Applicant') {
      if (c.applicantClientId != null) {
        final client = clients.cast<Client?>().firstWhere(
          (cl) => cl!.id == c.applicantClientId,
          orElse: () => null,
        );
        applicantName = client?.name;
      }
      respondentName = c.respondentName;
    } else if (c.courtProceeding == 'Respondent') {
      applicantName = c.applicantName;
      if (c.respondentClientId != null) {
        final client = clients.cast<Client?>().firstWhere(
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

  _FileItem fmRowToItem(FileManagerData row, String parentId) {
    final isFolder = row.folderOrFile == 'folder';
    final name = isFolder
        ? (row.folderName ?? 'Untitled Folder')
        : (row.fileName ?? 'Untitled');
    return _FileItem(
      id: row.id,
      name: name,
      type: isFolder ? _FileType.folder : typeFromUrl(row.fileUrl ?? row.fileName ?? ''),
      sizeBytes: row.fileSize ?? 0,
      modifiedAt: row.updatedAt ?? row.createdAt,
      parentId: parentId,
      isTrash: row.trash,
      fileUrl: row.fileUrl,
    );
  }

  _FileType typeFromUrl(String urlOrName) {
    final ext = urlOrName.split('.').last.toLowerCase().split('?').first;
    return typeFromExtension(ext);
  }

  _FileType typeFromExtension(String ext) {
    final e = ext.toLowerCase();
    if (['pdf'].contains(e)) return _FileType.pdf;
    if (['jpg', 'jpeg', 'png'].contains(e)) return _FileType.image;
    if (['doc', 'docx', 'txt', 'rtf', 'odt'].contains(e)) return _FileType.document;
    if (['xls', 'xlsx'].contains(e)) return _FileType.spreadsheet;
    if (['mp4', 'mov', 'avi', 'mkv', 'webm'].contains(e)) return _FileType.video;
    if (['mp3', 'wav', 'flac', 'aac', 'ogg', 'm4a'].contains(e)) return _FileType.audio;
    if (['zip'].contains(e)) return _FileType.archive;
    if (['dart', 'js', 'py', 'html', 'css', 'json', 'xml', 'yaml'].contains(e)) {
      return _FileType.code;
    }
    return _FileType.other;
  }

  List<Map<String, String>> buildDefaultRootFolderPermissionsForNonAdmin() {
    return employees
        .where((u) =>
            u.isUser == true &&
            u.rowDeleted == false &&
            u.terminated == false &&
            u.admin != true &&
            u.adminAdvocate != true &&
            u.designationId != null)
        .map((u) => <String, String>{'user_id': u.id, 'type': 'viewer'})
        .toList();
  }

  List<Map<String, String>> resolvePermissionsForNewFolder(
    List<Map<String, String>> requestedPermissions,
  ) {
    if (_isAdmin) return requestedPermissions;
    if (currentFolderId == _rootId) {
      return buildDefaultRootFolderPermissionsForNonAdmin();
    }
    final parentFolder = getFolderRowById(currentFolderId);
    final parentPermissions = parseFolderPermissions(parentFolder?.permission);
    if (parentPermissions.isNotEmpty) {
      return parentPermissions;
    }
    return requestedPermissions;
  }

  List<_FileItem> currentItems({
    required String folderId,
    required _QuickCategory activeCategory,
    required String searchQuery,
  }) {
    if (activeCategory == _QuickCategory.trash) {
      var trashed = fileManagerRows.where((r) => r.trash).toList();
      if (searchQuery.isNotEmpty) {
        trashed = trashed
            .where((r) => (r.fileName ?? r.folderName ?? '')
                .toLowerCase()
                .contains(searchQuery.toLowerCase()))
            .toList();
      }
      trashed.sort((a, b) => (a.fileName ?? a.folderName ?? '')
          .toLowerCase()
          .compareTo((b.fileName ?? b.folderName ?? '').toLowerCase()));
      return trashed.map((r) => fmRowToItem(r, _trashId)).toList();
    }

    final List<_FileItem> items = [];

    if (folderId == _rootId) {
      if (visibleTabIds.contains('users_employees')) {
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
      if (visibleTabIds.contains('clients')) {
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
      if (visibleTabIds.contains('cases')) {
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

      final rootFolders = fileManagerRows.where((r) =>
          r.folderOrFile == 'folder' &&
          (r.folderId == null || r.folderId!.isEmpty || r.folderId == _rootId) &&
          !r.trash &&
          isFolderVisibleToUser(r));
      for (final f in rootFolders) {
        items.add(fmRowToItem(f, _rootId));
      }

      final rootFiles = fileManagerRows.where((r) =>
          r.folderOrFile == 'file' &&
          !r.trash &&
          (r.folderId == null || r.folderId!.isEmpty || r.folderId == _rootId));
      for (final f in rootFiles) {
        items.add(fmRowToItem(f, _rootId));
      }
    } else if (folderId == _predefinedEmployeesId) {
      for (final emp in employees) {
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
      final empUserFolders = fileManagerRows.where((r) =>
          r.folderOrFile == 'folder' &&
          r.folderId == _predefinedEmployeesId &&
          !r.trash &&
          isFolderVisibleToUser(r));
      for (final f in empUserFolders) {
        items.add(fmRowToItem(f, folderId));
      }
    } else if (folderId.startsWith('emp_')) {
      final empId = folderId.substring(4);
      final emp = employees.cast<AppUser?>().firstWhere(
            (e) => e!.id == empId,
            orElse: () => null,
          );
      if (emp != null) {
        if (emp.adharFilePath != null && emp.adharFilePath!.isNotEmpty) {
          items.add(
            _FileItem(
              id: 'predefined_emp_${emp.id}_adhar',
              name: 'Aadhaar Card',
              type: typeFromUrl(emp.adharFilePath!),
              sizeBytes: emp.adharFilePathSize ?? 0,
              modifiedAt: emp.updatedAt ?? emp.createdAt,
              parentId: folderId,
              isPredefined: true,
              fileUrl: emp.adharFilePath,
            ),
          );
        }
        if (emp.enrolementFilePath != null && emp.enrolementFilePath!.isNotEmpty) {
          items.add(
            _FileItem(
              id: 'predefined_emp_${emp.id}_enrolement',
              name: 'Enrolment Certificate',
              type: typeFromUrl(emp.enrolementFilePath!),
              sizeBytes: emp.enrolementFilePathSize ?? 0,
              modifiedAt: emp.updatedAt ?? emp.createdAt,
              parentId: folderId,
              isPredefined: true,
              fileUrl: emp.enrolementFilePath,
            ),
          );
        }
        final empFiles = fileManagerRows.where(
            (r) => r.folderId == empId && r.folderOrFile == 'file' && !r.trash);
        for (final f in empFiles) {
          items.add(fmRowToItem(f, folderId));
        }
        final empSubFolders = fileManagerRows.where((r) =>
            r.folderId == empId &&
            r.folderOrFile == 'folder' &&
            !r.trash &&
            isFolderVisibleToUser(r));
        for (final f in empSubFolders) {
          items.add(fmRowToItem(f, folderId));
        }
      }
    } else if (folderId == _predefinedClientsId) {
      for (final client in clients) {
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
      final clientUserFolders = fileManagerRows.where((r) =>
          r.folderOrFile == 'folder' &&
          r.folderId == _predefinedClientsId &&
          !r.trash &&
          isFolderVisibleToUser(r));
      for (final f in clientUserFolders) {
        items.add(fmRowToItem(f, folderId));
      }
    } else if (folderId.startsWith('client_')) {
      final clientId = folderId.substring(7);
      final clientSubFolders = fileManagerRows.where((r) =>
          r.folderOrFile == 'folder' &&
          r.folderId == clientId &&
          !r.trash &&
          isFolderVisibleToUser(r));
      for (final f in clientSubFolders) {
        items.add(fmRowToItem(f, folderId));
      }
      final clientFiles = fileManagerRows.where(
          (r) => r.folderId == clientId && r.folderOrFile == 'file' && !r.trash);
      for (final f in clientFiles) {
        items.add(fmRowToItem(f, folderId));
      }
    } else if (folderId == _predefinedCasesId) {
      for (final c in filteredCases()) {
        final caseNum = c.caseNumber ?? 'N/A';
        final names = getCasePartyNames(c);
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
      final caseUserFolders = fileManagerRows.where((r) =>
          r.folderOrFile == 'folder' &&
          r.folderId == _predefinedCasesId &&
          !r.trash &&
          isFolderVisibleToUser(r));
      for (final f in caseUserFolders) {
        items.add(fmRowToItem(f, folderId));
      }
    } else if (folderId.startsWith('case_')) {
      final caseId = folderId.substring(5);
      final caseData = cases.cast<Case?>().firstWhere(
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
            type: typeFromUrl(caseData.finalOrderJudgementFile!),
            sizeBytes: caseData.finalOrderJudgementFileSize ?? 0,
            modifiedAt: caseData.updatedAt ?? caseData.createdAt,
            parentId: folderId,
            isPredefined: true,
            fileUrl: caseData.finalOrderJudgementFile,
          ),
        );
      }
      final caseFiles = fileManagerRows.where(
          (r) => r.folderId == caseId && r.folderOrFile == 'file' && !r.trash);
      for (final f in caseFiles) {
        items.add(fmRowToItem(f, folderId));
      }
      final caseFolders = fileManagerRows.where((r) =>
          r.folderOrFile == 'folder' &&
          r.folderId == caseId &&
          !r.trash &&
          isFolderVisibleToUser(r));
      for (final f in caseFolders) {
        items.add(fmRowToItem(f, folderId));
      }
    } else {
      final subFolders = fileManagerRows.where((r) =>
          r.folderOrFile == 'folder' &&
          r.folderId == folderId &&
          !r.trash &&
          isFolderVisibleToUser(r));
      for (final f in subFolders) {
        items.add(fmRowToItem(f, folderId));
      }
      final folderFiles = fileManagerRows.where((r) =>
          r.folderOrFile == 'file' &&
          r.folderId == folderId &&
          !r.trash);
      for (final f in folderFiles) {
        items.add(fmRowToItem(f, folderId));
      }
    }

    if (searchQuery.isNotEmpty && folderId == _rootId) {
      final query = searchQuery.toLowerCase();
      final allFileItems = <_FileItem>[];
      var fileRows = fileManagerRows.where((r) => r.folderOrFile == 'file');
      for (final r in fileRows) {
        if (isFileAccessible(r)) {
          allFileItems.add(fmRowToItem(r, r.folderId ?? ''));
        }
      }
      if (visibleTabIds.contains('users_employees')) {
        for (final emp in employees) {
          if (emp.adharFilePath != null && emp.adharFilePath!.isNotEmpty) {
            allFileItems.add(
              _FileItem(
                id: 'predefined_emp_${emp.id}_adhar',
                name: '${emp.name} - Aadhaar Card',
                type: typeFromUrl(emp.adharFilePath!),
                sizeBytes: emp.adharFilePathSize ?? 0,
                modifiedAt: emp.updatedAt ?? emp.createdAt,
                parentId: 'emp_${emp.id}',
                isPredefined: true,
                fileUrl: emp.adharFilePath,
              ),
            );
          }
          if (emp.enrolementFilePath != null && emp.enrolementFilePath!.isNotEmpty) {
            allFileItems.add(
              _FileItem(
                id: 'predefined_emp_${emp.id}_enrolement',
                name: '${emp.name} - Enrolment Certificate',
                type: typeFromUrl(emp.enrolementFilePath!),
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
      if (visibleTabIds.contains('cases')) {
        for (final c in filteredCases()) {
          if (c.finalOrderJudgementFile != null && c.finalOrderJudgementFile!.isNotEmpty) {
            allFileItems.add(
              _FileItem(
                id: 'predefined_case_${c.id}_judgment',
                name: '${c.caseNumber ?? 'N/A'} - Final Order / Judgement',
                type: typeFromUrl(c.finalOrderJudgementFile!),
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
      final results = <_FileItem>[
        ...allFileItems,
        for (final r in fileManagerRows.where(
            (r) => r.folderOrFile == 'folder' && isFolderVisibleToUser(r)))
          _FileItem(
            id: r.id,
            name: r.folderName ?? 'Untitled Folder',
            type: _FileType.folder,
            sizeBytes: 0,
            modifiedAt: r.updatedAt ?? r.createdAt,
            parentId: r.folderId ?? _rootId,
            isTrash: r.trash,
          ),
        if (visibleTabIds.contains('users_employees'))
          _FileItem(
            id: _predefinedEmployeesId,
            name: 'Employees',
            type: _FileType.folder,
            sizeBytes: 0,
            modifiedAt: DateTime.now(),
            parentId: _rootId,
            isPredefined: true,
          ),
        if (visibleTabIds.contains('clients'))
          _FileItem(
            id: _predefinedClientsId,
            name: 'Clients',
            type: _FileType.folder,
            sizeBytes: 0,
            modifiedAt: DateTime.now(),
            parentId: _rootId,
            isPredefined: true,
          ),
        if (visibleTabIds.contains('cases'))
          _FileItem(
            id: _predefinedCasesId,
            name: 'Cases',
            type: _FileType.folder,
            sizeBytes: 0,
            modifiedAt: DateTime.now(),
            parentId: _rootId,
            isPredefined: true,
          ),
        if (visibleTabIds.contains('users_employees'))
          for (final emp in employees)
            _FileItem(
              id: 'emp_${emp.id}',
              name: emp.name ?? 'Unknown',
              type: _FileType.folder,
              sizeBytes: 0,
              modifiedAt: emp.updatedAt ?? emp.createdAt,
              parentId: _predefinedEmployeesId,
              isPredefined: true,
            ),
        if (visibleTabIds.contains('clients'))
          for (final client in clients)
            _FileItem(
              id: 'client_${client.id}',
              name: client.name ?? 'Unknown',
              type: _FileType.folder,
              sizeBytes: 0,
              modifiedAt: client.updatedAt ?? client.createdAt,
              parentId: _predefinedClientsId,
              isPredefined: true,
            ),
        if (visibleTabIds.contains('cases'))
          for (final c in filteredCases())
            _FileItem(
              id: 'case_${c.id}',
              name:
                  '${c.caseNumber ?? 'N/A'} - ${getCasePartyNames(c).applicant} vs ${getCasePartyNames(c).respondent}',
              type: _FileType.folder,
              sizeBytes: 0,
              modifiedAt: c.updatedAt ?? c.createdAt,
              parentId: _predefinedCasesId,
              isPredefined: true,
            ),
      ];
      return results.where((f) => f.name.toLowerCase().contains(query)).toList();
    }

    if (activeCategory != _QuickCategory.allFiles && folderId == _rootId) {
      if (activeCategory == _QuickCategory.documents ||
          activeCategory == _QuickCategory.images ||
          activeCategory == _QuickCategory.archives) {
        final allFileItems = <_FileItem>[];
        var fileRows = fileManagerRows.where((r) => r.folderOrFile == 'file' && !r.trash);
        for (final r in fileRows) {
          if (isFileAccessible(r)) {
            allFileItems.add(fmRowToItem(r, r.folderId ?? ''));
          }
        }
        return allFileItems.where((f) {
          return switch (activeCategory) {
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
        return switch (activeCategory) {
          _QuickCategory.recent => true,
          _QuickCategory.trash => true,
          _ => true,
        };
      }).toList();
    }

    if (activeCategory == _QuickCategory.recent && folderId == _rootId) {
      items.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
      return items.take(8).toList();
    }

    items.sort((a, b) {
      if (a.isFolder && !b.isFolder) return -1;
      if (!a.isFolder && b.isFolder) return 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return items;
  }

  int childCount(String folderId) {
    if (folderId == _predefinedEmployeesId) return employees.length;
    if (folderId == _predefinedClientsId) return clients.length;
    if (folderId == _predefinedCasesId) return filteredCases().length;

    if (folderId.startsWith('emp_')) {
      final empId = folderId.substring(4);
      final emp = employees.cast<AppUser?>().firstWhere(
            (e) => e!.id == empId,
            orElse: () => null,
          );
      int count = 0;
      if (emp != null) {
        if (emp.adharFilePath != null && emp.adharFilePath!.isNotEmpty) count++;
        if (emp.enrolementFilePath != null && emp.enrolementFilePath!.isNotEmpty) {
          count++;
        }
        count += fileManagerRows
            .where((r) =>
                r.folderId == folderId && r.folderOrFile == 'file' && !r.trash)
            .length;
      }
      return count;
    }

    if (folderId.startsWith('client_')) {
      return fileManagerRows
          .where((r) =>
              r.folderId == folderId && r.folderOrFile == 'file' && !r.trash)
          .length;
    }

    if (folderId.startsWith('case_')) {
      final caseId = folderId.substring(5);
      int count = 0;
      final caseData = cases.cast<Case?>().firstWhere(
            (c) => c!.id == caseId,
            orElse: () => null,
          );
      if (caseData != null &&
          caseData.finalOrderJudgementFile != null &&
          caseData.finalOrderJudgementFile!.isNotEmpty) {
        count++;
      }
      count += fileManagerRows
          .where((r) =>
              r.folderId == folderId && r.folderOrFile == 'file' && !r.trash)
          .length;
      return count;
    }

    return fileManagerRows
        .where((r) => r.folderId == folderId && !r.trash)
        .length;
  }

  void _openFolder(_FileItem folder, {bool isFromTrash = false}) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _FileManagerSubfolderPage(
          folderId: folder.id,
          folderName: folder.name,
          isFromTrash: isFromTrash,
        ),
      ),
    );
  }

  String _uniqueFileName(String name, String? folderId) {
    final existing = fileManagerRows
        .where((r) =>
            r.folderOrFile == 'file' &&
            !r.trash &&
            (folderId == null
                ? (r.folderId == null || r.folderId!.isEmpty || r.folderId == _rootId)
                : r.folderId == folderId))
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
}

// ---------------------------------------------------------------------------
// Main phone page
// ---------------------------------------------------------------------------

class FileManagerPhone extends StatefulWidget {
  const FileManagerPhone({super.key});

  @override
  State<FileManagerPhone> createState() => _FileManagerPhoneState();
}

class _FileManagerPhoneState extends State<FileManagerPhone>
    with _FileManagerLogic {
  // Partial sync: cases that files are filed under come onto the device.
  final _caseFolders = CaseFolderSync();
  @override
  String get currentFolderId => _currentFolderId;

  @override
  void _openFolder(_FileItem folder, {bool isFromTrash = false}) {
    super._openFolder(folder, isFromTrash: _isTrashMode);
  }

  String _currentFolderId = _rootId;
  _FileItem? _selectedFile;
  _QuickCategory _activeCategory = _QuickCategory.allFiles;
  String _searchQuery = '';
  final TextEditingController _searchCtrl = TextEditingController();
  bool _isUploading = false;

  final List<({String id, String name})> _breadcrumbs = [
    (id: _rootId, name: 'All Files'),
  ];

  StreamSubscription? _combinedSub;

  bool _permissionsInitialized = false;
  Set<String>? _prevVisibleTabIds;
  Permission? _prevCasePermission;
  Permission? _prevClientPermission;
  Permission? _prevEmployeePermission;
  String? _prevFmPermissionHash;
  bool _justUpdatedPermissions = false;

  static const List<String> _allowedExtensions = [
    'pdf',
    'docx',
    'zip',
    'png',
    'jpg',
    'xlsx',
  ];
  static const double _maxFileSizeBytes = 15 * 1024 * 1024; // 15 MB

  @override
  void initState() {
    super.initState();
    _setupStreams();
  }

  void _setupStreams() {
    _combinedSub?.cancel();
    final firmId = Globals.firmDetails?.id;

    final fmQuery = _db.select(_db.fileManager)
      ..where((t) => t.rowDeleted.equals(false));
    if (firmId != null) {
      fmQuery.where((t) => t.firmId.equals(firmId) | t.firmId.isNull());
    }

    Stream<List<AppUser>> empStream;
    Stream<List<Client>> clientStream;
    Stream<List<Case>> caseStream;

    if (firmId != null) {
      empStream = (_db.select(_db.appUsers)
            ..where((t) =>
                t.firmId.equals(firmId) &
                t.rowDeleted.equals(false) &
                t.terminated.equals(false))
            ..orderBy([(t) => OrderingTerm.asc(t.name)]))
          .watch();

      clientStream = (_db.select(_db.clients)
            ..where((t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false))
            ..orderBy([(t) => OrderingTerm.asc(t.name)]))
          .watch();

      caseStream = (_db.select(_db.cases)
            ..where((t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false))
            ..orderBy([(t) => OrderingTerm.asc(t.caseNumber)]))
          .watch();
    } else {
      empStream = Stream<List<AppUser>>.value([]);
      clientStream = Stream<List<Client>>.value([]);
      caseStream = Stream<List<Case>>.value([]);
    }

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

    _combinedSub = CombineLatestStream.combine2(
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
      if (!mounted || _combinedSub == null) return;

      final fmPermHash = result.fileManagerRows
          .map((r) => '${r.id}:${r.permission ?? ''}')
          .join('|');

      if (_permissionsInitialized && !_isAdmin && !_justUpdatedPermissions) {
        final permChanged = result.visibleTabIds != _prevVisibleTabIds ||
            result.casePermission != _prevCasePermission ||
            result.clientPermission != _prevClientPermission ||
            result.employeePermission != _prevEmployeePermission ||
            fmPermHash != _prevFmPermissionHash;

        if (permChanged) {
          final ctx = context;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              PermissionRevokedDialog.show(
                ctx,
                onReload: () {
                  if (mounted) {
                    _permissionsInitialized = false;
                    _setupStreams();
                  }
                },
              );
            }
          });
          return;
        }
      }

      setState(() {
        fileManagerRows = result.fileManagerRows;
        employees = result.employees;
        _caseFolders.ensureCasesOf(result.fileManagerRows, [
          result.fileManagerRows.map((r) => r.id),
          result.clients.map((c) => c.id),
          result.employees.map((e) => e.id),
          result.cases.map((c) => c.id),
        ]);
        clients = result.clients;
        cases = result.cases;
        visibleTabIds = result.visibleTabIds;
        casePermission = result.casePermission;
        clientPermission = result.clientPermission;
        employeePermission = result.employeePermission;
      });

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
    _combinedSub?.cancel();
    _combinedSub = null;
    _searchCtrl.dispose();
    super.dispose();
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
      _activeCategory = cat;
      _currentFolderId = _rootId;
      _selectedFile = null;
      _breadcrumbs
        ..clear()
        ..add((id: _rootId, name: 'All Files'));
    });
  }

  void _handleMenuAction(String action, _FileItem item) {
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
        showFileSizeError(context, skipped);
      }

      if (valid.isEmpty) return;

      final firm = Globals.firmDetails;
      final allocated = firm?.allocatedStorage ?? 0;
      final used = firm?.usedStorage ?? 0;
      final availableSpace = allocated - used;
      final totalUploadSize = valid.fold<double>(0, (sum, pf) => sum + pf.size);
      if (totalUploadSize > availableSpace) {
        if (mounted) {
          showStorageLimitError(
            context,
            totalUploadSize,
            availableSpace,
            valid.map((pf) => pf.name).toList(),
          );
        }
        return;
      }

      final List<SyncOp> uploadOps = [];
      final List<String> failedFiles = [];
      int successCount = 0;

      for (final pf in valid) {
        final ext = pf.extension ?? '';
        final id = const Uuid().v4();
        final now = DateTime.now();
        final firmId = Globals.firmDetails?.id;

        String? folderId;
        if (_currentFolderId != _rootId) {
          if (_currentFolderId.startsWith('case_')) {
            folderId = _currentFolderId.substring(5);
          } else if (_currentFolderId.startsWith('emp_')) {
            folderId = _currentFolderId.substring(4);
          } else if (_currentFolderId.startsWith('client_')) {
            folderId = _currentFolderId.substring(7);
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

        final fileName = _uniqueFileName(pf.name, folderId);
        final Uint8List? bytes = pf.bytes;

        String? fileUrl;
        double fileSize = pf.size.toDouble();
        if (bytes != null) {
          try {
            final objectKey = 'fileManager/${firmId ?? "unknown"}/$id/$fileName';
            final contentType = SupabaseStorageService.inferContentType(fileName);
            fileUrl = await SupabaseStorageService.uploadFile(
              objectKey: objectKey,
              bytes: bytes,
              contentType: contentType,
            );
            fileSize = bytes.length.toDouble();
          } catch (e) {
            debugPrint('Upload failed for ${pf.name}: $e');
            failedFiles.add(pf.name);
            continue;
          }
        } else {
          failedFiles.add(pf.name);
          continue;
        }

        final fileType = switch (typeFromExtension(ext)) {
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

        await _db.into(_db.fileManager).insertOnConflictUpdate(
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
          showUploadFailedError(context, failedFiles);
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

  Future<void> _createNewFolder() async {
    final result = await showNewFolderDialog(context);
    if (result == null || result.name.isEmpty) return;

    final name = result.name;
    final permissions = resolvePermissionsForNewFolder(result.permissions);

    final id = const Uuid().v4();
    final now = DateTime.now();
    final firmId = Globals.firmDetails?.id;

    String? folderId;
    if (_currentFolderId != _rootId) {
      if (_currentFolderId.startsWith('case_')) {
        folderId = _currentFolderId.substring(5);
      } else if (_currentFolderId.startsWith('emp_')) {
        folderId = _currentFolderId.substring(4);
      } else if (_currentFolderId.startsWith('client_')) {
        folderId = _currentFolderId.substring(7);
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

    final duplicate = fileManagerRows.any((r) =>
        r.folderOrFile == 'folder' &&
        !r.trash &&
        (folderId == null
            ? (r.folderId == null || r.folderId!.isEmpty || r.folderId == _rootId)
            : r.folderId == folderId) &&
        (r.folderName ?? '').toLowerCase() == name.toLowerCase());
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

    final permissionJson = permissions.isNotEmpty ? jsonEncode(permissions) : null;

    await _db.into(_db.fileManager).insertOnConflictUpdate(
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
            'permission': permissions.isNotEmpty ? permissions : null,
          },
          description: 'Created folder: $name',
        ),
      ],
    );

    if (mounted) {
      ToastService.show('Folder "$name" created successfully');
    }
  }

  Future<void> _renameItem(_FileItem item) async {
    final newName = await NewFolderDialog.showRename(
      context,
      currentName: item.name,
    );
    if (newName == null || newName.isEmpty || newName == item.name) return;

    final parentFolderId = item.parentId == _rootId ? null : item.parentId;
    final duplicate = fileManagerRows.any((r) {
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
    await (_db.update(_db.fileManager)..where((t) => t.id.equals(item.id))).write(
      FileManagerCompanion(
        updatedAt: Value(now),
        folderName: item.isFolder ? Value(newName) : const Value.absent(),
        fileName: !item.isFolder ? Value(newName) : const Value.absent(),
      ),
    );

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
    final folder = fileManagerRows.firstWhere(
      (r) => r.id == folderId,
      orElse: () => throw StateError('Folder not found'),
    );

    List<Map<String, String>> existingPerms = [];
    if (folder.permission != null && folder.permission!.isNotEmpty) {
      try {
        final List<dynamic> decoded = jsonDecode(folder.permission!);
        existingPerms = decoded
            .whereType<Map<String, dynamic>>()
            .map((p) => {
                  'user_id': p['user_id']?.toString() ?? '',
                  'type': p['type']?.toString() ?? 'viewer',
                })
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

    final permissionJson = result.permissions.isNotEmpty ? jsonEncode(result.permissions) : null;
    final now = DateTime.now();

    await (_db.update(_db.fileManager)..where((t) => t.id.equals(folderId))).write(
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
            'permission': permissionJson != null ? jsonDecode(permissionJson) : null,
          },
          description: 'Updated permissions',
        ),
      ],
    );

    if (mounted) ToastService.show('Permissions updated');
  }

  Future<void> _moveItem(_FileItem item) async {
    final allItems = <({String id, String name, String parentId, bool isFolder})>[];

    if (visibleTabIds.contains('users_employees')) {
      allItems.add((
        id: _predefinedEmployeesId,
        name: 'Employees',
        parentId: _rootId,
        isFolder: true,
      ));
    }
    if (visibleTabIds.contains('clients')) {
      allItems.add((
        id: _predefinedClientsId,
        name: 'Clients',
        parentId: _rootId,
        isFolder: true,
      ));
    }
    if (visibleTabIds.contains('cases')) {
      allItems.add((
        id: _predefinedCasesId,
        name: 'Cases',
        parentId: _rootId,
        isFolder: true,
      ));
    }

    if (visibleTabIds.contains('users_employees')) {
      for (final emp in employees) {
        allItems.add((
          id: 'emp_${emp.id}',
          name: emp.name ?? 'Unknown',
          parentId: _predefinedEmployeesId,
          isFolder: true,
        ));
      }
    }

    if (visibleTabIds.contains('clients')) {
      for (final client in clients) {
        allItems.add((
          id: 'client_${client.id}',
          name: client.name ?? 'Unknown',
          parentId: _predefinedClientsId,
          isFolder: true,
        ));
      }
    }

    if (visibleTabIds.contains('cases')) {
      for (final c in filteredCases()) {
        final caseNum = c.caseNumber ?? 'N/A';
        final names = getCasePartyNames(c);
        allItems.add((
          id: 'case_${c.id}',
          name: '$caseNum - ${names.applicant} vs ${names.respondent}',
          parentId: _predefinedCasesId,
          isFolder: true,
        ));
      }
    }

    allItems.addAll(
      fileManagerRows
          .where((r) => r.folderOrFile == 'folder' && !r.trash)
          .map((f) => (
                id: f.id,
                name: f.folderName ?? 'Untitled',
                parentId: f.folderId ?? _rootId,
                isFolder: true,
              )),
    );

    final destinationId = await MoveToDialog.show(
      context,
      sourceItemParentId: item.parentId,
      sourceItemId: item.id,
      allItems: allItems,
    );
    if (destinationId == null || destinationId == item.parentId) return;

    final now = DateTime.now();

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

    await (_db.update(_db.fileManager)..where((t) => t.id.equals(item.id))).write(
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
        final emp = employees.cast<AppUser?>().firstWhere(
              (e) => e!.id == empId,
              orElse: () => null,
            );
        destName = emp?.name ?? 'Employees';
      } else if (destinationId.startsWith('client_')) {
        final clientId = destinationId.substring(7);
        final client = clients.cast<Client?>().firstWhere(
              (c) => c!.id == clientId,
              orElse: () => null,
            );
        destName = client?.name ?? 'Clients';
      } else if (destinationId.startsWith('case_')) {
        final caseId = destinationId.substring(5);
        final caseData = cases.cast<Case?>().firstWhere(
              (c) => c!.id == caseId,
              orElse: () => null,
            );
        destName = caseData?.caseNumber ?? 'N/A';
      } else {
        final match = fileManagerRows.where((f) => f.id == destinationId);
        destName = match.isNotEmpty ? (match.first.folderName ?? 'Untitled') : 'Untitled';
      }
      ToastService.show('Moved to "$destName"');
    }
  }

  List<String> _descendantIds(String folderId) {
    final ids = <String>[];
    for (final r in fileManagerRows.where((r) => r.folderId == folderId && !r.rowDeleted)) {
      ids.add(r.id);
      if (r.folderOrFile == 'folder') {
        ids.addAll(_descendantIds(r.id));
      }
    }
    return ids;
  }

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
    await (_db.update(_db.fileManager)..where((t) => t.id.isIn(descendants))).write(companionFn(now));
    await LocalToCloud.syncData(
      ops: descendants
          .map((id) => SyncOp(
                tableName: 'file_manager',
                type: SyncType.update,
                data: {
                  'id': id,
                  syncField: syncValue,
                  'updated_at': now.toUtc().toIso8601String(),
                },
                description: syncDesc,
              ))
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
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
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
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: () => Navigator.of(ctx).pop('trash'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: cs.primary,
                      foregroundColor: cs.onPrimary,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      elevation: 0,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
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
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: () => Navigator.of(ctx).pop('permanent'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.red,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      elevation: 0,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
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
                SizedBox(
                  width: double.infinity,
                  child: TextButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(color: cs.outline.withValues(alpha: 0.3)),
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
      final now = DateTime.now();
      await (_db.update(_db.fileManager)..where((t) => t.id.equals(item.id))).write(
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
      if (item.isFolder) {
        await _cascadeToChildren(
          item.id,
          (t) => FileManagerCompanion(trash: const Value(true), updatedAt: Value(t)),
          'trash',
          true,
          'Cascade trash for children of "${item.name}"',
        );
      }
      if (_selectedFile?.id == item.id) setState(() => _selectedFile = null);
      if (mounted) ToastService.show('"${item.name}" moved to trash');
    } else if (result == 'permanent') {
      final now = DateTime.now();
      await (_db.update(_db.fileManager)..where((t) => t.id.equals(item.id))).write(
        FileManagerCompanion(rowDeleted: const Value(true), updatedAt: Value(now)),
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
      if (item.isFolder) {
        await _cascadeToChildren(
          item.id,
          (t) => FileManagerCompanion(rowDeleted: const Value(true), updatedAt: Value(t)),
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
      message: '"${item.name}" will be permanently deleted. This action cannot be undone.',
      confirmText: 'Delete',
      isDestructive: true,
      icon: Icons.delete_forever_rounded,
      onConfirm: () {},
    );

    if (confirmed == true && mounted) {
      final now = DateTime.now();
      await (_db.update(_db.fileManager)..where((t) => t.id.equals(item.id))).write(
        FileManagerCompanion(rowDeleted: const Value(true), updatedAt: Value(now)),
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
      if (item.isFolder) {
        await _cascadeToChildren(
          item.id,
          (t) => FileManagerCompanion(rowDeleted: const Value(true), updatedAt: Value(t)),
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
    await (_db.update(_db.fileManager)..where((t) => t.id.equals(item.id))).write(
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
    if (item.isFolder) {
      await _cascadeToChildren(
        item.id,
        (t) => FileManagerCompanion(trash: const Value(false), updatedAt: Value(t)),
        'trash',
        false,
        'Cascade restore for children of "${item.name}"',
      );
    }
    if (_selectedFile?.id == item.id) setState(() => _selectedFile = null);
    if (mounted) ToastService.show('"${item.name}" restored to All Files');
  }

  Future<void> _emptyTrash() async {
    final trashedCount = fileManagerRows.where((r) => r.trash).length;
    if (trashedCount == 0) {
      ToastService.show('Trash is already empty');
      return;
    }

    final confirmed = await ConfirmationDialog.show(
      context: context,
      title: 'Empty Trash',
      message: 'All $trashedCount items in trash will be permanently deleted. This action cannot be undone.',
      confirmText: 'Empty Trash',
      isDestructive: true,
      icon: Icons.delete_forever_rounded,
      onConfirm: () {},
    );

    if (confirmed == true && mounted) {
      final now = DateTime.now();
      final trashedIds = fileManagerRows.where((r) => r.trash).map((r) => r.id).toList();
      await (_db.update(_db.fileManager)..where((t) => t.trash.equals(true))).write(
        FileManagerCompanion(rowDeleted: const Value(true), updatedAt: Value(now)),
      );
      await LocalToCloud.syncData(
        ops: trashedIds
            .map((id) => SyncOp(
                  tableName: 'file_manager',
                  type: SyncType.update,
                  data: {
                    'id': id,
                    'row_deleted': true,
                    'updated_at': now.toUtc().toIso8601String(),
                  },
                  description: 'Empty trash',
                ))
            .toList(),
      );
      if (_selectedFile != null) setState(() => _selectedFile = null);
      if (mounted) ToastService.show('$trashedCount items permanently deleted');
    }
  }

  bool get _isTrashMode => _activeCategory == _QuickCategory.trash;

  Widget _buildBreadcrumbTrail(ColorScheme cs) {
    if (_breadcrumbs.length <= 1) return const SizedBox.shrink();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          InkWell(
            onTap: () => _navigateToBreadcrumb(0),
            borderRadius: BorderRadius.circular(6),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Icon(
                Icons.home_rounded,
                size: 16,
                color: cs.onSurface.withValues(alpha: 0.55),
              ),
            ),
          ),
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
              onTap: i < _breadcrumbs.length - 1 ? () => _navigateToBreadcrumb(i) : null,
              borderRadius: BorderRadius.circular(6),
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
                        fontWeight: i == _breadcrumbs.length - 1 ? FontWeight.w600 : FontWeight.w500,
                      ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFileList(ColorScheme cs, List<_FileItem> items) {
    final folders = items.where((f) => f.isFolder).toList();
    final files = items.where((f) => !f.isFolder).toList();

    return ListView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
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

  Widget _buildFileCard(ColorScheme cs, _FileItem item) {
    final isSelected = _selectedFile?.id == item.id;
    final icon = _iconForType(item.type);
    final color = _colorForType(item.type, cs);
    final cnt = item.isFolder ? childCount(item.id) : 0;
    final trashOpacity = item.isTrash && _activeCategory != _QuickCategory.trash ? 0.35 : 1.0;
    final folderId = item.isFolder ? item.id : item.parentId;

    return FileManagerItemCard(
      itemName: item.name,
      isFolder: item.isFolder,
      isPredefined: item.isPredefined,
      isTrash: item.isTrash,
      isSelected: isSelected,
      childCount: cnt,
      icon: icon,
      iconColor: color,
      typeSubtitle: '${_typeLabel(item.type)} · ${_formatBytes(item.sizeBytes)}',
      relativeDate: _formatRelativeDate(item.modifiedAt),
      date: _formatDate(item.modifiedAt),
      trashOpacity: trashOpacity,
      permissionType: item.isFolder ? getFolderPermissionType(folderId) : getFolderPermissionType(item.parentId),
      isTrashMode: _isTrashMode,
      onTap: () {
        if (item.isFolder) {
          _openFolder(item);
        } else {
          _showFileDetailsBottomSheet(context, item);
        }
      },
      onMenuAction: (value) => _handleMenuAction(value, item),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    final items = currentItems(
      folderId: _currentFolderId,
      activeCategory: _activeCategory,
      searchQuery: _searchQuery,
    );
    final canGoBack = _breadcrumbs.length > 1;

    return PhoneScaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        leading: const AppBackButton(),
        backgroundColor: colorScheme.surface,
        elevation: 0,
        title: Align(
          alignment: Alignment.centerRight,
          child: Text(
            'File Manager',
            style: textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurface,
            ),
          ),
        ),
      ),
      bottomNavigationBar: const _StorageSection(),
      body: GestureDetector(
        onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
        behavior: HitTestBehavior.opaque,
        child: ListView(
          padding: const EdgeInsets.only(top: 10, bottom: 100),
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: CustomTextField(
                    controller: _searchCtrl,
                    hintText: 'Search files...',
                    showLeadingIcon: true,
                    leadingIcon: CupertinoIcons.search,
                    fillColor: colorScheme.primary.withValues(alpha: 0.05),
                    onChanged: (value) {
                      setState(() {
                        _searchQuery = value;
                        if (value.isNotEmpty && _activeCategory != _QuickCategory.allFiles) {
                          _activeCategory = _QuickCategory.allFiles;
                          _currentFolderId = _rootId;
                          _selectedFile = null;
                          _breadcrumbs
                            ..clear()
                            ..add((id: _rootId, name: 'All Files'));
                        }
                      });
                    },
                          suffix: _searchQuery.isNotEmpty
                              ? InkWell(
                                  onTap: () => setState(() {
                                    _searchQuery = '';
                                    _searchCtrl.clear();
                                  }),
                                  borderRadius: BorderRadius.circular(6),
                                  child: Padding(
                                    padding: const EdgeInsets.all(6),
                                    child: Icon(
                                      Icons.close_rounded,
                                      size: 16,
                                      color: colorScheme.onSurface.withValues(alpha: 0.4),
                                    ),
                                  ),
                                )
                              : null,
                        ),
                      ),
                      const SizedBox(height: 12),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            const SizedBox(width: 20),
                            FilterChipWidget(
                              label: 'All Files',
                              isSelected: _activeCategory == _QuickCategory.allFiles,
                              onTap: () => _selectCategory(_QuickCategory.allFiles),
                            ),
                            const SizedBox(width: 8),
                            FilterChipWidget(
                              label: 'Recent',
                              isSelected: _activeCategory == _QuickCategory.recent,
                              onTap: () => _selectCategory(_QuickCategory.recent),
                            ),
                            const SizedBox(width: 8),
                            FilterChipWidget(
                              label: 'Documents',
                              isSelected: _activeCategory == _QuickCategory.documents,
                              onTap: () => _selectCategory(_QuickCategory.documents),
                            ),
                            const SizedBox(width: 8),
                            FilterChipWidget(
                              label: 'Images',
                              isSelected: _activeCategory == _QuickCategory.images,
                              onTap: () => _selectCategory(_QuickCategory.images),
                            ),
                            const SizedBox(width: 8),
                            FilterChipWidget(
                              label: 'Archives',
                              isSelected: _activeCategory == _QuickCategory.archives,
                              onTap: () => _selectCategory(_QuickCategory.archives),
                            ),
                            const SizedBox(width: 8),
                            FilterChipWidget(
                              label: 'Trash',
                              isSelected: _activeCategory == _QuickCategory.trash,
                              onTap: () => _selectCategory(_QuickCategory.trash),
                            ),
                            const SizedBox(width: 20),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (canGoBack && !_isTrashMode) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Row(
                        children: [
                          Material(
                            color: Colors.transparent,
                            child: InkWell(
                              onTap: () => _navigateToBreadcrumb(_breadcrumbs.length - 2),
                              borderRadius: BorderRadius.circular(8),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.arrow_back_rounded,
                                      size: 16,
                                      color: colorScheme.onSurface.withValues(alpha: 0.6),
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      'Back',
                                      style: textTheme.bodySmall?.copyWith(
                                        color: colorScheme.onSurface.withValues(alpha: 0.6),
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: Container(
                              width: 1,
                              height: 20,
                              color: colorScheme.outlineVariant.withValues(alpha: 0.3),
                            ),
                          ),
                          Expanded(child: _buildBreadcrumbTrail(colorScheme)),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (_isTrashMode) ...[
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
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
                              'Files in trash will be permanently deleted after 15 days',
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
                  if (items.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 60),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 72,
                              height: 72,
                              decoration: BoxDecoration(
                                color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                Icons.folder_off_rounded,
                                size: 32,
                                color: colorScheme.onSurface.withValues(alpha: 0.25),
                              ),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              _searchQuery.isNotEmpty ? 'No files match your search' : 'This folder is empty',
                              style: textTheme.bodyMedium?.copyWith(
                                color: colorScheme.onSurface.withValues(alpha: 0.45),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _searchQuery.isNotEmpty ? 'Try a different keyword' : 'Upload files to get started',
                              style: textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurface.withValues(alpha: 0.3),
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    _buildFileList(colorScheme, items),
                ],
              ),
      ),
      floatingActionButton: MediaQuery.of(context).viewInsets.bottom > 0
          ? null
          : _FileManagerFab(
              isUploading: _isUploading,
              canUpload: _activeCategory == _QuickCategory.allFiles && canUploadInCurrentFolder(),
              onAdd: () => showAddOptions(context, onUpload: _pickAndUpload, onNewFolder: _createNewFolder),
              isTrashMode: _isTrashMode,
              onEmptyTrash: _emptyTrash,
            ),
    );
  }
}

// ---------------------------------------------------------------------------
// Shared file dialogs & bottom sheets
// ---------------------------------------------------------------------------

void showFileSizeError(BuildContext context, List<String> fileNames) {
  showDialog(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.5),
    builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      final textTheme = Theme.of(ctx).textTheme;
      return Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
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
                  border: Border.all(color: Colors.orange.withValues(alpha: 0.15)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final name in fileNames)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Row(
                          children: [
                            const Icon(Icons.insert_drive_file_outlined, size: 14, color: Colors.orange),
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
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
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

void showStorageLimitError(
  BuildContext context,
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
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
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
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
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

void showUploadFailedError(BuildContext context, List<String> fileNames) {
  showDialog(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.5),
    builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      final textTheme = Theme.of(ctx).textTheme;
      return Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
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
                  border: Border.all(color: Colors.red.withValues(alpha: 0.15)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final name in fileNames)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Row(
                          children: [
                            const Icon(Icons.insert_drive_file_outlined, size: 14, color: Colors.red),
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
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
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

void showAddOptions(BuildContext context, {
  required VoidCallback onUpload,
  required VoidCallback onNewFolder,
}) {
  final cs = Theme.of(context).colorScheme;
  showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (context) {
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
                    subtitle: 'PDF, DOCX, images & more',
                    color: cs.primary,
                    onTap: () {
                      Navigator.pop(context);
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
                      Navigator.pop(context);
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

void _showFileDetailsBottomSheet(BuildContext context, _FileItem file) {
  final cs = Theme.of(context).colorScheme;
  final textTheme = Theme.of(context).textTheme;
  final hasUrl = file.fileUrl != null && file.fileUrl!.isNotEmpty;
  final isPdf = file.type == _FileType.pdf;
  final isImage = file.type == _FileType.image;
  final canPreview = hasUrl && (isPdf || isImage);
  final secureUrl = canPreview ? resolveStorageUrl(file.fileUrl!) : null;

  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: cs.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (context) {
      return DraggableScrollableSheet(
        initialChildSize: 0.92,
        minChildSize: 0.3,
        maxChildSize: 0.92,
        expand: false,
        builder: (context, scrollController) {
          return SafeArea(
            child: SingleChildScrollView(
            controller: scrollController,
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
                        color: _colorForType(file.type, cs).withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        _iconForType(file.type),
                        color: _colorForType(file.type, cs),
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            file.name,
                            style: textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: cs.onSurface,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${_typeLabel(file.type)} · ${_formatBytes(file.sizeBytes)}',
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
                    Icon(Icons.schedule_rounded, size: 16, color: cs.onSurface.withValues(alpha: 0.4)),
                    const SizedBox(width: 8),
                    Text(
                      'Modified: ',
                      style: textTheme.bodySmall?.copyWith(
                        color: cs.onSurface.withValues(alpha: 0.5),
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    Text(
                      _formatDate(file.modifiedAt),
                      style: textTheme.bodySmall?.copyWith(
                        color: cs.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                Row(
                  children: [
                    if (hasUrl)
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: () async {
                            final result = await downloadFile(
                              file.fileUrl!,
                              fileName: file.name,
                            );
                            if (context.mounted) {
                              if (result != null) {
                                ToastService.show('Download started');
                              } else {
                                ToastService.show('Download failed', type: ToastType.error);
                              }
                            }
                          },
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
                    if (canPreview) ...[
                      const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () {
                            Navigator.of(context).pop();
                            openFileViewer(context, file.fileUrl!, title: file.name);
                          },
                          style: OutlinedButton.styleFrom(
                            foregroundColor: cs.primary,
                            side: BorderSide(color: cs.primary),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          icon: const Icon(Icons.open_in_new_rounded, size: 18),
                          label: const Text('Open Full'),
                        ),
                      ),
                    ],
                  ],
                ),
                if (canPreview && secureUrl != null) ...[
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
                    child: isImage
                        // Through the image cache: decrypts encrypted files.
                        ? Image(
                            image: storageImageProvider(secureUrl),
                            fit: BoxFit.contain,
                            errorBuilder: (context, error, stackTrace) => const Center(
                              child: Text('Failed to load image preview'),
                            ),
                          )
                        : isPdf
                            ? StoragePdfFrame(url: secureUrl)
                            : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          ),
          );
        },
      );
    },
  );
}

// ---------------------------------------------------------------------------
// Reusable storage section widget
// ---------------------------------------------------------------------------

class _StorageSection extends StatelessWidget {
  const _StorageSection();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return ValueListenableBuilder<FirmModel?>(
      valueListenable: Globals.firmDetailsListenable,
      builder: (context, firm, _) {
        final usedBytes = firm?.usedStorage ?? 2_450_000_000.0;
        final allocatedBytes = firm?.allocatedStorage ?? 10_737_418_240.0;
        final pct = allocatedBytes > 0
            ? (usedBytes / allocatedBytes).clamp(0.0, 1.0)
            : 0.0;
        final freeBytes = (allocatedBytes - usedBytes).clamp(0.0, double.infinity);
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
                top: BorderSide(
                  color: cs.outline.withValues(alpha: 0.8),
                ),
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
                  child: Icon(
                    Icons.cloud_outlined,
                    size: 18,
                    color: statusColor,
                  ),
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
                              'Storage ($pctDisplay% used)',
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
                            '${_formatBytes(freeBytes)} free',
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
                            widthFactor: pct.clamp(0.0, 1.0),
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
                            _formatBytes(usedBytes),
                            style: textTheme.bodySmall?.copyWith(
                              color: cs.onSurface.withValues(alpha: 0.35),
                              fontSize: 9,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          Text(
                            _formatBytes(allocatedBytes),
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
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Shared FAB widget
// ---------------------------------------------------------------------------

class _FileManagerFab extends StatelessWidget {
  const _FileManagerFab({
    required this.isUploading,
    required this.canUpload,
    required this.onAdd,
    this.isTrashMode = false,
    this.onEmptyTrash,
  });

  final bool isUploading;
  final bool canUpload;
  final VoidCallback onAdd;
  final bool isTrashMode;
  final VoidCallback? onEmptyTrash;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    if (isTrashMode) {
      return FloatingActionButton.extended(
        onPressed: onEmptyTrash,
        backgroundColor: Colors.red,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.delete_forever_rounded),
        label: const Text('Empty Trash'),
      );
    }

    if (!canUpload) return const SizedBox.shrink();

    return FloatingActionButton(
      onPressed: isUploading ? null : onAdd,
      backgroundColor: colorScheme.primary,
      foregroundColor: colorScheme.onPrimary,
      child: isUploading
          ? const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5),
            )
          : const Icon(Icons.add),
    );
  }
}

// ---------------------------------------------------------------------------
// Subfolder page – pushed when a folder is tapped
// ---------------------------------------------------------------------------

class _FileManagerSubfolderPage extends StatefulWidget {
  final String folderId;
  final String folderName;
  final bool isFromTrash;

  const _FileManagerSubfolderPage({
    required this.folderId,
    required this.folderName,
    this.isFromTrash = false,
  });

  @override
  State<_FileManagerSubfolderPage> createState() => _FileManagerSubfolderPageState();
}

class _FileManagerSubfolderPageState extends State<_FileManagerSubfolderPage>
    with _FileManagerLogic {
  // Partial sync: cases that files are filed under come onto the device.
  final _caseFolders = CaseFolderSync();
  @override
  String get currentFolderId => widget.folderId;

  _FileItem? _selectedFile;
  String _searchQuery = '';
  final TextEditingController _searchCtrl = TextEditingController();
  bool _isUploading = false;

  final List<({String id, String name})> _breadcrumbs = [];

  StreamSubscription? _combinedSub;

  bool _permissionsInitialized = false;
  Set<String>? _prevVisibleTabIds;
  Permission? _prevCasePermission;
  Permission? _prevClientPermission;
  Permission? _prevEmployeePermission;
  String? _prevFmPermissionHash;
  bool _justUpdatedPermissions = false;

  static const List<String> _allowedExtensions = [
    'pdf', 'docx', 'zip', 'png', 'jpg', 'xlsx',
  ];
  static const double _maxFileSizeBytes = 15 * 1024 * 1024;

  @override
  void initState() {
    super.initState();
    _breadcrumbs.add((id: widget.folderId, name: widget.folderName));
    _setupStreams();
  }

  void _setupStreams() {
    _combinedSub?.cancel();
    final firmId = Globals.firmDetails?.id;

    final fmQuery = _db.select(_db.fileManager)
      ..where((t) => t.rowDeleted.equals(false));
    if (firmId != null) {
      fmQuery.where((t) => t.firmId.equals(firmId) | t.firmId.isNull());
    }

    Stream<List<AppUser>> empStream;
    Stream<List<Client>> clientStream;
    Stream<List<Case>> caseStream;

    if (firmId != null) {
      empStream = (_db.select(_db.appUsers)
            ..where((t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false) & t.terminated.equals(false))
            ..orderBy([(t) => OrderingTerm.asc(t.name)]))
          .watch();
      clientStream = (_db.select(_db.clients)
            ..where((t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false))
            ..orderBy([(t) => OrderingTerm.asc(t.name)]))
          .watch();
      caseStream = (_db.select(_db.cases)
            ..where((t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false))
            ..orderBy([(t) => OrderingTerm.asc(t.caseNumber)]))
          .watch();
    } else {
      empStream = Stream<List<AppUser>>.value([]);
      clientStream = Stream<List<Client>>.value([]);
      caseStream = Stream<List<Case>>.value([]);
    }

    final dataStream = CombineLatestStream.combine4(
      fmQuery.watch(), empStream, clientStream, caseStream,
      (rows, users, clients, cases) => (fileManagerRows: rows, employees: users, clients: clients, cases: cases),
    );

    final permStream = CombineLatestStream.combine4(
      watchVisibleTabIds(), watchUserPermission('cases'), watchUserPermission('clients'), watchUserPermission('users_employees'),
      (tabIds, casePerm, clientPerm, empPerm) => (visibleTabIds: tabIds, casePermission: casePerm, clientPermission: clientPerm, employeePermission: empPerm),
    );

    _combinedSub = CombineLatestStream.combine2(
      dataStream, permStream,
      (data, perm) => (
        fileManagerRows: data.fileManagerRows, employees: data.employees, clients: data.clients, cases: data.cases,
        visibleTabIds: perm.visibleTabIds, casePermission: perm.casePermission, clientPermission: perm.clientPermission, employeePermission: perm.employeePermission,
      ),
    ).listen((result) {
      if (!mounted || _combinedSub == null) return;

      final fmPermHash = result.fileManagerRows.map((r) => '${r.id}:${r.permission ?? ''}').join('|');

      if (_permissionsInitialized && !_isAdmin && !_justUpdatedPermissions) {
        final permChanged = result.visibleTabIds != _prevVisibleTabIds ||
            result.casePermission != _prevCasePermission ||
            result.clientPermission != _prevClientPermission ||
            result.employeePermission != _prevEmployeePermission ||
            fmPermHash != _prevFmPermissionHash;

        if (permChanged) {
          final ctx = context;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              PermissionRevokedDialog.show(ctx, onReload: () {
                if (mounted) { _permissionsInitialized = false; _setupStreams(); }
              });
            }
          });
          return;
        }
      }

      if (!mounted) return;
      setState(() {
        fileManagerRows = result.fileManagerRows;
        employees = result.employees;
        _caseFolders.ensureCasesOf(result.fileManagerRows, [
          result.fileManagerRows.map((r) => r.id),
          result.clients.map((c) => c.id),
          result.employees.map((e) => e.id),
          result.cases.map((c) => c.id),
        ]);
        clients = result.clients;
        cases = result.cases;
        visibleTabIds = result.visibleTabIds;
        casePermission = result.casePermission;
        clientPermission = result.clientPermission;
        employeePermission = result.employeePermission;
      });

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
    _combinedSub?.cancel();
    _combinedSub = null;
    _searchCtrl.dispose();
    super.dispose();
  }

  void _navigateToBreadcrumb(int index) {
    // Pop back to the target breadcrumb level
    final popsNeeded = _breadcrumbs.length - 1 - index;
    for (int i = 0; i < popsNeeded; i++) {
      if (Navigator.of(context).canPop()) Navigator.of(context).pop();
    }
  }

  Future<void> _pickAndUpload() async {
    setState(() => _isUploading = true);
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom, allowedExtensions: _allowedExtensions, allowMultiple: true, withData: true,
      );
      if (result == null || result.files.isEmpty) return;

      final List<String> skipped = [];
      final List<PlatformFile> valid = [];
      for (final pf in result.files) {
        if (pf.size > _maxFileSizeBytes) { skipped.add(pf.name); } else { valid.add(pf); }
      }
      if (skipped.isNotEmpty && mounted) showFileSizeError(context, skipped);
      if (valid.isEmpty) return;

      final firm = Globals.firmDetails;
      final availableSpace = (firm?.allocatedStorage ?? 0) - (firm?.usedStorage ?? 0);
      final totalUploadSize = valid.fold<double>(0, (sum, pf) => sum + pf.size);
      if (totalUploadSize > availableSpace) {
        if (mounted) showStorageLimitError(context, totalUploadSize, availableSpace, valid.map((pf) => pf.name).toList());
        return;
      }

      final List<SyncOp> uploadOps = [];
      final List<String> failedFiles = [];
      int successCount = 0;

      for (final pf in valid) {
        final ext = pf.extension ?? '';
        final id = const Uuid().v4();
        final now = DateTime.now();
        final firmId = Globals.firmDetails?.id;

        String? folderId = widget.folderId.startsWith('case_')
            ? widget.folderId.substring(5)
            : widget.folderId.startsWith('emp_')
                ? widget.folderId.substring(4)
                : widget.folderId.startsWith('client_')
                    ? widget.folderId.substring(7)
                    : widget.folderId;

        final fileName = _uniqueFileName(pf.name, folderId);
        final Uint8List? bytes = pf.bytes;
        if (bytes == null) { failedFiles.add(pf.name); continue; }

        String? fileUrl;
        double fileSize = pf.size.toDouble();
        try {
          final objectKey = 'fileManager/${firmId ?? "unknown"}/$id/$fileName';
          final contentType = SupabaseStorageService.inferContentType(fileName);
          fileUrl = await SupabaseStorageService.uploadFile(objectKey: objectKey, bytes: bytes, contentType: contentType);
          fileSize = bytes.length.toDouble();
        } catch (e) {
          debugPrint('Upload failed for ${pf.name}: $e');
          failedFiles.add(pf.name);
          continue;
        }

        final fileType = switch (typeFromExtension(ext)) {
          _FileType.pdf => 'pdf', _FileType.image => 'image', _FileType.document => 'document',
          _FileType.spreadsheet => 'spreadsheet', _FileType.video => 'video', _FileType.audio => 'audio',
          _FileType.archive => 'archive', _FileType.code => 'code', _ => 'other',
        };

        await _db.into(_db.fileManager).insertOnConflictUpdate(FileManagerCompanion(
          id: Value(id), createdAt: Value(now), updatedAt: Value(now),
          folderOrFile: const Value('file'), fileName: Value(fileName), fileType: Value(fileType),
          fileSize: Value(fileSize), fileUrl: Value(fileUrl), folderId: Value(folderId), firmId: Value(firmId),
        ));

        uploadOps.add(SyncOp(tableName: 'file_manager', type: SyncType.insert, data: {
          'id': id, 'created_at': now.toUtc().toIso8601String(), 'updated_at': now.toUtc().toIso8601String(),
          'row_deleted': false, 'folder_or_file': 'file', 'file_name': fileName, 'file_type': fileType,
          'file_size': fileSize, 'file_url': fileUrl, 'folder_id': folderId, 'firm_id': firmId, 'trash': false,
        }, description: 'Uploaded file: $fileName'));

        successCount++;
      }

      if (uploadOps.isNotEmpty) await LocalToCloud.syncData(ops: uploadOps);
      if (mounted) {
        if (failedFiles.isNotEmpty) showUploadFailedError(context, failedFiles);
        if (successCount > 0) ToastService.show('$successCount file${successCount == 1 ? '' : 's'} uploaded successfully');
      }
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }
  }

  Future<void> _createNewFolder() async {
    final result = await showNewFolderDialog(context);
    if (result == null || result.name.isEmpty) return;

    final name = result.name;
    final permissions = resolvePermissionsForNewFolder(result.permissions);
    final id = const Uuid().v4();
    final now = DateTime.now();
    final firmId = Globals.firmDetails?.id;

    String? folderId = widget.folderId.startsWith('case_')
        ? widget.folderId.substring(5)
        : widget.folderId.startsWith('emp_')
            ? widget.folderId.substring(4)
            : widget.folderId.startsWith('client_')
                ? widget.folderId.substring(7)
                : widget.folderId;

    final duplicate = fileManagerRows.any((r) =>
        r.folderOrFile == 'folder' && !r.trash &&
        r.folderId == folderId &&
        (r.folderName ?? '').toLowerCase() == name.toLowerCase());
    if (duplicate) {
      if (mounted) ToastService.show('A folder named "$name" already exists here', type: ToastType.error);
      return;
    }

    _justUpdatedPermissions = true;
    final permissionJson = permissions.isNotEmpty ? jsonEncode(permissions) : null;

    await _db.into(_db.fileManager).insertOnConflictUpdate(FileManagerCompanion(
      id: Value(id), createdAt: Value(now), updatedAt: Value(now),
      folderOrFile: const Value('folder'), folderName: Value(name),
      folderId: Value(folderId), firmId: Value(firmId), permission: Value(permissionJson),
    ));

    await LocalToCloud.syncData(ops: [SyncOp(tableName: 'file_manager', type: SyncType.insert, data: {
      'id': id, 'created_at': now.toUtc().toIso8601String(), 'updated_at': now.toUtc().toIso8601String(),
      'row_deleted': false, 'folder_or_file': 'folder', 'folder_name': name,
      'folder_id': folderId, 'firm_id': firmId, 'trash': false,
      'permission': permissions.isNotEmpty ? permissions : null,
    }, description: 'Created folder: $name')]);

    if (mounted) ToastService.show('Folder "$name" created successfully');
  }

  Future<void> _renameItem(_FileItem item) async {
    final newName = await NewFolderDialog.showRename(context, currentName: item.name);
    if (newName == null || newName.isEmpty || newName == item.name) return;

    final parentFolderId = item.parentId == _rootId ? null : item.parentId;
    final duplicate = fileManagerRows.any((r) {
      if (r.id == item.id || r.trash) return false;
      final sameParent = parentFolderId == null ? (r.folderId == null || r.folderId!.isEmpty || r.folderId == _rootId) : r.folderId == parentFolderId;
      final rName = r.folderOrFile == 'folder' ? r.folderName : r.fileName;
      return sameParent && (rName ?? '').toLowerCase() == newName.toLowerCase();
    });
    if (duplicate) { if (mounted) ToastService.show('"$newName" already exists here', type: ToastType.error); return; }

    final now = DateTime.now();
    await (_db.update(_db.fileManager)..where((t) => t.id.equals(item.id))).write(FileManagerCompanion(
      updatedAt: Value(now),
      folderName: item.isFolder ? Value(newName) : const Value.absent(),
      fileName: !item.isFolder ? Value(newName) : const Value.absent(),
    ));

    final updateData = <String, dynamic>{'id': item.id, 'updated_at': now.toUtc().toIso8601String()};
    if (item.isFolder) { updateData['folder_name'] = newName; } else { updateData['file_name'] = newName; }
    await LocalToCloud.syncData(ops: [SyncOp(tableName: 'file_manager', type: SyncType.update, data: updateData, description: 'Renamed to "$newName"')]);

    if (_selectedFile?.id == item.id) setState(() => _selectedFile = null);
    if (mounted) ToastService.show('Renamed to "$newName"');
  }

  Future<void> _deleteItem(_FileItem item) async {
    final result = await showDialog<String>(
      context: context, barrierColor: Colors.black.withValues(alpha: 0.5),
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        final textTheme = Theme.of(ctx).textTheme;
        return Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          backgroundColor: cs.surface, elevation: 0, insetPadding: const EdgeInsets.symmetric(horizontal: 40),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 400), padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(color: cs.surface, borderRadius: BorderRadius.circular(20), border: Border.all(color: cs.outline.withValues(alpha: 0.2)), boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.1), blurRadius: 20, offset: const Offset(0, 10))]),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: Colors.red.withValues(alpha: 0.1), shape: BoxShape.circle), child: const Icon(Icons.delete_outline_rounded, color: Colors.red, size: 32)),
              const SizedBox(height: 16),
              Text(item.isFolder ? 'Delete Folder' : 'Delete File', textAlign: TextAlign.center, style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold, color: cs.onSurface)),
              const SizedBox(height: 12),
              Text('What would you like to do with "${item.name}"?', textAlign: TextAlign.center, style: textTheme.bodyMedium?.copyWith(color: cs.onSurface.withValues(alpha: 0.7), height: 1.5)),
              const SizedBox(height: 24),
              SizedBox(width: double.infinity, child: ElevatedButton.icon(onPressed: () => Navigator.of(ctx).pop('trash'), style: ElevatedButton.styleFrom(backgroundColor: cs.primary, foregroundColor: cs.onPrimary, padding: const EdgeInsets.symmetric(vertical: 14), elevation: 0, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))), icon: const Icon(Icons.delete_outline_rounded, size: 18), label: Text('Move to Trash', style: textTheme.bodyMedium?.copyWith(color: cs.onPrimary, fontWeight: FontWeight.bold)))),
              const SizedBox(height: 10),
              SizedBox(width: double.infinity, child: ElevatedButton.icon(onPressed: () => Navigator.of(ctx).pop('permanent'), style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 14), elevation: 0, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))), icon: const Icon(Icons.delete_forever_rounded, size: 18), label: Text('Delete Permanently', style: textTheme.bodyMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.w600)))),
              const SizedBox(height: 10),
              SizedBox(width: double.infinity, child: TextButton(onPressed: () => Navigator.of(ctx).pop(), style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: cs.outline.withValues(alpha: 0.3)))), child: Text('Cancel', style: textTheme.bodyMedium?.copyWith(color: cs.onSurface.withValues(alpha: 0.7), fontWeight: FontWeight.w600)))),
            ]),
          ),
        );
      },
    );

    if (result == null || !mounted) return;

    final now = DateTime.now();
    if (result == 'trash') {
      await (_db.update(_db.fileManager)..where((t) => t.id.equals(item.id))).write(FileManagerCompanion(trash: const Value(true), updatedAt: Value(now)));
      await LocalToCloud.syncData(ops: [SyncOp(tableName: 'file_manager', type: SyncType.update, data: {'id': item.id, 'trash': true, 'updated_at': now.toUtc().toIso8601String()}, description: 'Moved "${item.name}" to trash')]);
      if (_selectedFile?.id == item.id) setState(() => _selectedFile = null);
      if (mounted) ToastService.show('"${item.name}" moved to trash');
    } else if (result == 'permanent') {
      await (_db.update(_db.fileManager)..where((t) => t.id.equals(item.id))).write(FileManagerCompanion(rowDeleted: const Value(true), updatedAt: Value(now)));
      await LocalToCloud.syncData(ops: [SyncOp(tableName: 'file_manager', type: SyncType.update, data: {'id': item.id, 'row_deleted': true, 'updated_at': now.toUtc().toIso8601String()}, description: 'Deleted "${item.name}" permanently')]);
      if (_selectedFile?.id == item.id) setState(() => _selectedFile = null);
      if (mounted) ToastService.show('"${item.name}" deleted permanently');
    }
  }

  Future<void> _moveItem(_FileItem item) async {
    final allItems = <({String id, String name, String parentId, bool isFolder})>[];
    if (visibleTabIds.contains('users_employees')) {
      allItems.add((id: _predefinedEmployeesId, name: 'Employees', parentId: _rootId, isFolder: true));
      for (final emp in employees) { allItems.add((id: 'emp_${emp.id}', name: emp.name ?? 'Unknown', parentId: _predefinedEmployeesId, isFolder: true)); }
    }
    if (visibleTabIds.contains('clients')) {
      allItems.add((id: _predefinedClientsId, name: 'Clients', parentId: _rootId, isFolder: true));
      for (final client in clients) { allItems.add((id: 'client_${client.id}', name: client.name ?? 'Unknown', parentId: _predefinedClientsId, isFolder: true)); }
    }
    if (visibleTabIds.contains('cases')) {
      allItems.add((id: _predefinedCasesId, name: 'Cases', parentId: _rootId, isFolder: true));
      for (final c in filteredCases()) {
        final names = getCasePartyNames(c);
        allItems.add((id: 'case_${c.id}', name: '${c.caseNumber ?? 'N/A'} - ${names.applicant} vs ${names.respondent}', parentId: _predefinedCasesId, isFolder: true));
      }
    }
    allItems.addAll(fileManagerRows.where((r) => r.folderOrFile == 'folder' && !r.trash).map((f) => (id: f.id, name: f.folderName ?? 'Untitled', parentId: f.folderId ?? _rootId, isFolder: true)));

    final destinationId = await MoveToDialog.show(context, sourceItemParentId: item.parentId, sourceItemId: item.id, allItems: allItems);
    if (destinationId == null || destinationId == item.parentId) return;

    final now = DateTime.now();
    String? newFolderId;
    if (destinationId == _rootId) { newFolderId = null; }
    else if (destinationId == _predefinedCasesId || destinationId == _predefinedEmployeesId || destinationId == _predefinedClientsId) { newFolderId = destinationId; }
    else if (destinationId.startsWith('case_')) { newFolderId = destinationId.substring(5); }
    else if (destinationId.startsWith('emp_')) { newFolderId = destinationId.substring(4); }
    else if (destinationId.startsWith('client_')) { newFolderId = destinationId.substring(7); }
    else { newFolderId = destinationId; }

    await (_db.update(_db.fileManager)..where((t) => t.id.equals(item.id))).write(FileManagerCompanion(updatedAt: Value(now), folderId: Value(newFolderId)));
    await LocalToCloud.syncData(ops: [SyncOp(tableName: 'file_manager', type: SyncType.update, data: {'id': item.id, 'updated_at': now.toUtc().toIso8601String(), 'folder_id': newFolderId}, description: 'Moved item')]);

    if (_selectedFile?.id == item.id) setState(() => _selectedFile = null);
    if (mounted) ToastService.show('Moved successfully');
  }

  Future<void> _managePermissions(_FileItem item) async {
    final folderId = item.isFolder ? item.id : item.parentId;
    final folder = fileManagerRows.firstWhere((r) => r.id == folderId, orElse: () => throw StateError('Folder not found'));

    List<Map<String, String>> existingPerms = [];
    if (folder.permission != null && folder.permission!.isNotEmpty) {
      try {
        final List<dynamic> decoded = jsonDecode(folder.permission!);
        existingPerms = decoded.whereType<Map<String, dynamic>>().map((p) => {'user_id': p['user_id']?.toString() ?? '', 'type': p['type']?.toString() ?? 'viewer'}).where((p) => p['user_id']!.isNotEmpty).toList();
      } catch (_) {}
    }

    final result = await showManagePermissionsDialog(context, initialPermissions: existingPerms);
    if (result == null) return;

    _justUpdatedPermissions = true;
    final permissionJson = result.permissions.isNotEmpty ? jsonEncode(result.permissions) : null;
    final now = DateTime.now();

    await (_db.update(_db.fileManager)..where((t) => t.id.equals(folderId))).write(FileManagerCompanion(updatedAt: Value(now), permission: Value(permissionJson)));
    await LocalToCloud.syncData(ops: [SyncOp(tableName: 'file_manager', type: SyncType.update, data: {'id': folderId, 'updated_at': now.toUtc().toIso8601String(), 'permission': permissionJson != null ? jsonDecode(permissionJson) : null}, description: 'Updated permissions')]);

    if (mounted) ToastService.show('Permissions updated');
  }

  void _handleMenuAction(String action, _FileItem item) {
    Future.delayed(const Duration(milliseconds: 150), () {
      if (!mounted) return;
      switch (action) {
        case 'rename': _renameItem(item);
        case 'move': _moveItem(item);
        case 'delete': _deleteItem(item);
        case 'manage_permissions': _managePermissions(item);
      }
    });
  }

  Widget _buildBreadcrumbTrail(ColorScheme cs) {
    if (_breadcrumbs.isEmpty) return const SizedBox.shrink();
    return SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
      for (int i = 0; i < _breadcrumbs.length; i++) ...[
        if (i > 0) Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: Icon(Icons.chevron_right_rounded, size: 16, color: cs.onSurface.withValues(alpha: 0.3))),
        InkWell(onTap: i < _breadcrumbs.length - 1 ? () => _navigateToBreadcrumb(i) : null, borderRadius: BorderRadius.circular(6), child: Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4), decoration: BoxDecoration(color: i == _breadcrumbs.length - 1 ? cs.tertiary.withValues(alpha: 0.08) : Colors.transparent, borderRadius: BorderRadius.circular(6)), child: Text(_breadcrumbs[i].name, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: i == _breadcrumbs.length - 1 ? cs.tertiary : cs.onSurface.withValues(alpha: 0.55), fontWeight: i == _breadcrumbs.length - 1 ? FontWeight.w600 : FontWeight.w500)))),
      ],
    ]));
  }

  Widget _buildFileCard(ColorScheme cs, _FileItem item) {
    final isSelected = _selectedFile?.id == item.id;
    final icon = _iconForType(item.type);
    final color = _colorForType(item.type, cs);
    final cnt = item.isFolder ? childCount(item.id) : 0;
    final trashOpacity = item.isTrash ? 0.35 : 1.0;
    final folderId = item.isFolder ? item.id : item.parentId;

    return FileManagerItemCard(
      itemName: item.name, isFolder: item.isFolder, isPredefined: item.isPredefined, isTrash: item.isTrash,
      isSelected: isSelected, childCount: cnt, icon: icon, iconColor: color,
      typeSubtitle: '${_typeLabel(item.type)} · ${_formatBytes(item.sizeBytes)}',
      relativeDate: _formatRelativeDate(item.modifiedAt), date: _formatDate(item.modifiedAt),
      trashOpacity: trashOpacity,
      permissionType: item.isFolder ? getFolderPermissionType(folderId) : getFolderPermissionType(item.parentId),
      isTrashMode: false,
      onTap: () {
        if (item.isFolder) { _openFolder(item, isFromTrash: widget.isFromTrash); } else { _showFileDetailsBottomSheet(context, item); }
      },
      onMenuAction: (value) => _handleMenuAction(value, item),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    final items = currentItems(folderId: widget.folderId, activeCategory: _QuickCategory.allFiles, searchQuery: _searchQuery);
    final folders = items.where((f) => f.isFolder).toList();
    final files = items.where((f) => !f.isFolder).toList();

    return PhoneScaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        leading: const AppBackButton(),
        backgroundColor: colorScheme.surface, elevation: 0,
        title: Align(alignment: Alignment.centerRight, child: Text(widget.folderName, style: textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold, color: colorScheme.onSurface))),
      ),
      bottomNavigationBar: const _StorageSection(),
      body: GestureDetector(
          onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
          behavior: HitTestBehavior.opaque,
          child: ListView(padding: const EdgeInsets.only(top: 10, bottom: 100), children: [
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: CustomTextField(controller: _searchCtrl, hintText: 'Search files...', showLeadingIcon: true, leadingIcon: CupertinoIcons.search, fillColor: colorScheme.primary.withValues(alpha: 0.05), onChanged: (value) { setState(() { _searchQuery = value; }); }, suffix: _searchQuery.isNotEmpty ? InkWell(onTap: () => setState(() { _searchQuery = ''; _searchCtrl.clear(); }), borderRadius: BorderRadius.circular(6), child: Padding(padding: const EdgeInsets.all(6), child: Icon(Icons.close_rounded, size: 16, color: colorScheme.onSurface.withValues(alpha: 0.4)))) : null)),
            ]),
          const SizedBox(height: 16),
          if (_breadcrumbs.length > 1) ...[
            Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: Row(children: [
              Material(color: Colors.transparent, child: InkWell(onTap: () => _navigateToBreadcrumb(_breadcrumbs.length - 2), borderRadius: BorderRadius.circular(8), child: Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6), child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.arrow_back_rounded, size: 16, color: colorScheme.onSurface.withValues(alpha: 0.6)), const SizedBox(width: 4), Text('Back', style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurface.withValues(alpha: 0.6), fontWeight: FontWeight.w500))])))),
              Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: Container(width: 1, height: 20, color: colorScheme.outlineVariant.withValues(alpha: 0.3))),
              Expanded(child: _buildBreadcrumbTrail(colorScheme)),
            ])),
            const SizedBox(height: 8),
          ],
          if (items.isEmpty)
            Padding(padding: const EdgeInsets.symmetric(vertical: 60), child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(width: 72, height: 72, decoration: BoxDecoration(color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.4), shape: BoxShape.circle), child: Icon(Icons.folder_off_rounded, size: 32, color: colorScheme.onSurface.withValues(alpha: 0.25))),
              const SizedBox(height: 16),
              Text(_searchQuery.isNotEmpty ? 'No files match your search' : 'This folder is empty', style: textTheme.bodyMedium?.copyWith(color: colorScheme.onSurface.withValues(alpha: 0.45))),
              const SizedBox(height: 4),
              Text(_searchQuery.isNotEmpty ? 'Try a different keyword' : 'Upload files to get started', style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurface.withValues(alpha: 0.3))),
            ])))
          else
            ListView(shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), padding: const EdgeInsets.fromLTRB(20, 12, 20, 16), children: [
              if (folders.isNotEmpty) ...[
                Row(children: [Text('Folders', style: textTheme.labelMedium?.copyWith(color: colorScheme.onSurface.withValues(alpha: 0.45), fontWeight: FontWeight.w600, fontSize: 11, letterSpacing: 0.3)), const SizedBox(width: 6), Container(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1), decoration: BoxDecoration(color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.4), borderRadius: BorderRadius.circular(4)), child: Text('${folders.length}', style: textTheme.labelSmall?.copyWith(color: colorScheme.onSurface.withValues(alpha: 0.4), fontSize: 10, fontWeight: FontWeight.w600)))]),
                const SizedBox(height: 6),
                ...folders.map((f) => _buildFileCard(colorScheme, f)),
              ],
              if (folders.isNotEmpty && files.isNotEmpty) const SizedBox(height: 16),
              if (files.isNotEmpty) ...[
                Row(children: [Text('Files', style: textTheme.labelMedium?.copyWith(color: colorScheme.onSurface.withValues(alpha: 0.45), fontWeight: FontWeight.w600, fontSize: 11, letterSpacing: 0.3)), const SizedBox(width: 6), Container(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1), decoration: BoxDecoration(color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.4), borderRadius: BorderRadius.circular(4)), child: Text('${files.length}', style: textTheme.labelSmall?.copyWith(color: colorScheme.onSurface.withValues(alpha: 0.4), fontSize: 10, fontWeight: FontWeight.w600)))]),
                const SizedBox(height: 6),
                ...files.map((f) => _buildFileCard(colorScheme, f)),
              ],
            ]),
      ])),
      floatingActionButton: MediaQuery.of(context).viewInsets.bottom > 0
          ? null
          : _FileManagerFab(
              isUploading: _isUploading,
              canUpload: !widget.isFromTrash && canUploadInCurrentFolder(),
              onAdd: () => showAddOptions(context, onUpload: _pickAndUpload, onNewFolder: _createNewFolder),
            ),
    );
  }
}
