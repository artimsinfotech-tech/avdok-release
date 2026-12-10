import 'dart:async';
import 'package:avdok/services/e2ee/e2ee_fields.dart';
import 'package:avdok/services/e2ee/e2ee_sync.dart';
import 'dart:io';
import 'package:uuid/uuid.dart';
import 'dart:convert';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:image/image.dart' as img;
import 'database.dart';
import '../services/hierarchy.dart';
import 'sync_to_drift_and_subscribe.dart';
import '../Global/toast/toast_service.dart';
import '../services/globals.dart';
import '../services/supabase_storage_service.dart';

enum SyncType { insert, update, delete }

/// Represents an audit log entry
class LocalLog {
  final String action;
  final String? tableName;
  final String? rowId;
  final String? description;
  final String? status;
  final String? errorMessage;

  LocalLog({
    required this.action,
    this.tableName,
    this.rowId,
    this.description,
    this.status,
    this.errorMessage,
  });
}

/// Represents a file to be uploaded to Supabase Storage
class FileUploadInfo {
  final String fieldName; // e.g., 'user_image', 'enrolement_file_path'
  final String storagePath; // e.g., 'userImage/$userId.jpg'
  final dynamic file; // File (native) or Uint8List (web)
  final String? fileExtension; // e.g., 'jpg', 'pdf'

  FileUploadInfo({
    required this.fieldName,
    required this.storagePath,
    required this.file,
    this.fileExtension,
  });
}

class SyncOp {
  final String tableName;
  final Map<String, dynamic> data;
  final SyncType type;
  final List<FileUploadInfo>? files; // Files to upload before syncing
  final bool
  deleteOldFile; // Whether to delete old file if a new one is uploaded
  final List<String>?
  clearFiles; // Field names whose files should be deleted from storage (e.g. ['user_image'])
  final String? description; // Custom audit log description
  final String?
  action; // Custom action name for audit log (e.g. 'Approve Insertion')

  SyncOp({
    required this.tableName,
    required this.data,
    required this.type,
    this.files,
    this.deleteOldFile = false,
    this.clearFiles,
    this.description,
    this.action,
  });

  // Keep isInsert for backward compatibility if needed, but internally uses type
  bool get isInsert => type == SyncType.insert;
}

class LocalToCloud {
  static final _db = AppDatabase.instance;
  static final _supa = Supabase.instance.client;

  /// Rows of the task tables whose optimistic local write has not been
  /// confirmed by the cloud yet ("table:id"). A pull or realtime echo that
  /// started before the write must not overwrite them with older data (see
  /// [isRowSyncing]).
  static final Set<String> _inFlightRows = {};

  /// Tables whose rows are mirrored back from the cloud after a write, so the
  /// local copy (and the UI that watches it) always equals the server's.
  static const _mirroredTables = {'tasks', 'assigned_task'};

  /// True while [syncData] is still saving this row to the cloud. Pulls skip
  /// such rows; [syncData] re-reads them from the cloud when it is done.
  static bool isRowSyncing(String table, String id) =>
      _inFlightRows.contains('$table:$id');

  static Iterable<String> _mirroredKeys(List<SyncOp> ops) => [
    for (final op in ops)
      if (_mirroredTables.contains(op.tableName) && op.data['id'] is String)
        '${op.tableName}:${op.data['id']}',
  ];

  /// Re-reads the task rows touched by [ops] from the cloud into Drift so the
  /// local copy matches the server whatever happened during the write
  /// (a stale pull overwrote it, a rollback ran although the cloud committed,
  /// ...). Best effort: offline simply leaves local as it is.
  static Future<void> _mirrorFromCloud(List<SyncOp> ops) async {
    try {
      final idsByTable = <String, Set<String>>{};
      for (final key in _mirroredKeys(ops)) {
        final i = key.indexOf(':');
        idsByTable
            .putIfAbsent(key.substring(0, i), () => {})
            .add(key.substring(i + 1));
      }
      for (final entry in idsByTable.entries) {
        await SyncToDriftAndSubscribe.refreshRowsFromCloud(
          entry.key,
          entry.value.toList(),
        );
      }
    } catch (e) {
      debugPrint('LocalToCloud: ⚠ Could not mirror rows from cloud: $e');
    }
  }

  /// After an error that does not prove the server rejected the batch (the
  /// connection dropped, a timeout, ...), asks the cloud whether the batch was
  /// in fact committed. The batch is atomic, so if every checkable row carries
  /// this batch's data, all of it was saved. Returns false when unsure.
  static Future<bool> _batchWasCommitted(List<SyncOp> ops) async {
    try {
      var checked = 0;
      for (final op in ops) {
        const unreadable = {
          'notifications',
          'logs',
          'profiles',
          'last_notification_updated_at',
        };
        final id = op.data['id'];
        if (unreadable.contains(op.tableName) || id is! String) continue;
        final sentAt = DateTime.tryParse('${op.data['updated_at']}');
        if (op.type != SyncType.insert && sentAt == null) continue;

        final row = await _supa
            .from(op.tableName)
            .select('id, updated_at')
            .eq('id', id)
            .maybeSingle();
        if (row == null) return false;
        if (op.type != SyncType.insert) {
          final cloudAt = DateTime.tryParse('${row['updated_at']}');
          if (cloudAt == null ||
              cloudAt.difference(sentAt!).abs() >
                  const Duration(milliseconds: 1)) {
            return false;
          }
        }
        checked++;
      }
      return checked > 0;
    } catch (_) {
      return false;
    }
  }

  /// Unified sync engine for inserting or updating data across multiple tables.
  /// 1. Uploads files to Supabase Storage first (if any).
  /// 2. Saves to local Drift with file URLs.
  /// 3. Pops the UI context immediately.
  /// 4. Sends the whole batch to Supabase as ONE atomic call
  ///    (`apply_sync_batch`): all ops are saved or none are.
  /// 5. If that fails, it rolls back every local change and shows a toast, so
  ///    the local database and the cloud always stay identical.
  static Future<void> syncData({
    BuildContext? context,
    required List<SyncOp> ops,
    VoidCallback? onPop,
    bool popOnSuccess = true,
  }) async {
    final navigator = context != null ? Navigator.of(context) : null;
    final List<dynamic> oldLocalRows = []; // To hold backups for rollback
    // Files uploaded for each op, so they can be discarded if the save fails.
    final Map<int, Set<String>> uploadedByOp = {};

    // 1. Upload files first and update data with URLs
    try {
      for (var opIndex = 0; opIndex < ops.length; opIndex++) {
        final op = ops[opIndex];
        if (op.files != null && op.files!.isNotEmpty) {
          final uploadResult = await _uploadFiles(op.files!);
          uploadedByOp[opIndex] = uploadResult.urls.values.toSet();
          // Update the data with uploaded file URLs
          // But skip for tables that don't have file columns (like global_approval)
          // For global_approval, files are uploaded but URLs are stored in new_data JSON
          if (op.tableName != 'global_approval') {
            op.data.addAll(uploadResult.urls);
            // Auto-inject file sizes for known field→size column mappings
            const fileSizeColumns = {
              'final_order_judgement_file': 'final_order_judgement_file_size',
              'expence_file_url': 'expence_file_url_size',
              'file_upload_url': 'file_upload_url_size',
              'user_image': 'user_image_size',
              'enrolement_file_path': 'enrolement_file_path_size',
              'adhar_file_path': 'adhar_file_path_size',
              'firm_logo': 'firm_logo_size',
            };
            for (final entry in uploadResult.sizes.entries) {
              final sizeKey = fileSizeColumns[entry.key];
              if (sizeKey != null && !op.data.containsKey(sizeKey)) {
                op.data[sizeKey] = entry.value;
              }
            }
          }
        }
        // For global_approval, sum up *_size fields from new_data JSON
        if (op.tableName == 'global_approval') {
          op.data['total_file_uploaded_size'] = calculateFileSizeFromJson(
            op.data['new_data'] as String?,
          );
        }
      }
    } catch (e) {
      debugPrint('LocalToCloud File Upload Error: $e');
      if (context != null && context.mounted) {
        ToastService.show('Failed to upload files', type: ToastType.error);
      }
      await _discardUnsavedUploads(
        ops,
        oldLocalRows,
        uploadedByOp,
        0,
        onlyCertain: true,
      );
      return;
    }

    // A second change to a task row while the first is still being saved
    // would build on stale data and race the first one, so refuse it.
    final rowKeys = _mirroredKeys(ops).toList();
    if (rowKeys.any(_inFlightRows.contains)) {
      if (context != null && context.mounted) {
        ToastService.show(
          'Still saving the previous change, please try again in a moment',
          type: ToastType.error,
        );
      }
      await _discardUnsavedUploads(
        ops,
        oldLocalRows,
        uploadedByOp,
        0,
        onlyCertain: true,
      );
      return;
    }
    _inFlightRows.addAll(rowKeys);

    // 2. Perform Local Drift Operations
    try {
      final now = DateTime.now().toUtc();
      // One transaction: if any local write throws, Drift undoes the ones
      // before it, so a half-applied batch can never stay in the local DB.
      await _db.transaction(() async {
        for (final op in ops) {
          // Automatically inject updated_at for all records except specific ones
          if (op.tableName != 'notifications' &&
              op.tableName != 'profiles' &&
              op.tableName != 'logs' &&
              op.tableName != 'last_notification_updated_at') {
            op.data['updated_at'] = now.toIso8601String();
          }

          // Automatically inject created_at for NEW records if not present
          if (op.type == SyncType.insert && op.data['created_at'] == null) {
            op.data['created_at'] = now.toIso8601String();
          }

          // For deletes, we also need to set row_deleted to true for Supabase
          if (op.type == SyncType.delete && op.tableName != 'notifications') {
            op.data['row_deleted'] = true;
          }

          final companion = _mapToCompanion(op.tableName, op.data);
          if (companion == null) {
            debugPrint('LocalToCloud: Unsupported mapping for ${op.tableName}');
            oldLocalRows.add(null);
            continue;
          }

          if (op.type == SyncType.insert) {
            await _insertLocal(op.tableName, companion);
            oldLocalRows.add(null);
          } else if (op.type == SyncType.update) {
            final existing = await _getExistingLocal(
              op.tableName,
              op.data['id'] as String,
            );
            oldLocalRows.add(existing);
            await _updateLocal(op.tableName, companion);
          } else if (op.type == SyncType.delete) {
            final existing = await _getExistingLocal(
              op.tableName,
              op.data['id'] as String,
            );
            oldLocalRows.add(existing);
            await _deleteLocal(op.tableName, op.data['id'] as String);
          }
        }
      });
    } catch (e) {
      debugPrint('LocalToCloud Local Error: $e');
      _inFlightRows.removeAll(rowKeys);
      if (context != null && context.mounted) {
        ToastService.show('Failed to save data locally', type: ToastType.error);
      }
      await _discardUnsavedUploads(
        ops,
        oldLocalRows,
        uploadedByOp,
        0,
        onlyCertain: true,
      );
      return;
    }

    // 3. Pop the UI or trigger callback immediately
    // The local write is done, so a UI callback that throws must not skip the
    // cloud save (that would leave local ahead of the cloud for good).
    try {
      if (onPop != null) {
        onPop();
      } else if (popOnSuccess && context != null && context.mounted) {
        navigator?.pop();
      }
    } catch (e) {
      debugPrint('LocalToCloud: onPop callback failed: $e');
    }

    // 4. Cloud sync. The whole batch goes to Supabase in ONE call to the
    // apply_sync_batch function, which runs every op in a single database
    // transaction: either all of them are saved or none are. So on failure
    // there is nothing to undo in the cloud, and rolling back the local
    // database completely (below) leaves both sides identical.
    Globals.syncing = true;
    try {
      Object? failure;
      // Set when the batch never left the device (it could not be
      // encrypted): certainly not committed.
      var notSent = false;
      List<Map<String, dynamic>>? cloudOps;
      try {
        cloudOps = [
          for (var i = 0; i < ops.length; i++)
            {
              'table': ops[i].tableName,
              'type': ops[i].type == SyncType.insert ? 'insert' : 'update',
              'data': await _cloudPayload(ops[i], oldLocalRows[i]),
            },
        ];
      } catch (e) {
        failure = e;
        notSent = true;
      }
      if (cloudOps != null) {
        try {
          await _supa.rpc('apply_sync_batch', params: {'p_ops': cloudOps});
        } catch (e) {
          failure = e;
        }
      }

      // A non-Postgrest error (dropped connection, timeout) does not prove the
      // batch failed: the server may have committed it and only the reply was
      // lost. Rolling local back then would leave the UI showing the OLD state
      // while the cloud (and everyone else) has the new one. So ask the cloud.
      if (failure != null && !notSent && failure is! PostgrestException) {
        if (await _batchWasCommitted(ops)) {
          debugPrint('LocalToCloud: reply lost but batch is in the cloud');
          failure = null;
        }
      }

      if (failure != null) {
        debugPrint('LocalToCloud Cloud Error: $failure');
        // The firm turned encryption on after this device last synced: its
        // save went out in plaintext and was refused. Catch up (the sync
        // checks the firm's encryption state first) and let the user retry.
        final encryptionTurnedOn =
            failure is PostgrestException &&
            failure.message.contains('e2ee_plaintext_rejected') &&
            !E2eeSync.encryptWrites;
        if (encryptionTurnedOn) {
          unawaited(SyncToDriftAndSubscribe.syncAll());
        }
        ToastService.show(
          encryptionTurnedOn
              ? 'Your firm has just turned on encryption. Updating this device - please save again in a moment.'
              : failure is PostgrestException
              ? 'Unable to sync to cloud: ${failure.message}'
              : notSent
              ? 'Unable to save: $failure'
              : 'Unable to sync to cloud, check internet connection',
          type: ToastType.error,
        );

        // Nothing was saved in the cloud, so undo EVERY local write, newest
        // first so that two ops on the same row restore to the original.
        debugPrint(
          'LocalToCloud: ⟲ Rolling back ${ops.length} local operation(s)',
        );
        for (var r = ops.length - 1; r >= 0; r--) {
          await _rollbackLocalOp(ops[r], oldLocalRows[r]);
        }

        // If the server rejected the batch, the uploaded files are orphans.
        // If the outcome is unknown (connection dropped mid-request) the batch
        // may have committed and reference them, so leave them alone.
        if (failure is PostgrestException || notSent) {
          await _discardUnsavedUploads(ops, oldLocalRows, uploadedByOp, 0);
        }
        _inFlightRows.removeAll(rowKeys);
        await _mirrorFromCloud(ops);
        await _recordAuditLogs(ops, 'failed', failure.toString());
        return;
      }

      // 5. Saved: clean up files the new rows replaced or cleared.
      for (var i = 0; i < ops.length; i++) {
        final op = ops[i];
        final oldRow = oldLocalRows[i];
        if (op.type == SyncType.update && oldRow != null) {
          try {
            await _deleteReplacedFiles(op, oldRow);
          } catch (cleanupError) {
            // The cloud write already succeeded; a storage cleanup problem
            // must not undo anything.
            debugPrint('LocalToCloud: ⚠ File cleanup failed: $cleanupError');
          }
        }
      }
      debugPrint('LocalToCloud: ✓ Synced ${ops.length} op(s) to cloud');

      // 6. Make the local task rows exactly the server's, whatever a pull or
      // realtime event did while the write was in flight.
      _inFlightRows.removeAll(rowKeys);
      await _mirrorFromCloud(ops);

      // 7. Audit log, one entry per op (best effort).
      await _recordAuditLogs(ops, 'success', null);
      Globals.lastSyncedAt = DateTime.now();
    } finally {
      _inFlightRows.removeAll(rowKeys);
      Globals.syncing = false;
    }
  }

  /// The row as Supabase should receive it: [op]'s data with JSON columns
  /// decoded and the local-only keys of a few tables stripped.
  static Map<String, dynamic> _prepareCloudData(SyncOp op) {
    final Map<String, dynamic> cloudData = Map.from(op.data);

    // Convert any epoch millisecond timestamps to ISO 8601 for Supabase
    _convertEpochDatesToIso8601(cloudData);

    // Court reference tables are global and read-only from the app —
    // the client never writes to them. Strip any legacy local-only
    // keys from queued ops / pending approvals so the Supabase insert
    // doesn't hit an unknown column. (`updated_at` IS a real server
    // column now, but legacy queued payloads carry stale client
    // timestamps, so let the server default/trigger own it.)
    if (op.tableName == 'court_complex') {
      cloudData.remove('firm_id');
      cloudData.remove('district_id');
      cloudData.remove('state');
      cloudData.remove('updated_at');
      cloudData.remove('row_deleted');
    }

    if (op.tableName == 'case_type') {
      cloudData.remove('firm_id');
      cloudData.remove('updated_at');
      cloudData.remove('row_deleted');
      if (cloudData['parents_json'] is String) {
        try {
          cloudData['parents_json'] = jsonDecode(cloudData['parents_json']);
        } catch (_) {}
      }
    }

    if (op.tableName == 'notifications' && cloudData['send_to'] is String) {
      try {
        cloudData['send_to'] = jsonDecode(cloudData['send_to']);
      } catch (_) {}
    }

    if (op.tableName == 'recurring_expense_header' &&
        cloudData['recuring_expence_renew_day_of_week'] is String) {
      try {
        cloudData['recuring_expence_renew_day_of_week'] = jsonDecode(
          cloudData['recuring_expence_renew_day_of_week'],
        );
      } catch (_) {}
    }

    if (op.tableName == 'expenses' &&
        cloudData['credit_payment_history'] is String) {
      try {
        cloudData['credit_payment_history'] = jsonDecode(
          cloudData['credit_payment_history'],
        );
      } catch (_) {}
    }

    if (op.tableName == 'receipt_payment' &&
        cloudData['per_invoice_payment'] is String) {
      try {
        cloudData['per_invoice_payment'] = jsonDecode(
          cloudData['per_invoice_payment'],
        );
      } catch (_) {}
    }

    if (op.tableName == 'loan' && cloudData['statement'] is String) {
      try {
        cloudData['statement'] = jsonDecode(cloudData['statement']);
      } catch (_) {}
    }

    if (op.tableName == 'per_emp_salary') {
      for (final key in ['active_salary_breakup', 'salary_breakup_history']) {
        if (cloudData[key] is String) {
          try {
            cloudData[key] = jsonDecode(cloudData[key]);
          } catch (_) {}
        }
      }
    }

    if (op.tableName == 'cases') {
      cloudData.remove('court_complex_id');
      cloudData.remove('district_id');
    }

    return cloudData;
  }

  /// [op]'s data as Supabase must receive it: [_prepareCloudData], then
  /// end-to-end encrypted for an encrypted firm. An update or delete that
  /// sets an encrypted column is encrypted from the row's full local state
  /// ([oldRow] is the row before the write).
  static Future<Map<String, dynamic>> _cloudPayload(
    SyncOp op,
    dynamic oldRow,
  ) async {
    final data = _prepareCloudData(op);
    if (!E2eeSync.encryptWrites || !E2eeFields.isEncrypted(op.tableName)) {
      return data;
    }
    Object? local;
    if (op.type == SyncType.insert) {
      local = const <String, dynamic>{};
    } else if (op.type == SyncType.update) {
      local =
          await _getExistingLocal(op.tableName, op.data['id'] as String) ??
          oldRow;
    } else {
      local = oldRow;
    }
    return E2eeSync.encryptPayload(
      table: op.tableName,
      payload: data,
      localRow: local,
    );
  }

  /// Audit-log rows as Supabase must receive them (encrypted for an
  /// encrypted firm). Null when they cannot be encrypted: they are then not
  /// sent at all rather than sent in plaintext.
  static Future<List<Map<String, dynamic>>?> _cloudLogs(
    List<Map<String, dynamic>> logs,
  ) async {
    if (!E2eeSync.encryptWrites) return logs;
    try {
      return [for (final l in logs) await E2eeSync.encryptLog(l)];
    } catch (e) {
      debugPrint('LocalToCloud: audit logs not sent (encryption): $e');
      return null;
    }
  }

  /// Writes one audit-log row per op (skipping logs/notifications themselves),
  /// locally and in Supabase. Never throws: logging must not affect a save.
  static Future<void> _recordAuditLogs(
    List<SyncOp> ops,
    String status,
    String? error,
  ) async {
    try {
      final firmId = Globals.firmDetails?.id;
      final userId = Globals.userDetails?.id;
      final createdAt = DateTime.now().toUtc().toIso8601String();
      final logs = [
        for (final op in ops)
          if (op.tableName != 'logs' && op.tableName != 'notifications')
            {
              'id': const Uuid().v4(),
              'created_at': createdAt,
              'firm_id': firmId,
              'user_id': userId,
              'action': op.action ?? op.type.name,
              'table_name': op.tableName,
              'row_id': op.data['id'],
              'description':
                  op.description ??
                  '${op.type.name.toUpperCase()} on ${op.tableName}',
              'source': 'local',
              'status': status,
              'error_message': error,
            },
      ];
      if (logs.isEmpty) return;

      for (final log in logs) {
        final companion = _mapToCompanion('logs', log);
        if (companion != null) await _insertLocal('logs', companion);
      }
      final cloudLogs = await _cloudLogs(logs);
      if (cloudLogs != null) await _supa.from('logs').insert(cloudLogs);
    } catch (logEx) {
      debugPrint('LocalToCloud: ⚠ Failed to record audit logs: $logEx');
    }
  }

  /// Undoes one op's local write: an insert is deleted, an update is restored
  /// from [oldRow], and a hard delete is re-inserted from [oldRow].
  static Future<void> _rollbackLocalOp(SyncOp op, dynamic oldRow) async {
    try {
      final id = op.data['id'] as String;
      if (op.type == SyncType.insert) {
        await _deleteLocal(op.tableName, id);
      } else if (oldRow != null) {
        final backup = _mapDataToCompanion(op.tableName, oldRow);
        if (backup == null) return;
        if (op.type == SyncType.update) {
          await _updateLocal(op.tableName, backup);
        } else if (op.type == SyncType.delete) {
          await _insertLocal(op.tableName, backup);
        }
      }
      debugPrint('LocalToCloud: ⟲ Rolled back ${op.tableName} ($id) locally');
    } catch (rollbackError) {
      debugPrint(
        'LocalToCloud Rollback Error for ${op.tableName}: $rollbackError',
      );
    }
  }

  /// Most rows [insertAll] sends to Supabase in one request.
  static const _bulkChunkSize = 500;

  /// Bulk counterpart of [syncData] for imports. Inserts the rows of [ops]
  /// (plain inserts, no files) with one Supabase request per table instead
  /// of one per row, in the order the tables first appear in [ops] — so put
  /// rows that others reference (e.g. clients) before them (cases).
  ///
  /// Rows are saved locally first, as in [syncData]. If any request fails,
  /// the rows already sent are deleted from Supabase again and the local rows
  /// removed, so nothing is left half-imported, and the error is rethrown.
  /// Each row still gets its audit log.
  static Future<void> insertAll(List<SyncOp> ops) async {
    assert(
      ops.every(
        (op) => op.type == SyncType.insert && (op.files?.isEmpty ?? true),
      ),
      'insertAll only handles inserts without files',
    );
    if (ops.isEmpty) return;

    final now = DateTime.now().toUtc().toIso8601String();
    for (final op in ops) {
      if (op.tableName != 'notifications' &&
          op.tableName != 'profiles' &&
          op.tableName != 'logs' &&
          op.tableName != 'last_notification_updated_at') {
        op.data['updated_at'] = now;
      }
      op.data['created_at'] ??= now;
    }

    // 1. Local Drift rows, all or nothing.
    await _db.transaction(() async {
      for (final op in ops) {
        final companion = _mapToCompanion(op.tableName, op.data);
        if (companion != null) await _insertLocal(op.tableName, companion);
      }
    });

    // 2. Supabase, one request per table (per chunk for big tables).
    final sent = <({String table, List<String> ids})>[];
    Globals.syncing = true;
    try {
      final rowsByTable = <String, List<Map<String, dynamic>>>{};
      for (final op in ops) {
        final cloudData = Map<String, dynamic>.from(op.data);
        _convertEpochDatesToIso8601(cloudData);
        if (op.tableName == 'cases') {
          cloudData.remove('court_complex_id');
          cloudData.remove('district_id');
        }
        rowsByTable
            .putIfAbsent(op.tableName, () => [])
            .add(
              await E2eeSync.encryptPayload(
                table: op.tableName,
                payload: cloudData,
                localRow: const <String, dynamic>{},
              ),
            );
      }
      for (final entry in rowsByTable.entries) {
        final rows = entry.value;
        for (var start = 0; start < rows.length; start += _bulkChunkSize) {
          final end = start + _bulkChunkSize < rows.length
              ? start + _bulkChunkSize
              : rows.length;
          final chunk = rows.sublist(start, end);
          await _supa.from(entry.key).insert(chunk);
          sent.add((
            table: entry.key,
            ids: [for (final row in chunk) row['id'] as String],
          ));
        }
      }
    } catch (e) {
      debugPrint('LocalToCloud insertAll cloud error: $e');
      // Newest first, so rows go before the rows they reference.
      for (final batch in sent.reversed) {
        try {
          await _supa.from(batch.table).delete().inFilter('id', batch.ids);
        } catch (rollbackError) {
          debugPrint(
            'LocalToCloud insertAll rollback error (${batch.table}): '
            '$rollbackError',
          );
        }
      }
      for (final op in ops.reversed) {
        try {
          await _deleteLocal(op.tableName, op.data['id'] as String);
        } catch (rollbackError) {
          debugPrint(
            'LocalToCloud insertAll local rollback error: $rollbackError',
          );
        }
      }
      // The firm turned encryption on after this device last synced: the
      // rows went out in plaintext and were refused (nothing was kept).
      // Catch up, so the next try goes out encrypted.
      if (e is PostgrestException &&
          e.message.contains('e2ee_plaintext_rejected') &&
          !E2eeSync.encryptWrites) {
        unawaited(SyncToDriftAndSubscribe.syncAll());
        throw const E2eeTurnedOnException();
      }
      rethrow;
    } finally {
      Globals.syncing = false;
    }
    Globals.lastSyncedAt = DateTime.now();

    // 3. Audit logs, one per row like syncData writes (best effort).
    final logs = [
      for (final op in ops)
        {
          'id': const Uuid().v4(),
          'created_at': now,
          'firm_id': Globals.firmDetails?.id,
          'user_id': Globals.userDetails?.id,
          'action': op.action ?? op.type.name,
          'table_name': op.tableName,
          'row_id': op.data['id'],
          'description':
              op.description ??
              '${op.type.name.toUpperCase()} on ${op.tableName}',
          'source': 'local',
          'status': 'success',
          'error_message': null,
        },
    ];
    try {
      await _db.transaction(() async {
        for (final log in logs) {
          await _insertLocal('logs', _mapToCompanion('logs', log));
        }
      });
      final cloudLogs = await _cloudLogs(logs) ?? const [];
      for (var start = 0; start < cloudLogs.length; start += _bulkChunkSize) {
        final end = start + _bulkChunkSize < cloudLogs.length
            ? start + _bulkChunkSize
            : cloudLogs.length;
        await _supa.from('logs').insert(cloudLogs.sublist(start, end));
      }
    } catch (e) {
      debugPrint(
        'LocalToCloud: ⚠ Failed to record audit logs for insertAll: $e',
      );
    }
  }

  /// Uploads [files] outside a sync op (e.g. an image whose URL is stored
  /// inside a JSON column), with the same compression as op uploads.
  /// Returns fieldName → URL. Throws if any upload fails (nothing is left
  /// behind in that case).
  static Future<Map<String, String>> uploadFiles(
    List<FileUploadInfo> files,
  ) async => (await _uploadFiles(files)).urls;

  /// Uploads files to Supabase Storage and returns a map of field names to URLs
  /// Returns a record of (urls, sizes) maps.
  /// urls: {fieldName: publicUrl}
  /// sizes: {fieldName: sizeInBytes}
  static Future<({Map<String, String> urls, Map<String, double> sizes})>
  _uploadFiles(List<FileUploadInfo> files) async {
    final urls = <String, String>{};
    final sizes = <String, double>{};

    for (final fileInfo in files) {
      try {
        String? publicUrl;
        double? fileSize;
        final extension = fileInfo.fileExtension?.toLowerCase() ?? '';
        final isImage = ['jpg', 'jpeg', 'png'].contains(extension);

        if (fileInfo.file is Uint8List) {
          // Upload bytes directly (both Web and Native)
          Uint8List bytes = fileInfo.file as Uint8List;
          fileSize = bytes.lengthInBytes.toDouble();

          if (isImage) {
            if (kIsWeb) {
              bytes = _compressImageSync({
                'bytes': bytes,
                'extension': extension,
              });
            } else {
              bytes = await compute(_compressImageSync, {
                'bytes': bytes,
                'extension': extension,
              });
            }
          }

          final mimeType = ['jpg', 'jpeg'].contains(extension)
              ? 'image/jpeg'
              : extension == 'png'
              ? 'image/png'
              : extension == 'pdf'
              ? 'application/pdf'
              : 'application/octet-stream';

          publicUrl = await SupabaseStorageService.uploadFile(
            objectKey: fileInfo.storagePath,
            bytes: bytes,
            contentType: mimeType,
          );
        } else if (!kIsWeb && fileInfo.file is File) {
          // Native: Upload file from path
          final file = fileInfo.file as File;
          if (await file.exists()) {
            fileSize = (await file.length()).toDouble();
            Uint8List uploadBytes;
            if (isImage) {
              final bytes = await file.readAsBytes();
              uploadBytes = await compute(_compressImageSync, {
                'bytes': bytes,
                'extension': extension,
              });
            } else {
              uploadBytes = await file.readAsBytes();
            }
            publicUrl = await SupabaseStorageService.uploadFile(
              objectKey: fileInfo.storagePath,
              bytes: uploadBytes,
              contentType: SupabaseStorageService.inferContentType(
                fileInfo.storagePath,
              ),
            );
          }
        }

        if (publicUrl != null) {
          urls[fileInfo.fieldName] = publicUrl;
          if (fileSize != null) {
            sizes[fileInfo.fieldName] = fileSize;
          }
          debugPrint(
            'LocalToCloud: ✓ Uploaded ${fileInfo.fieldName} to ${fileInfo.storagePath}',
          );
        }
      } catch (e) {
        debugPrint('LocalToCloud: Failed to upload ${fileInfo.fieldName}: $e');
        // Don't leave the files of this batch that did upload behind.
        for (final uploaded in urls.values) {
          await _deleteFileFromStorage(uploaded);
        }
        rethrow; // Propagate error to stop the sync
      }
    }

    return (urls: urls, sizes: sizes);
  }

  /// Calculates the total file size from `*_size` fields already present
  /// in a JSON string (e.g., new_data of global_approval).
  static double calculateFileSizeFromJson(String? jsonData) {
    if (jsonData == null || jsonData.isEmpty) return 0;
    try {
      final parsed = jsonDecode(jsonData);
      if (parsed is! Map) return 0;

      double totalSize = 0;
      for (final entry in parsed.entries) {
        if (entry.key.endsWith('_size') && entry.value is num) {
          totalSize += (entry.value as num).toDouble();
        }
      }
      return totalSize;
    } catch (e) {
      debugPrint('LocalToCloud: Could not parse JSON for file size calc: $e');
      return 0;
    }
  }

  static Uint8List _compressImageSync(Map<String, dynamic> params) {
    final Uint8List bytes = params['bytes'];
    final String extension = params['extension'];
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return bytes;

    if (extension == 'png') {
      return Uint8List.fromList(img.encodePng(decoded, level: 6));
    } else {
      return Uint8List.fromList(img.encodeJpg(decoded, quality: 85));
    }
  }

  // --- Mapping Logic ---

  static dynamic _mapToCompanion(String tableName, Map<String, dynamic> data) {
    switch (tableName) {
      case 'firms':
        return FirmsCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          firmName: _v<String?>('firm_name', data),
          email: _v<String?>('email', data),
          phone: _v<String?>('phone', data),
          website: _v<String?>('website', data),
          landmark: _v<String?>('landmark', data),
          city: _v<String?>('city', data),
          pincode: _v<String?>('pincode', data),
          state: _v<String?>('state', data),
          establishmentDate: _v<DateTime?>(
            'establishment_date',
            data,
            parser: _parseDT,
          ),
          gstOrNonGst: _v<bool>(
            'gst_or_non_gst',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          gstNumber: _v<String?>('gst_number', data),
          firmLogo: _v<String?>('firm_logo', data),
          gstRegDate: _v<DateTime?>('gst_reg_date', data, parser: _parseDT),
          pancardNumber: _v<String?>('pancard_number', data),
          ownerId: _v<String?>('owner_id', data),
          usedStorage: _v<double?>(
            'used_storage',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
          allocatedStorage: _v<double?>(
            'allocated_storage',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
          firmLogoSize: _v<double?>(
            'firm_logo_size',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
          subscriptionId: _v<String?>('subscription_id', data),
          paidUptoDate: _v<DateTime?>('paid_upto_date', data, parser: _parseDT),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
        );
      case 'designation':
        return DesignationCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          designationName: _v<String?>('designation_name', data),
          firmId: _v<String?>('firm_id', data),
          reportsToIds: _v<String?>(
            'reports_to',
            data,
            parser: idListToDrift,
          ),
          showToAll: _v<bool>(
            'show_to_all',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
        );
      case 'users':
        return AppUsersCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          email: _v<String?>('email', data),
          name: _v<String?>('name', data),
          isUser: _v<bool?>('user', data),
          admin: _v<bool?>('admin', data),
          designationId: _v<String?>('designation_id', data),
          dob: _v<DateTime?>('dob', data, parser: _parseDT),
          landmark: _v<String?>('landmark', data),
          city: _v<String?>('city', data),
          state: _v<String?>('state', data),
          pincode: _v<String?>('pincode', data),
          enrolementNumber: _v<String?>('enrolement_number', data),
          enrolementFilePath: _v<String?>('enrolement_file_path', data),
          enrolementFilePathSize: _v<double?>(
            'enrolement_file_path_size',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
          adharNumber: _v<String?>('adhar_number', data),
          adharFilePath: _v<String?>('adhar_file_path', data),
          adharFilePathSize: _v<double?>(
            'adhar_file_path_size',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
          phoneNumber: _v<String?>('phone_number', data),
          emargencyPhoneNumber: _v<String?>('emargency_phone_number', data),
          emargencyRelation: _v<String?>('emargency_relation', data),
          gender: _v<String?>('gender', data),
          employeeId: _v<String?>('employee_id', data),
          hasEnrolementNo: _v<bool>(
            'has_enrolement_no',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          firmId: _v<String?>('firm_id', data),
          terminated: _v<bool>(
            'terminated',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          managerIds: _v<String?>(
            'assigned_to',
            data,
            parser: idListToDrift,
          ),
          adminAdvocate: _v<bool>(
            'admin_advocate',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          userImage: _v<String?>('user_image', data),
          userImageSize: _v<double?>(
            'user_image_size',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
          joiningDate: _v<DateTime?>('joining_date', data, parser: _parseDT),
          terminatedAt: _v<DateTime?>('terminated_at', data, parser: _parseDT),
          lastWorkingDate: _v<DateTime?>(
            'last_working_date',
            data,
            parser: _parseDT,
          ),
          userId: _v<String?>('user_id', data),
          firmCreated: _v<bool>(
            'firm_created',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          userDetailsCreated: _v<bool>(
            'user_details_created',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          emailVerifiedForEmp: _v<bool>(
            'email_verified_for_emp',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          employeeFirstLogin: _v<bool>(
            'employee_first_login',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          pin: _v<int?>('pin', data),
          screenTimeout: _v<int?>('screen_timeout', data),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
        );
      case 'district':
        return DistrictsCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          districtName: _v<String?>('district_name', data),
          state: _v<String?>('state', data),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
        );
      case 'time_slot':
        // time_slot table has been removed
        throw UnsupportedError('time_slot table has been removed');
      case 'notifications':
        return AppNotificationsCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          title: _v<String?>('title', data),
          body: _v<String?>('text', data),
          routePage: _v<String?>('route_page', data),
          withSound: _v<bool>(
            'with_sound',
            data,
            parser: (v) => v as bool? ?? true,
          ),
          imageUrl: _v<String?>('image_url', data),
          sendTo: _v<String?>(
            'send_to',
            data,
            parser: (v) => _parsePermArray(v),
          ),
        );
      case 'cases':
        return CasesCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          state: _v<String?>('state', data),
          district: _v<String?>('district', data),
          districtId: _v<String?>('district_id', data),
          court: _v<String?>('court', data),
          highCourt: _v<String?>('high_court', data),
          bench: _v<String?>('bench', data),
          tribunal: _v<String?>('tribunal', data),
          subBench: _v<String?>('sub_bench', data),
          tribunalLocation: _v<String?>('tribunal_location', data),
          courtComplex: _v<String?>('court_complex', data),
          courtComplexId: _v<String?>('court_complex_id', data),
          caseFillingDate: _v<DateTime?>(
            'case_filling_date',
            data,
            parser: _parseDT,
          ),
          caseNumber: _v<String?>('case_number', data),
          caseType: _v<String?>('case_type', data),
          cnrNumber: _v<String?>('cnr_number', data),
          courtProceeding: _v<String?>('court_proceeding', data),
          caseStatus: _v<String?>('case_status', data),
          decisionDate: _v<DateTime?>('decision_date', data, parser: _parseDT),
          verdict: _v<String?>('verdict', data),
          firmId: _v<String?>('firm_id', data),
          applicantAdvocateId: _v<String?>('applicant_advocate_id', data),
          applicantAdvocateName: _v<String?>('applicant_advocate_name', data),
          respondentAdvocateId: _v<String?>('respondent_advocate_id', data),
          respondentAdvocateName: _v<String?>('respondent_advocate_name', data),
          applicantAdvocateLogs: _v<String?>(
            'applicant_advocate_logs',
            data,
            parser: _parsePermArray,
          ),
          respondentAdvocateLogs: _v<String?>(
            'respondent_advocate_logs',
            data,
            parser: _parsePermArray,
          ),
          courtNumber: _v<String?>('court_number', data),
          judge: _v<String?>('judge', data),
          caseFillingType: _v<String?>('case_filling_type', data),
          finalOrderJudgementFile: _v<String?>(
            'final_order_judgement_file',
            data,
          ),
          finalOrderJudgementFileSize: _v<double?>(
            'final_order_judgement_file_size',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
          diaryNo: _v<String?>('diary_no', data),
          applicantClientId: _v<String?>('applicant_client_id', data),
          respondentClientId: _v<String?>('respondent_client_id', data),
          applicantName: _v<String?>('applicant_name', data),
          respondentName: _v<String?>('respondent_name', data),
          applicantAddress: _v<String?>('applicant_address', data),
          respondentAddress: _v<String?>('respondent_address', data),
          applicantContactNumber: _v<String?>('applicant_contact_number', data),
          respondentContactNumber: _v<String?>(
            'respondent_contact_number',
            data,
          ),
          policeStation: _v<String?>('police_station', data),
          investigationOfficer: _v<String?>('investigation_officer', data),
          underSection: _v<String?>('under_section', data),
          firNumber: _v<String?>('fir_number', data),
          investigationOfficerContactNumber: _v<String?>(
            'investigation_officer_contact_number',
            data,
          ),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
        );
      case 'hearing_date':
        return HearingDatesCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          date: _v<DateTime?>('date', data, parser: _parseDT),
          caseId: _v<String?>('case_id', data),
          firmId: _v<String?>('firm_id', data),
          summary: _v<String?>('summary', data),
          assignedTo: _v<String?>('assigned_to', data),
          hearingMode: _v<String?>('hearing_mode', data),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
        );
      case 'tasks':
        return AppTasksCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          caseId: _v<String?>('case_id', data),
          firmId: _v<String?>('firm_id', data),
          taskType: _v<String?>('task_type', data),
          pending: _v<bool>(
            'pending',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          taskDetails: _v<String?>('task_details', data),
          taskCreatedBy: _v<String?>('task_created_by', data),
          taskPriority: _v<String?>('task_priority', data),
          dueDate: _v<DateTime?>('due_date', data, parser: _parseDT),
        );
      case 'assigned_task':
        return AssignedTasksCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          actualSubmittedDate: _v<DateTime?>(
            'actual_submitted_date',
            data,
            parser: _parseDT,
          ),
          firmId: _v<String?>('firm_id', data),
          expectedSubmissionDate: _v<DateTime?>(
            'expected_submission_date',
            data,
            parser: _parseDT,
          ),
          redoReason: _v<String?>('redo_reason', data),
          pending: _v<bool>(
            'pending',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          redo: _v<bool>('redo', data, parser: (v) => v as bool? ?? false),
          submitted: _v<bool>(
            'submitted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          assignedTo: _v<String?>('assigned_to', data),
          taskId: _v<String?>('task_id', data),
          submissionMessage: _v<String?>('submission_message', data),
          // The activity log is a JSON text column locally; callers pass it
          // as an encoded String (or a decoded List from a pull).
          logs: _v<String?>(
            'logs',
            data,
            parser: (v) => v == null ? null : (v is String ? v : jsonEncode(v)),
          ),
        );
      case 'appointments':
        return AppointmentsCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          firmId: _v<String?>('firm_id', data),
          customerName: _v<String?>('customer_name', data),
          appointmentDate: _v<DateTime?>(
            'appointment_date',
            data,
            parser: _parseDT,
          ),
          customerPhoneNumber: _v<String?>('customer_phone_number', data),
          customerEmail: _v<String?>('customer_email', data),
          customerType: _v<String?>('customer_type', data),
          message: _v<String?>('message', data),
          createdBy: _v<String?>('created_by', data),
          clientId: _v<String?>('client_id', data),
          fromTime: _v<DateTime?>('from_time', data, parser: _parseDT),
          toTime: _v<DateTime?>('to_time', data, parser: _parseDT),
          resheduled: _v<bool>(
            'resheduled',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          appointmentFor: _v<String?>('appointment_for', data),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
        );
      case 'profiles':
        return ProfilesCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          userId: _v<String?>('user_id', data),
          fcmToken: _v<String?>('fcm_token', data),
          platform: _v<String?>('platform', data),
          deviceCode: _v<String?>('device_code', data),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
        );
      case 'last_notification_updated_at':
        return LastNotificationUpdatedAtsCompanion(
          id: _v<String>('id', data),
          lastUpdatedAt: _v<DateTime>(
            'last_updated_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
        );
      case 'clients':
        return ClientsCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          name: _v<String?>('name', data),
          contactNumber1: _v<String?>('contact_number1', data),
          contactNumber2: _v<String?>('contact_number2', data),
          email: _v<String?>('email', data),
          address: _v<String?>('address', data),
          state: _v<String?>('state', data),
          pincode: _v<String?>('pincode', data),
          firmId: _v<String?>('firm_id', data),
          fathersName: _v<String?>('fathers_name', data),
          spouseName: _v<String?>('spouse_name', data),
          org: _v<bool>('org', data, parser: (v) => v as bool? ?? false),
          contactPersonNameForOrg: _v<String?>(
            'contact_person_name_for_org',
            data,
          ),
          contactPersonDesignationForOrg: _v<String?>(
            'contact_person_designation_for_org',
            data,
          ),
          clientSource: _v<String?>('client_source', data),
          refFirmName: _v<String?>('ref_firm_name', data),
          firmContactNumber: _v<String?>('firm_contact_number', data),
          refFirmContactPersonName: _v<String?>(
            'ref_firm_contact_person_name',
            data,
          ),
          refFirmAddress: _v<String?>('ref_firm_address', data),
          balance: _v<String?>('balance', data),
          refFirmEmail: _v<String?>('ref_firm_email', data),
          gstNumber: _v<String?>('gst_number', data),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
        );
      case 'services':
        return ServicesCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          firmId: _v<String?>('firm_id', data),
          serviceName: _v<String?>('service_name', data),
          amount: _v<double?>(
            'amount',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
          gst: _v<int?>(
            'gst',
            data,
            parser: (v) => v != null ? (v as num).toInt() : 0,
          ),
        );
      case 'recurring_expense_header':
        return RecurringExpenseHeadersCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          firmId: _v<String?>('firm_id', data),
          recuringName: _v<String?>('recuring_name', data),
          recuringExpenceRenewDayOfMonth: _v<int?>(
            'recuring_expence_renew_day_of_month',
            data,
          ),
          recuringExpenceStopDate: _v<DateTime?>(
            'recuring_expence_stop_date',
            data,
            parser: _parseDT,
          ),
          recuringExpenceDetails: _v<String?>('recuring_expence_details', data),
          recuringAmount: _v<double?>(
            'recuring_amount',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
          fileUploadUrl: _v<String?>('file_upload_url', data),
          fileUploadUrlSize: _v<double?>(
            'file_upload_url_size',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
          recurringType: _v<String?>('recurring_type', data),
          recuringExpenceRenewDayOfWeek: _v<String?>(
            'recuring_expence_renew_day_of_week',
            data,
            parser: _parsePermArray,
          ),
          transactionType: _v<String?>('transaction_type', data),
          upiApp: _v<String?>('upi_app', data),
        );
      case 'expenses':
        return ExpensesCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          firmId: _v<String?>('firm_id', data),
          expenceDetails: _v<String?>('expence_details', data),
          expenceAmount: _v<double?>(
            'expence_amount',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
          expenceNumber: _v<String?>('expence_number', data),
          date: _v<DateTime?>('date', data, parser: _parseDT),
          purchaseType: _v<String?>('purchase_type', data),
          recurringExpenseHeaderId: _v<String?>(
            'recurring_expense_header_id',
            data,
          ),
          paymentAmount: _v<double?>(
            'payment_amount',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
          transactionType: _v<String?>('transaction_type', data),
          transactionId: _v<String?>('transaction_id', data),
          upiApp: _v<String?>('upi_app', data),
          expenceFileUrl: _v<String?>('expence_file_url', data),
          expenceFileUrlSize: _v<double?>(
            'expence_file_url_size',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
          creditPaymentHistory: _v<String?>(
            'credit_payment_history',
            data,
            parser: (v) => v != null ? (v is String ? v : jsonEncode(v)) : null,
          ),
        );
      case 'invoice':
        return InvoicesCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          invoiceNumber: _v<String?>('invoice_number', data),
          invoiceDate: _v<DateTime?>(
            'invoice_date',
            data,
            parser: _parseDateOnly,
          ),
          clientId: _v<String?>('client_id', data),
          items: _v<String?>(
            'items',
            data,
            parser: (v) => v != null ? (v is String ? v : jsonEncode(v)) : null,
          ),
          grandTotal: _v<double?>(
            'grand_total',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
          tdsPercentage: _v<int?>('tds_percentage', data),
          receiptAmount: _v<double?>(
            'receipt_amount',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
          firmId: _v<String?>('firm_id', data),
          saleType: _v<String?>('sale_type', data),
          bankDetails: _v<String?>('bank_details', data),
          showPanNumber: _v<bool?>(
            'show_pan_number',
            data,
            parser: (v) => v as bool?,
          ),
          fileNumber: _v<String?>('file_number', data),
          sourcingPersonName: _v<String?>('sourcing_person_name', data),
          loanAccountNumber: _v<String?>('loan_account_number', data),
          customerPhoneNumber: _v<String?>('customer_phone_number', data),
          sourcingPersonPhoneNumber: _v<String?>(
            'sourcing_person_phone_number',
            data,
          ),
          subject: _v<String?>('subject', data),
          caseId: _v<String?>('case_id', data),
          referenceDetails: _v<String?>('reference_details', data),
        );
      case 'invoice_templates':
        return InvoiceTemplatesCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          firmId: _v<String?>('firm_id', data),
          templateType: _v<String?>('template_type', data),
          color: _v<String?>('color', data),
          font: _v<String?>('font', data),
          showFirmLogo: _v<bool?>(
            'show_firm_logo',
            data,
            parser: (v) => v as bool?,
          ),
          logoSource: _v<String?>('logo_source', data),
          customLogoUrl: _v<String?>('custom_logo_url', data),
          firmNameSource: _v<String?>('firm_name_source', data),
          customFirmName: _v<String?>('custom_firm_name', data),
          firmAddressSource: _v<String?>('firm_address_source', data),
          customFirmAddress: _v<String?>('custom_firm_address', data),
          firmEmailSource: _v<String?>('firm_email_source', data),
          customFirmEmail: _v<String?>('custom_firm_email', data),
          firmPhoneNumberSource: _v<String?>('firm_phone_number_source', data),
          customFirmPhoneNumber: _v<String?>('custom_firm_phone_number', data),
          showTermsAndCondition: _v<bool?>(
            'show_terms_and_condition',
            data,
            parser: (v) => v as bool?,
          ),
          termsAndConditionData: _v<String?>('terms_and_condition_data', data),
          showBankDetails: _v<bool?>(
            'show_bank_details',
            data,
            parser: (v) => v as bool?,
          ),
          bankName: _v<String?>('bank_name', data),
          accountHolderName: _v<String?>('account_holder_name', data),
          accountNumber: _v<String?>('account_number', data),
          ifscCode: _v<String?>('ifsc_code', data),
          upiId: _v<String?>('upi_id', data),
          showSignatureArea: _v<bool?>(
            'show_signature_area',
            data,
            parser: (v) => v as bool?,
          ),
          signatoryTitel: _v<String?>('signatory_titel', data),
          showImageSignature: _v<bool?>(
            'show_image_signature',
            data,
            parser: (v) => v as bool?,
          ),
          signatureUrl: _v<String?>('signature_url', data),
        );
      case 'invoice_settings':
        return InvoiceSettingsCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          firmId: _v<String?>('firm_id', data),
          templateType: _v<String?>('template_type', data),
          color: _v<String?>('color', data),
          font: _v<String?>('font', data),
          showFirmLogo: _v<bool?>(
            'show_firm_logo',
            data,
            parser: (v) => v as bool?,
          ),
          logoSource: _v<String?>('logo_source', data),
          customLogoUrl: _v<String?>('custom_logo_url', data),
          firmNameSource: _v<String?>('firm_name_source', data),
          customFirmName: _v<String?>('custom_firm_name', data),
          firmAddressSource: _v<String?>('firm_address_source', data),
          customFirmAddress: _v<String?>('custom_firm_address', data),
          firmEmailSource: _v<String?>('firm_email_source', data),
          customFirmEmail: _v<String?>('custom_firm_email', data),
          firmPhoneNumberSource: _v<String?>('firm_phone_number_source', data),
          customFirmPhoneNumber: _v<String?>('custom_firm_phone_number', data),
          showTermsAndCondition: _v<bool?>(
            'show_terms_and_condition',
            data,
            parser: (v) => v as bool?,
          ),
          termsAndConditionData: _v<String?>('terms_and_condition_data', data),
          showBankDetails: _v<bool?>(
            'show_bank_details',
            data,
            parser: (v) => v as bool?,
          ),
          bankName: _v<String?>('bank_name', data),
          accountHolderName: _v<String?>('account_holder_name', data),
          accountNumber: _v<String?>('account_number', data),
          ifscCode: _v<String?>('ifsc_code', data),
          upiId: _v<String?>('upi_id', data),
          showSignatureArea: _v<bool?>(
            'show_signature_area',
            data,
            parser: (v) => v as bool?,
          ),
          signatoryTitel: _v<String?>('signatory_titel', data),
          showImageSignature: _v<bool?>(
            'show_image_signature',
            data,
            parser: (v) => v as bool?,
          ),
          signatureUrl: _v<String?>('signature_url', data),
          showAdvokAdd: _v<bool?>(
            'show_advok_add',
            data,
            parser: (v) => v as bool?,
          ),
          gstNumber: _v<String?>('gst_number', data),
          panNumber: _v<String?>('pan_number', data),
          showPanNumber: _v<bool?>(
            'show_pan_number',
            data,
            parser: (v) => v as bool?,
          ),
          gstNumberSource: _v<String?>('gst_number_source', data),
          panNoSource: _v<String?>('pan_no_source', data),
          showQtyColumn: _v<bool?>(
            'show_qty_column',
            data,
            parser: (v) => v as bool?,
          ),
          showDiscountColumn: _v<bool?>(
            'show_discount_column',
            data,
            parser: (v) => v as bool?,
          ),
          showPaymentQr: _v<bool?>(
            'show_payment_qr',
            data,
            parser: (v) => v as bool?,
          ),
          paymentQrUrl: _v<String?>('payment_qr_url', data),
          showPaymentUpi: _v<bool?>(
            'show_payment_upi',
            data,
            parser: (v) => v as bool?,
          ),
          logoSizePercent: _v<int?>(
            'logo_size_percent',
            data,
            parser: (v) => (v as num?)?.toInt(),
          ),
          signatureSizePercent: _v<int?>(
            'signature_size_percent',
            data,
            parser: (v) => (v as num?)?.toInt(),
          ),
          paymentQrSizePercent: _v<int?>(
            'payment_qr_size_percent',
            data,
            parser: (v) => (v as num?)?.toInt(),
          ),
          askPanOnInvoice: _v<bool?>(
            'ask_pan_on_invoice',
            data,
            parser: (v) => v as bool?,
          ),
          bankAccounts: _v<String?>('bank_accounts', data),
          selectBankOnInvoice: _v<bool?>(
            'select_bank_on_invoice',
            data,
            parser: (v) => v as bool?,
          ),
          invoiceNumberPrefix: _v<String?>('invoice_number_prefix', data),
          invoiceNumberSeparator: _v<String?>('invoice_number_separator', data),
          invoiceNumberShowFy: _v<bool?>(
            'invoice_number_show_fy',
            data,
            parser: (v) => v as bool?,
          ),
          invoiceNumberFyFormat: _v<String?>('invoice_number_fy_format', data),
          showReferenceDetails: _v<bool?>(
            'show_reference_details',
            data,
            parser: (v) => v as bool?,
          ),
          referenceDetailFields: _v<String?>('reference_detail_fields', data),
        );
      case 'permissions':
        return PermissionsCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          firmId: _v<String?>('firm_id', data),
          dsgId: _v<String?>('dsg_id', data),
          empId: _v<String?>('emp_id', data),
          // tab_id removed — arrays carry the tab IDs.
          managesApproval: _v<String>(
            'manages_approval',
            data,
            parser: (v) => _parsePermArray(v),
          ),
          canView: _v<String>(
            'can_view',
            data,
            parser: (v) => _parsePermArray(v),
          ),
          canViewAll: _v<String>(
            'can_view_all',
            data,
            parser: (v) => _parsePermArray(v),
          ),
          canCreate: _v<String>(
            'can_create',
            data,
            parser: (v) => _parsePermArray(v),
          ),
          createNeedsApproval: _v<String>(
            'create_needs_approval',
            data,
            parser: (v) => _parsePermArray(v),
          ),
          canUpdate: _v<String>(
            'can_update',
            data,
            parser: (v) => _parsePermArray(v),
          ),
          updateNeedsApproval: _v<String>(
            'update_needs_approval',
            data,
            parser: (v) => _parsePermArray(v),
          ),
          canDelete: _v<String>(
            'can_delete',
            data,
            parser: (v) => _parsePermArray(v),
          ),
          deleteNeedsApproval: _v<String>(
            'delete_needs_approval',
            data,
            parser: (v) => _parsePermArray(v),
          ),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
        );
      case 'global_approval':
        return GlobalApprovalsCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          description: _v<String?>('description', data),
          approvalType: _v<String?>('approval_type', data),
          status: _v<String?>('status', data),
          approvedBy: _v<String?>('approved_by', data),
          approvedDate: _v<DateTime?>('approved_date', data, parser: _parseDT),
          actionBy: _v<String?>('action_by', data),
          deniedBy: _v<String?>('denied_by', data),
          deniedDate: _v<DateTime?>('denied_date', data, parser: _parseDT),
          deniedReason: _v<String?>('denied_reason', data),
          firmId: _v<String?>('firm_id', data),
          relatedTableName: _v<String?>('table_name', data),
          newData: _v<String?>('new_data', data),
          oldData: _v<String?>('old_data', data),
          updateOrDeleteRowId: _v<String?>('update_or_delete_row_id', data),
          totalFileUploadedSize: _v<double?>(
            'total_file_uploaded_size',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
        );
      case 'logs':
        return LogsCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          firmId: _v<String?>('firm_id', data),
          userId: _v<String?>('user_id', data),
          action: _v<String?>('action', data),
          affectedTable: _v<String?>('table_name', data),
          rowId: _v<String?>('row_id', data),
          description: _v<String?>('description', data),
          source: _v<String?>('source', data),
          status: _v<String?>('status', data),
          errorMessage: _v<String?>('error_message', data),
        );
      case 'appointment_access':
        return AppointmentAccessCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          ownerId: _v<String?>('owner_id', data),
          accessGivenTo: _v<String?>('access_given_to', data),
          create: _v<bool>('create', data, parser: (v) => v as bool? ?? false),
          update: _v<bool>('update', data, parser: (v) => v as bool? ?? false),
          delete: _v<bool>('delete', data, parser: (v) => v as bool? ?? false),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
        );
      case 'receipt_payment':
        return ReceiptPaymentCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          firmId: _v<String?>('firm_id', data),
          paymentDate: _v<DateTime?>('payment_date', data, parser: _parseDT),
          transactionType: _v<String?>('transaction_type', data),
          summary: _v<String?>('summary', data),
          paymentAmount: _v<double?>(
            'payment_amount',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
          paymentNumber: _v<String?>('payment_number', data),
          clientId: _v<String?>('client_id', data),
          perInvoicePayment: _v<String?>(
            'per_invoice_payment',
            data,
            parser: (v) => v != null ? (v is String ? v : jsonEncode(v)) : null,
          ),
        );
      case 'file_manager':
        return FileManagerCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          folderOrFile: _v<String?>('folder_or_file', data),
          folderName: _v<String?>('folder_name', data),
          fileName: _v<String?>('file_name', data),
          fileType: _v<String?>('file_type', data),
          folderId: _v<String?>('folder_id', data),
          fileSize: _v<double?>(
            'file_size',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
          fileUrl: _v<String?>('file_url', data),
          trash: _v<bool>('trash', data, parser: (v) => v as bool? ?? false),
          firmId: _v<String?>('firm_id', data),
          permission: _v<String?>(
            'permission',
            data,
            parser: (v) => v != null ? (v is String ? v : jsonEncode(v)) : null,
          ),
        );
      case 'attendance':
        return AttendanceCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          employeeId: _v<String?>('employee_id', data),
          firmId: _v<String?>('firm_id', data),
          date: _v<DateTime?>('date', data, parser: _parseDateOnly),
          checkInLongitude: _v<double?>(
            'check_in_longitude',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
          checkInLatitude: _v<double?>(
            'check_in_latitude',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
          checkInLocationAddress: _v<String?>(
            'check_in_location_address',
            data,
          ),
          message: _v<String?>('message', data),
          startsAt: _v<DateTime?>('starts_at', data, parser: _parseDT),
          endsAt: _v<DateTime?>('ends_at', data, parser: _parseDT),
          checkInQrOrCodeOrNone: _v<String>(
            'check_in_qr_or_code_or_none',
            data,
            parser: (v) => v as String? ?? 'none',
          ),
          officeOrField: _v<String?>('office_or_field', data),
          checkinDistanceFromOffice: _v<double?>(
            'checkin_distance_from_office',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
          checkoutDistanceFromOffice: _v<double?>(
            'checkout_distance_from_office',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
          checkOutLongitude: _v<double?>(
            'check_out_longitude',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
          checkOutLatitude: _v<double?>(
            'check_out_latitude',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
          checkOutLocationAddress: _v<String?>(
            'check_out_location_address',
            data,
          ),
          checkOutQrOrCodeOrNone: _v<String?>(
            'check_out_qr_or_code_or_none',
            data,
          ),
          markedById: _v<String?>('marked_by_id', data),
        );
      case 'leaves':
        return LeavesCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          leaveDetails: _v<String?>('leave_details', data),
          appliedById: _v<String?>('applied_by_id', data),
          status: _v<String?>('status', data),
          leaveTypeId: _v<String?>('leave_type_id', data),
          leavePackageId: _v<String?>('leave_package_id', data),
          numberOfDays: _v<double?>(
            'number_of_days',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
          fromDate: _v<DateTime?>('from_date', data, parser: _parseDT),
          uptoDate: _v<DateTime?>('upto_date', data, parser: _parseDT),
          approvedOrDeniedById: _v<String?>('approved_or_denied_by_id', data),
          deniedReason: _v<String?>('denied_reason', data),
          firmId: _v<String?>('firm_id', data),
        );
      case 'loan':
        return LoansCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          firmId: _v<String?>('firm_id', data),
          employeeId: _v<String?>('employee_id', data),
          loanTitle: _v<String?>('loan_title', data),
          loanAmount: _v<double?>(
            'loan_amount',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
          balanceAmount: _v<double?>(
            'balance_amount',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
          emiAmount: _v<double?>(
            'emi_amount',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
          tenureMonths: _v<int?>('tenure_months', data),
          status: _v<String>(
            'status',
            data,
            parser: (v) => v as String? ?? 'Pending',
          ),
          reason: _v<String?>('reason', data),
          emiStartMonthYear: _v<String?>('emi_start_month_year', data),
          emiEndMonthYear: _v<String?>('emi_end_month_year', data),
          settledOn: _v<String?>('settled_on', data),
          approvedOrDeniedById: _v<String?>('approved_or_denied_by_id', data),
          approvedOrDeniedDate: _v<DateTime?>(
            'approved_or_denied_date',
            data,
            parser: _parseDT,
          ),
          deniedReason: _v<String?>('denied_reason', data),
          statement: _v<String?>(
            'statement',
            data,
            parser: (v) => v != null ? (v is String ? v : jsonEncode(v)) : null,
          ),
        );
      case 'leave_type':
        return LeaveTypesCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          firmId: _v<String?>('firm_id', data),
          leaveName: _v<String?>('leave_name', data),
        );
      case 'leave_package':
        return LeavePackagesCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          firmId: _v<String?>('firm_id', data),
          leaveTypeId: _v<String?>('leave_type_id', data),
          // leaveTypeId is now a uuid FK — stored as text in Drift, no parser needed
          fyYear: _v<String?>('fy_year', data),
          numberOfDays: _v<double?>(
            'number_of_days',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
          monthlyCap: _v<bool>(
            'monthly_cap',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          maxMonthlyCap: _v<String?>('max_monthly_cap', data),
          assignedToAll: _v<bool>(
            'assigned_to_all',
            data,
            parser: (v) => v as bool? ?? true,
          ),
          customAssignedTo: _v<String>(
            'custom_assigned_to',
            data,
            parser: (v) => _parsePermArray(v),
          ),
          deductMoney: _v<bool>(
            'deduct_money',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          amountDeductionType: _v<String?>('amount_deduction_type', data),
          customDeductionAmount: _v<double?>(
            'custom_deduction_amount',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
          unusedLeaveType: _v<String?>('unused_leave_type', data),
          carryForwardYears: _v<int?>(
            'carry_forward_years',
            data,
            parser: (v) => v != null ? (v as num).toInt() : null,
          ),
          allowPastDate: _v<bool>(
            'allow_past_date',
            data,
            parser: (v) => v as bool? ?? false,
          ),
        );
      case 'holiday_list':
        return HolidayListsCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          firmId: _v<String?>('firm_id', data),
          holidayDate: _v<DateTime?>(
            'holiday_date',
            data,
            parser: _parseDateOnly,
          ),
          holidayDetails: _v<String?>('holiday_details', data),
        );
      case 'gst':
        return GstCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          firmId: _v<String?>('firm_id', data),
          applyToAll: _v<bool?>(
            'apply_to_all',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          gstPercentage: _v<int?>(
            'gst_percentage',
            data,
            parser: (v) => v != null ? (v as num).toInt() : null,
          ),
          hsnCode: _v<String?>('hsn_code', data),
        );
      case 'per_emp_salary':
        return PerEmpSalaryCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          firmId: _v<String?>('firm_id', data),
          employeeId: _v<String?>('employee_id', data),
          activeSalaryBreakup: _v<String?>(
            'active_salary_breakup',
            data,
            parser: (v) => v != null ? (v is String ? v : jsonEncode(v)) : null,
          ),
          totalSalary: _v<double?>(
            'total_salary',
            data,
            parser: (v) => v != null ? (v as num).toDouble() : null,
          ),
          payoutType: _v<String?>('payout_type', data),
          salaryBreakupHistory: _v<String?>(
            'salary_breakup_history',
            data,
            parser: (v) => v != null ? (v is String ? v : jsonEncode(v)) : null,
          ),
        );
      case 'emp_bank_details':
        return EmpBankDetailsCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          firmId: _v<String?>('firm_id', data),
          employeeId: _v<String?>('employee_id', data),
          bankName: _v<String?>('bank_name', data),
          ifscCode: _v<String?>('ifsc_code', data),
          accountNumber: _v<String?>('account_number', data),
        );
      case 'per_employee_pf_config':
        return PerEmployeePfConfigsCompanion(
          id: _v<String>('id', data),
          createdAt: _v<DateTime>(
            'created_at',
            data,
            parser: (v) => _parseDT(v) ?? DateTime.now(),
          ),
          updatedAt: _v<DateTime?>('updated_at', data, parser: _parseDT),
          rowDeleted: _v<bool>(
            'row_deleted',
            data,
            parser: (v) => v as bool? ?? false,
          ),
          firmId: _v<String?>('firm_id', data),
          employeeId: _v<String?>('employee_id', data),
          uanNumber: _v<String?>('uan_number', data),
          pfMemberId: _v<String?>('pf_member_id', data),
          pfJoiningDate: _v<DateTime?>(
            'pf_joining_date',
            data,
            parser: _parseDT,
          ),
          activePf: _v<String?>(
            'active_pf',
            data,
            parser: (v) => v != null ? (v is String ? v : jsonEncode(v)) : null,
          ),
          pfHistory: _v<String?>(
            'pf_history',
            data,
            parser: (v) => v != null ? (v is String ? v : jsonEncode(v)) : null,
          ),
        );
      default:
        return null;
    }
  }

  static dynamic _mapDataToCompanion(String tableName, dynamic row) {
    // Map strongly-typed Data classes back to Companions for rollback updates
    switch (tableName) {
      case 'firms':
        final d = row as Firm;
        return FirmsCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          firmName: Value(d.firmName),
          email: Value(d.email),
          phone: Value(d.phone),
          website: Value(d.website),
          landmark: Value(d.landmark),
          city: Value(d.city),
          pincode: Value(d.pincode),
          state: Value(d.state),
          establishmentDate: Value(d.establishmentDate),
          gstOrNonGst: Value(d.gstOrNonGst),
          gstNumber: Value(d.gstNumber),
          firmLogo: Value(d.firmLogo),
          gstRegDate: Value(d.gstRegDate),
          pancardNumber: Value(d.pancardNumber),
          ownerId: Value(d.ownerId),
          usedStorage: Value(d.usedStorage),
          allocatedStorage: Value(d.allocatedStorage),
          firmLogoSize: Value(d.firmLogoSize),
          subscriptionId: Value(d.subscriptionId),
          paidUptoDate: Value(d.paidUptoDate),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
        );
      case 'designation':
        final d = row as DesignationData;
        return DesignationCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          designationName: Value(d.designationName),
          firmId: Value(d.firmId),
          reportsToIds: Value(d.reportsToIds),
          showToAll: Value(d.showToAll),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
        );
      case 'users':
        final d = row as AppUser;
        return AppUsersCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          email: Value(d.email),
          name: Value(d.name),
          isUser: Value(d.isUser),
          admin: Value(d.admin),
          designationId: Value(d.designationId),
          dob: Value(d.dob),
          landmark: Value(d.landmark),
          city: Value(d.city),
          state: Value(d.state),
          pincode: Value(d.pincode),
          enrolementNumber: Value(d.enrolementNumber),
          enrolementFilePath: Value(d.enrolementFilePath),
          adharNumber: Value(d.adharNumber),
          adharFilePath: Value(d.adharFilePath),
          phoneNumber: Value(d.phoneNumber),
          emargencyPhoneNumber: Value(d.emargencyPhoneNumber),
          emargencyRelation: Value(d.emargencyRelation),
          gender: Value(d.gender),
          employeeId: Value(d.employeeId),
          hasEnrolementNo: Value(d.hasEnrolementNo),
          firmId: Value(d.firmId),
          terminated: Value(d.terminated),
          managerIds: Value(d.managerIds),
          adminAdvocate: Value(d.adminAdvocate),
          userImage: Value(d.userImage),
          joiningDate: Value(d.joiningDate),
          terminatedAt: Value(d.terminatedAt),
          lastWorkingDate: Value(d.lastWorkingDate),
          userId: Value(d.userId),
          firmCreated: Value(d.firmCreated),
          userDetailsCreated: Value(d.userDetailsCreated),
          emailVerifiedForEmp: Value(d.emailVerifiedForEmp),
          employeeFirstLogin: Value(d.employeeFirstLogin),
          pin: Value(d.pin),
          screenTimeout: Value(d.screenTimeout),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
        );
      case 'district':
        final d = row as District;
        return DistrictsCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          districtName: Value(d.districtName),
          state: Value(d.state),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
        );
      case 'time_slot':
        // time_slot table has been removed
        throw UnsupportedError('time_slot table has been removed');
      case 'notifications':
        final d = row as AppNotification;
        return AppNotificationsCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          title: Value(d.title),
          body: Value(d.body),
          routePage: Value(d.routePage),
          withSound: Value(d.withSound),
          imageUrl: Value(d.imageUrl),
          sendTo: Value(d.sendTo),
        );
      case 'cases':
        final d = row as Case;
        return CasesCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          state: Value(d.state),
          districtId: Value(d.districtId),
          caseFillingDate: Value(d.caseFillingDate),
          courtComplexId: Value(d.courtComplexId),
          caseNumber: Value(d.caseNumber),
          caseType: Value(d.caseType),
          cnrNumber: Value(d.cnrNumber),
          courtProceeding: Value(d.courtProceeding),
          caseStatus: Value(d.caseStatus),
          decisionDate: Value(d.decisionDate),
          verdict: Value(d.verdict),
          firmId: Value(d.firmId),
          applicantAdvocateId: Value(d.applicantAdvocateId),
          applicantAdvocateName: Value(d.applicantAdvocateName),
          respondentAdvocateId: Value(d.respondentAdvocateId),
          respondentAdvocateName: Value(d.respondentAdvocateName),
          applicantAdvocateLogs: Value(d.applicantAdvocateLogs),
          respondentAdvocateLogs: Value(d.respondentAdvocateLogs),
          courtNumber: Value(d.courtNumber),
          judge: Value(d.judge),
          caseFillingType: Value(d.caseFillingType),
          finalOrderJudgementFile: Value(d.finalOrderJudgementFile),
          diaryNo: Value(d.diaryNo),
          applicantClientId: Value(d.applicantClientId),
          respondentClientId: Value(d.respondentClientId),
          applicantName: Value(d.applicantName),
          respondentName: Value(d.respondentName),
          applicantAddress: Value(d.applicantAddress),
          respondentAddress: Value(d.respondentAddress),
          applicantContactNumber: Value(d.applicantContactNumber),
          respondentContactNumber: Value(d.respondentContactNumber),
          policeStation: Value(d.policeStation),
          investigationOfficer: Value(d.investigationOfficer),
          underSection: Value(d.underSection),
          firNumber: Value(d.firNumber),
          investigationOfficerContactNumber: Value(
            d.investigationOfficerContactNumber,
          ),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
        );
      case 'hearing_date':
        final d = row as HearingDate;
        return HearingDatesCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          date: Value(d.date),
          caseId: Value(d.caseId),
          firmId: Value(d.firmId),
          summary: Value(d.summary),
          assignedTo: Value(d.assignedTo),
          hearingMode: Value(d.hearingMode),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
        );
      case 'tasks':
        final d = row as AppTask;
        return AppTasksCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
          caseId: Value(d.caseId),
          firmId: Value(d.firmId),
          taskType: Value(d.taskType),
          pending: Value(d.pending),
          taskDetails: Value(d.taskDetails),
          taskCreatedBy: Value(d.taskCreatedBy),
          taskPriority: Value(d.taskPriority),
          dueDate: Value(d.dueDate),
        );
      case 'assigned_task':
        final d = row as AssignedTask;
        return AssignedTasksCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
          actualSubmittedDate: Value(d.actualSubmittedDate),
          firmId: Value(d.firmId),
          expectedSubmissionDate: Value(d.expectedSubmissionDate),
          redoReason: Value(d.redoReason),
          pending: Value(d.pending),
          redo: Value(d.redo),
          submitted: Value(d.submitted),
          assignedTo: Value(d.assignedTo),
          taskId: Value(d.taskId),
          submissionMessage: Value(d.submissionMessage),
          logs: Value(d.logs),
        );
      case 'appointments':
        final d = row as Appointment;
        return AppointmentsCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          firmId: Value(d.firmId),
          customerName: Value(d.customerName),
          appointmentDate: Value(d.appointmentDate),
          customerPhoneNumber: Value(d.customerPhoneNumber),
          customerEmail: Value(d.customerEmail),
          customerType: Value(d.customerType),
          message: Value(d.message),
          createdBy: Value(d.createdBy),
          clientId: Value(d.clientId),
          fromTime: Value(d.fromTime),
          toTime: Value(d.toTime),
          resheduled: Value(d.resheduled),
          appointmentFor: Value(d.appointmentFor),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
        );
      case 'profiles':
        final d = row as Profile;
        return ProfilesCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          userId: Value(d.userId),
          fcmToken: Value(d.fcmToken),
          platform: Value(d.platform),
          deviceCode: Value(d.deviceCode),
          rowDeleted: Value(d.rowDeleted),
        );
      case 'last_notification_updated_at':
        final d = row as LastNotificationUpdatedAt;
        return LastNotificationUpdatedAtsCompanion(
          id: Value(d.id),
          lastUpdatedAt: Value(d.lastUpdatedAt),
          rowDeleted: Value(d.rowDeleted),
        );
      case 'clients':
        final d = row as Client;
        return ClientsCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          name: Value(d.name),
          contactNumber1: Value(d.contactNumber1),
          contactNumber2: Value(d.contactNumber2),
          email: Value(d.email),
          address: Value(d.address),
          state: Value(d.state),
          pincode: Value(d.pincode),
          firmId: Value(d.firmId),
          fathersName: Value(d.fathersName),
          spouseName: Value(d.spouseName),
          org: Value(d.org),
          contactPersonNameForOrg: Value(d.contactPersonNameForOrg),
          contactPersonDesignationForOrg: Value(
            d.contactPersonDesignationForOrg,
          ),
          clientSource: Value(d.clientSource),
          refFirmName: Value(d.refFirmName),
          firmContactNumber: Value(d.firmContactNumber),
          refFirmContactPersonName: Value(d.refFirmContactPersonName),
          refFirmAddress: Value(d.refFirmAddress),
          balance: Value(d.balance),
          refFirmEmail: Value(d.refFirmEmail),
          gstNumber: Value(d.gstNumber),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
        );
      case 'services':
        final d = row as Service;
        return ServicesCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
          firmId: Value(d.firmId),
          serviceName: Value(d.serviceName),
          amount: Value(d.amount),
          gst: Value(d.gst),
        );
      case 'recurring_expense_header':
        final d = row as RecurringExpenseHeader;
        return RecurringExpenseHeadersCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
          firmId: Value(d.firmId),
          recuringName: Value(d.recuringName),
          recuringExpenceRenewDayOfMonth: Value(
            d.recuringExpenceRenewDayOfMonth,
          ),
          recuringExpenceStopDate: Value(d.recuringExpenceStopDate),
          recuringExpenceDetails: Value(d.recuringExpenceDetails),
          recuringAmount: Value(d.recuringAmount),
          fileUploadUrl: Value(d.fileUploadUrl),
          recurringType: Value(d.recurringType),
          recuringExpenceRenewDayOfWeek: Value(d.recuringExpenceRenewDayOfWeek),
          transactionType: Value(d.transactionType),
          upiApp: Value(d.upiApp),
        );
      case 'expenses':
        final d = row as Expense;
        return ExpensesCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
          firmId: Value(d.firmId),
          expenceDetails: Value(d.expenceDetails),
          expenceAmount: Value(d.expenceAmount),
          expenceNumber: Value(d.expenceNumber),
          date: Value(d.date),
          purchaseType: Value(d.purchaseType),
          recurringExpenseHeaderId: Value(d.recurringExpenseHeaderId),
          paymentAmount: Value(d.paymentAmount),
          transactionType: Value(d.transactionType),
          transactionId: Value(d.transactionId),
          upiApp: Value(d.upiApp),
          expenceFileUrl: Value(d.expenceFileUrl),
          creditPaymentHistory: Value(d.creditPaymentHistory),
        );
      case 'invoice':
        final d = row as Invoice;
        return InvoicesCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
          invoiceNumber: Value(d.invoiceNumber),
          invoiceDate: Value(d.invoiceDate),
          clientId: Value(d.clientId),
          items: Value(d.items),
          grandTotal: Value(d.grandTotal),
          tdsPercentage: Value(d.tdsPercentage),
          receiptAmount: Value(d.receiptAmount),
          firmId: Value(d.firmId),
          saleType: Value(d.saleType),
          bankDetails: Value(d.bankDetails),
          showPanNumber: Value(d.showPanNumber),
          fileNumber: Value(d.fileNumber),
          sourcingPersonName: Value(d.sourcingPersonName),
          loanAccountNumber: Value(d.loanAccountNumber),
          customerPhoneNumber: Value(d.customerPhoneNumber),
          sourcingPersonPhoneNumber: Value(d.sourcingPersonPhoneNumber),
          subject: Value(d.subject),
          caseId: Value(d.caseId),
          referenceDetails: Value(d.referenceDetails),
        );
      case 'invoice_templates':
        final d = row as InvoiceTemplate;
        return InvoiceTemplatesCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
          firmId: Value(d.firmId),
          templateType: Value(d.templateType),
          color: Value(d.color),
          font: Value(d.font),
          showFirmLogo: Value(d.showFirmLogo),
          logoSource: Value(d.logoSource),
          customLogoUrl: Value(d.customLogoUrl),
          firmNameSource: Value(d.firmNameSource),
          customFirmName: Value(d.customFirmName),
          firmAddressSource: Value(d.firmAddressSource),
          customFirmAddress: Value(d.customFirmAddress),
          firmEmailSource: Value(d.firmEmailSource),
          customFirmEmail: Value(d.customFirmEmail),
          firmPhoneNumberSource: Value(d.firmPhoneNumberSource),
          customFirmPhoneNumber: Value(d.customFirmPhoneNumber),
          showTermsAndCondition: Value(d.showTermsAndCondition),
          termsAndConditionData: Value(d.termsAndConditionData),
          showBankDetails: Value(d.showBankDetails),
          bankName: Value(d.bankName),
          accountHolderName: Value(d.accountHolderName),
          accountNumber: Value(d.accountNumber),
          ifscCode: Value(d.ifscCode),
          upiId: Value(d.upiId),
          showSignatureArea: Value(d.showSignatureArea),
          signatoryTitel: Value(d.signatoryTitel),
          showImageSignature: Value(d.showImageSignature),
          signatureUrl: Value(d.signatureUrl),
        );
      case 'invoice_settings':
        final d = row as InvoiceSetting;
        return InvoiceSettingsCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
          firmId: Value(d.firmId),
          templateType: Value(d.templateType),
          color: Value(d.color),
          font: Value(d.font),
          showFirmLogo: Value(d.showFirmLogo),
          logoSource: Value(d.logoSource),
          customLogoUrl: Value(d.customLogoUrl),
          firmNameSource: Value(d.firmNameSource),
          customFirmName: Value(d.customFirmName),
          firmAddressSource: Value(d.firmAddressSource),
          customFirmAddress: Value(d.customFirmAddress),
          firmEmailSource: Value(d.firmEmailSource),
          customFirmEmail: Value(d.customFirmEmail),
          firmPhoneNumberSource: Value(d.firmPhoneNumberSource),
          customFirmPhoneNumber: Value(d.customFirmPhoneNumber),
          showTermsAndCondition: Value(d.showTermsAndCondition),
          termsAndConditionData: Value(d.termsAndConditionData),
          showBankDetails: Value(d.showBankDetails),
          bankName: Value(d.bankName),
          accountHolderName: Value(d.accountHolderName),
          accountNumber: Value(d.accountNumber),
          ifscCode: Value(d.ifscCode),
          upiId: Value(d.upiId),
          showSignatureArea: Value(d.showSignatureArea),
          signatoryTitel: Value(d.signatoryTitel),
          showImageSignature: Value(d.showImageSignature),
          signatureUrl: Value(d.signatureUrl),
          showAdvokAdd: Value(d.showAdvokAdd),
          gstNumber: Value(d.gstNumber),
          panNumber: Value(d.panNumber),
          showPanNumber: Value(d.showPanNumber),
          gstNumberSource: Value(d.gstNumberSource),
          panNoSource: Value(d.panNoSource),
          showQtyColumn: Value(d.showQtyColumn),
          showDiscountColumn: Value(d.showDiscountColumn),
          showPaymentQr: Value(d.showPaymentQr),
          paymentQrUrl: Value(d.paymentQrUrl),
          showPaymentUpi: Value(d.showPaymentUpi),
          logoSizePercent: Value(d.logoSizePercent),
          signatureSizePercent: Value(d.signatureSizePercent),
          paymentQrSizePercent: Value(d.paymentQrSizePercent),
          askPanOnInvoice: Value(d.askPanOnInvoice),
          bankAccounts: Value(d.bankAccounts),
          selectBankOnInvoice: Value(d.selectBankOnInvoice),
          invoiceNumberPrefix: Value(d.invoiceNumberPrefix),
          invoiceNumberSeparator: Value(d.invoiceNumberSeparator),
          invoiceNumberShowFy: Value(d.invoiceNumberShowFy),
          invoiceNumberFyFormat: Value(d.invoiceNumberFyFormat),
          showReferenceDetails: Value(d.showReferenceDetails),
          referenceDetailFields: Value(d.referenceDetailFields),
        );
      case 'permissions':
        final d = row as Permission;
        return PermissionsCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          firmId: Value(d.firmId),
          dsgId: Value(d.dsgId),
          empId: Value(d.empId),
          // tab_id removed.
          managesApproval: Value(d.managesApproval),
          canView: Value(d.canView),
          canCreate: Value(d.canCreate),
          createNeedsApproval: Value(d.createNeedsApproval),
          canUpdate: Value(d.canUpdate),
          updateNeedsApproval: Value(d.updateNeedsApproval),
          canDelete: Value(d.canDelete),
          deleteNeedsApproval: Value(d.deleteNeedsApproval),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
        );
      case 'global_approval':
        final d = row as GlobalApproval;
        return GlobalApprovalsCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
          description: Value(d.description),
          approvalType: Value(d.approvalType),
          status: Value(d.status),
          approvedBy: Value(d.approvedBy),
          approvedDate: Value(d.approvedDate),
          actionBy: Value(d.actionBy),
          deniedBy: Value(d.deniedBy),
          deniedDate: Value(d.deniedDate),
          deniedReason: Value(d.deniedReason),
          firmId: Value(d.firmId),
          relatedTableName: Value(d.relatedTableName),
          newData: Value(d.newData),
          oldData: Value(d.oldData),
          updateOrDeleteRowId: Value(d.updateOrDeleteRowId),
        );
      case 'logs':
        final d = row as Log;
        return LogsCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          firmId: Value(d.firmId),
          userId: Value(d.userId),
          action: Value(d.action),
          affectedTable: Value(d.affectedTable),
          rowId: Value(d.rowId),
          description: Value(d.description),
          source: Value(d.source),
          status: Value(d.status),
          errorMessage: Value(d.errorMessage),
        );
      case 'appointment_access':
        final d = row as AppointmentAccessData;
        return AppointmentAccessCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          ownerId: Value(d.ownerId),
          accessGivenTo: Value(d.accessGivenTo),
          create: Value(d.create),
          update: Value(d.update),
          delete: Value(d.delete),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
        );
      case 'receipt_payment':
        final d = row as ReceiptPaymentData;
        return ReceiptPaymentCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
          firmId: Value(d.firmId),
          paymentDate: Value(d.paymentDate),
          transactionType: Value(d.transactionType),
          summary: Value(d.summary),
          paymentAmount: Value(d.paymentAmount),
          paymentNumber: Value(d.paymentNumber),
          clientId: Value(d.clientId),
          perInvoicePayment: Value(d.perInvoicePayment),
        );
      case 'file_manager':
        final d = row as FileManagerData;
        return FileManagerCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
          folderOrFile: Value(d.folderOrFile),
          folderName: Value(d.folderName),
          fileName: Value(d.fileName),
          fileType: Value(d.fileType),
          folderId: Value(d.folderId),
          fileSize: Value(d.fileSize),
          fileUrl: Value(d.fileUrl),
          trash: Value(d.trash),
          firmId: Value(d.firmId),
          permission: Value(d.permission),
        );
      case 'attendance':
        final d = row as AttendanceData;
        return AttendanceCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
          employeeId: Value(d.employeeId),
          firmId: Value(d.firmId),
          date: Value(d.date),
          checkInLongitude: Value(d.checkInLongitude),
          checkInLatitude: Value(d.checkInLatitude),
          checkInLocationAddress: Value(d.checkInLocationAddress),
          message: Value(d.message),
          startsAt: Value(d.startsAt),
          endsAt: Value(d.endsAt),
          checkInQrOrCodeOrNone: Value(d.checkInQrOrCodeOrNone),
          officeOrField: Value(d.officeOrField),
          checkinDistanceFromOffice: Value(d.checkinDistanceFromOffice),
          checkoutDistanceFromOffice: Value(d.checkoutDistanceFromOffice),
          checkOutLongitude: Value(d.checkOutLongitude),
          checkOutLatitude: Value(d.checkOutLatitude),
          checkOutLocationAddress: Value(d.checkOutLocationAddress),
          checkOutQrOrCodeOrNone: Value(d.checkOutQrOrCodeOrNone),
          markedById: Value(d.markedById),
        );
      case 'leaves':
        final d = row as Leave;
        return LeavesCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
          leaveDetails: Value(d.leaveDetails),
          appliedById: Value(d.appliedById),
          status: Value(d.status),
          leaveTypeId: Value(d.leaveTypeId),
          leavePackageId: Value(d.leavePackageId),
          numberOfDays: Value(d.numberOfDays),
          fromDate: Value(d.fromDate),
          uptoDate: Value(d.uptoDate),
          approvedOrDeniedById: Value(d.approvedOrDeniedById),
          deniedReason: Value(d.deniedReason),
        );
      case 'loan':
        final d = row as Loan;
        return LoansCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
          firmId: Value(d.firmId),
          employeeId: Value(d.employeeId),
          loanTitle: Value(d.loanTitle),
          loanAmount: Value(d.loanAmount),
          balanceAmount: Value(d.balanceAmount),
          emiAmount: Value(d.emiAmount),
          tenureMonths: Value(d.tenureMonths),
          status: Value(d.status),
          reason: Value(d.reason),
          emiStartMonthYear: Value(d.emiStartMonthYear),
          emiEndMonthYear: Value(d.emiEndMonthYear),
          settledOn: Value(d.settledOn),
          approvedOrDeniedById: Value(d.approvedOrDeniedById),
          approvedOrDeniedDate: Value(d.approvedOrDeniedDate),
          deniedReason: Value(d.deniedReason),
          statement: Value(d.statement),
        );
      case 'leave_type':
        final d = row as LeaveType;
        return LeaveTypesCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
          firmId: Value(d.firmId),
          leaveName: Value(d.leaveName),
        );
      case 'leave_package':
        final d = row as LeavePackage;
        return LeavePackagesCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
          firmId: Value(d.firmId),
          leaveTypeId: Value(d.leaveTypeId),
          fyYear: Value(d.fyYear),
          numberOfDays: Value(d.numberOfDays),
          monthlyCap: Value(d.monthlyCap),
          maxMonthlyCap: Value(d.maxMonthlyCap),
          assignedToAll: Value(d.assignedToAll),
          customAssignedTo: Value(d.customAssignedTo),
          deductMoney: Value(d.deductMoney),
          amountDeductionType: Value(d.amountDeductionType),
          customDeductionAmount: Value(d.customDeductionAmount),
          unusedLeaveType: Value(d.unusedLeaveType),
        );
      case 'holiday_list':
        final d = row as HolidayList;
        return HolidayListsCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
          firmId: Value(d.firmId),
          holidayDate: Value(d.holidayDate),
          holidayDetails: Value(d.holidayDetails),
        );
      case 'gst':
        final d = row as GstData;
        return GstCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
          firmId: Value(d.firmId),
          applyToAll: Value(d.applyToAll),
          gstPercentage: Value(d.gstPercentage),
          hsnCode: Value(d.hsnCode),
        );
      case 'per_emp_salary':
        final d = row as PerEmpSalaryData;
        return PerEmpSalaryCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
          firmId: Value(d.firmId),
          employeeId: Value(d.employeeId),
          activeSalaryBreakup: Value(d.activeSalaryBreakup),
          totalSalary: Value(d.totalSalary),
          payoutType: Value(d.payoutType),
          salaryBreakupHistory: Value(d.salaryBreakupHistory),
        );
      case 'emp_bank_details':
        final d = row as EmpBankDetail;
        return EmpBankDetailsCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
          firmId: Value(d.firmId),
          employeeId: Value(d.employeeId),
          bankName: Value(d.bankName),
          ifscCode: Value(d.ifscCode),
          accountNumber: Value(d.accountNumber),
        );
      case 'per_employee_pf_config':
        final d = row as PerEmployeePfConfig;
        return PerEmployeePfConfigsCompanion(
          id: Value(d.id),
          createdAt: Value(d.createdAt),
          updatedAt: Value(d.updatedAt),
          rowDeleted: Value(d.rowDeleted),
          firmId: Value(d.firmId),
          employeeId: Value(d.employeeId),
          uanNumber: Value(d.uanNumber),
          pfMemberId: Value(d.pfMemberId),
          pfJoiningDate: Value(d.pfJoiningDate),
          activePf: Value(d.activePf),
          pfHistory: Value(d.pfHistory),
        );
      default:
        return null;
    }
  }

  // --- Drift Helpers ---

  static Future<void> _insertLocal(String tableName, dynamic companion) async {
    switch (tableName) {
      case 'firms':
        await _db.into(_db.firms).insert(companion);
        break;
      case 'designation':
        await _db.into(_db.designation).insert(companion);
        break;
      case 'users':
        await _db.into(_db.appUsers).insert(companion);
        break;
      case 'district':
        await _db.into(_db.districts).insert(companion);
        break;
      case 'time_slot':
        // time_slot table has been removed - skip
        break;
      case 'notifications':
        await _db.into(_db.appNotifications).insert(companion);
        break;
      case 'cases':
        await _db.into(_db.cases).insert(companion);
        break;
      case 'hearing_date':
        await _db.into(_db.hearingDates).insert(companion);
        break;
      case 'tasks':
        await _db.into(_db.appTasks).insert(companion);
        break;
      case 'assigned_task':
        await _db.into(_db.assignedTasks).insert(companion);
        break;
      case 'appointments':
        await _db.into(_db.appointments).insert(companion);
        break;
      case 'profiles':
        await _db.into(_db.profiles).insert(companion);
        break;
      case 'last_notification_updated_at':
        await _db.into(_db.lastNotificationUpdatedAts).insert(companion);
        break;
      case 'permissions':
        await _db.into(_db.permissions).insert(companion);
        break;
      case 'clients':
        await _db.into(_db.clients).insert(companion);
        break;
      case 'services':
        await _db.into(_db.services).insert(companion);
        break;
      case 'expenses':
        await _db.into(_db.expenses).insert(companion);
        break;
      case 'recurring_expense_header':
        await _db.into(_db.recurringExpenseHeaders).insert(companion);
        break;
      case 'invoice':
        await _db.into(_db.invoices).insert(companion);
        break;
      case 'invoice_templates':
        await _db.into(_db.invoiceTemplates).insert(companion);
        break;
      case 'invoice_settings':
        await _db.into(_db.invoiceSettings).insert(companion);
        break;
      case 'global_approval':
        await _db.into(_db.globalApprovals).insert(companion);
        break;
      case 'logs':
        await _db.into(_db.logs).insert(companion);
        break;
      case 'appointment_access':
        await _db.into(_db.appointmentAccess).insertOnConflictUpdate(companion);
        break;
      case 'receipt_payment':
        await _db.into(_db.receiptPayment).insertOnConflictUpdate(companion);
        break;
      case 'file_manager':
        await _db.into(_db.fileManager).insertOnConflictUpdate(companion);
        break;
      case 'attendance':
        await _db.into(_db.attendance).insert(companion);
        break;
      case 'leaves':
        await _db.into(_db.leaves).insert(companion);
        break;
      case 'loan':
        await _db.into(_db.loans).insert(companion);
        break;
      case 'leave_type':
        await _db.into(_db.leaveTypes).insert(companion);
        break;
      case 'leave_package':
        await _db.into(_db.leavePackages).insert(companion);
        break;
      case 'holiday_list':
        await _db.into(_db.holidayLists).insert(companion);
        break;
      case 'gst':
        await _db.into(_db.gst).insert(companion);
        break;
      case 'per_emp_salary':
        await _db.into(_db.perEmpSalary).insert(companion);
        break;
      case 'emp_bank_details':
        await _db.into(_db.empBankDetails).insert(companion);
        break;
      case 'per_employee_pf_config':
        await _db.into(_db.perEmployeePfConfigs).insert(companion);
        break;
    }
  }

  static Future<void> _updateLocal(String tableName, dynamic companion) async {
    switch (tableName) {
      case 'firms':
        final c = companion as FirmsCompanion;
        await (_db.update(
          _db.firms,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'designation':
        final c = companion as DesignationCompanion;
        await (_db.update(
          _db.designation,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'users':
        final c = companion as AppUsersCompanion;
        await (_db.update(
          _db.appUsers,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'district':
        final c = companion as DistrictsCompanion;
        await (_db.update(
          _db.districts,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'time_slot':
        // time_slot table has been removed - skip
        break;
      case 'notifications':
        final c = companion as AppNotificationsCompanion;
        await (_db.update(
          _db.appNotifications,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'cases':
        final c = companion as CasesCompanion;
        await (_db.update(
          _db.cases,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'hearing_date':
        final c = companion as HearingDatesCompanion;
        await (_db.update(
          _db.hearingDates,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'tasks':
        final c = companion as AppTasksCompanion;
        await (_db.update(
          _db.appTasks,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'assigned_task':
        final c = companion as AssignedTasksCompanion;
        await (_db.update(
          _db.assignedTasks,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'appointments':
        final c = companion as AppointmentsCompanion;
        await (_db.update(
          _db.appointments,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'profiles':
        final c = companion as ProfilesCompanion;
        await (_db.update(
          _db.profiles,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'last_notification_updated_at':
        final c = companion as LastNotificationUpdatedAtsCompanion;
        await (_db.update(
          _db.lastNotificationUpdatedAts,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'clients':
        final c = companion as ClientsCompanion;
        await (_db.update(
          _db.clients,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'services':
        final c = companion as ServicesCompanion;
        await (_db.update(
          _db.services,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'expenses':
        final c = companion as ExpensesCompanion;
        await (_db.update(
          _db.expenses,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'recurring_expense_header':
        final c = companion as RecurringExpenseHeadersCompanion;
        await (_db.update(
          _db.recurringExpenseHeaders,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'invoice':
        final c = companion as InvoicesCompanion;
        await (_db.update(
          _db.invoices,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'invoice_templates':
        final c = companion as InvoiceTemplatesCompanion;
        await (_db.update(
          _db.invoiceTemplates,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'invoice_settings':
        final c = companion as InvoiceSettingsCompanion;
        await (_db.update(
          _db.invoiceSettings,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'permissions':
        final c = companion as PermissionsCompanion;
        await (_db.update(
          _db.permissions,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'global_approval':
        final c = companion as GlobalApprovalsCompanion;
        await (_db.update(
          _db.globalApprovals,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'logs':
        final c = companion as LogsCompanion;
        await (_db.update(
          _db.logs,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'appointment_access':
        final c = companion as AppointmentAccessCompanion;
        await (_db.update(
          _db.appointmentAccess,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'receipt_payment':
        final c = companion as ReceiptPaymentCompanion;
        await (_db.update(
          _db.receiptPayment,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'file_manager':
        final c = companion as FileManagerCompanion;
        await (_db.update(
          _db.fileManager,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'attendance':
        final c = companion as AttendanceCompanion;
        await (_db.update(
          _db.attendance,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'leaves':
        final c = companion as LeavesCompanion;
        await (_db.update(
          _db.leaves,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'loan':
        final c = companion as LoansCompanion;
        await (_db.update(
          _db.loans,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'leave_type':
        final c = companion as LeaveTypesCompanion;
        await (_db.update(
          _db.leaveTypes,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'leave_package':
        final c = companion as LeavePackagesCompanion;
        await (_db.update(
          _db.leavePackages,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'holiday_list':
        final c = companion as HolidayListsCompanion;
        await (_db.update(
          _db.holidayLists,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'gst':
        final c = companion as GstCompanion;
        await (_db.update(
          _db.gst,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'per_emp_salary':
        final c = companion as PerEmpSalaryCompanion;
        await _db.into(_db.perEmpSalary).insertOnConflictUpdate(c);
        break;
      case 'emp_bank_details':
        final c = companion as EmpBankDetailsCompanion;
        await (_db.update(
          _db.empBankDetails,
        )..where((t) => t.id.equals(c.id.value))).write(c);
        break;
      case 'per_employee_pf_config':
        final pf = companion as PerEmployeePfConfigsCompanion;
        await (_db.update(
          _db.perEmployeePfConfigs,
        )..where((t) => t.id.equals(pf.id.value))).write(pf);
        break;
    }
  }

  static Future<void> _deleteLocal(String tableName, String id) async {
    switch (tableName) {
      case 'firms':
        await (_db.delete(_db.firms)..where((t) => t.id.equals(id))).go();
        break;
      case 'designation':
        await (_db.delete(_db.designation)..where((t) => t.id.equals(id))).go();
        break;
      case 'users':
        await (_db.delete(_db.appUsers)..where((t) => t.id.equals(id))).go();
        break;
      case 'district':
        await (_db.delete(_db.districts)..where((t) => t.id.equals(id))).go();
        break;
      case 'time_slot':
        // time_slot table has been removed - skip
        break;
      case 'notifications':
        await (_db.delete(
          _db.appNotifications,
        )..where((t) => t.id.equals(id))).go();
        break;
      case 'cases':
        await (_db.delete(_db.cases)..where((t) => t.id.equals(id))).go();
        break;
      case 'hearing_date':
        await (_db.delete(
          _db.hearingDates,
        )..where((t) => t.id.equals(id))).go();
        break;
      case 'tasks':
        await (_db.delete(_db.appTasks)..where((t) => t.id.equals(id))).go();
        break;
      case 'assigned_task':
        await (_db.delete(
          _db.assignedTasks,
        )..where((t) => t.id.equals(id))).go();
        break;
      case 'appointments':
        await (_db.delete(
          _db.appointments,
        )..where((t) => t.id.equals(id))).go();
        break;
      case 'profiles':
        await (_db.delete(_db.profiles)..where((t) => t.id.equals(id))).go();
        break;
      case 'last_notification_updated_at':
        await (_db.delete(
          _db.lastNotificationUpdatedAts,
        )..where((t) => t.id.equals(id))).go();
        break;
      case 'clients':
        await (_db.delete(_db.clients)..where((t) => t.id.equals(id))).go();
        break;
      case 'services':
        await (_db.delete(_db.services)..where((t) => t.id.equals(id))).go();
        break;
      case 'expenses':
        await (_db.delete(_db.expenses)..where((t) => t.id.equals(id))).go();
        break;
      case 'recurring_expense_header':
        await (_db.delete(
          _db.recurringExpenseHeaders,
        )..where((t) => t.id.equals(id))).go();
        break;
      case 'invoice':
        await (_db.delete(_db.invoices)..where((t) => t.id.equals(id))).go();
        break;
      case 'invoice_templates':
        await (_db.delete(
          _db.invoiceTemplates,
        )..where((t) => t.id.equals(id))).go();
        break;
      case 'invoice_settings':
        await (_db.delete(
          _db.invoiceSettings,
        )..where((t) => t.id.equals(id))).go();
        break;
      case 'permissions':
        await (_db.delete(_db.permissions)..where((t) => t.id.equals(id))).go();
        break;
      case 'global_approval':
        await (_db.delete(
          _db.globalApprovals,
        )..where((t) => t.id.equals(id))).go();
        break;
      case 'logs':
        await (_db.delete(_db.logs)..where((t) => t.id.equals(id))).go();
        break;
      case 'appointment_access':
        await (_db.delete(
          _db.appointmentAccess,
        )..where((t) => t.id.equals(id))).go();
        break;
      case 'receipt_payment':
        await (_db.delete(
          _db.receiptPayment,
        )..where((t) => t.id.equals(id))).go();
        break;
      case 'file_manager':
        await (_db.delete(_db.fileManager)..where((t) => t.id.equals(id))).go();
        break;
      case 'attendance':
        await (_db.delete(_db.attendance)..where((t) => t.id.equals(id))).go();
        break;
      case 'leaves':
        await (_db.delete(_db.leaves)..where((t) => t.id.equals(id))).go();
        break;
      case 'loan':
        await (_db.delete(_db.loans)..where((t) => t.id.equals(id))).go();
        break;
      case 'leave_type':
        await (_db.delete(_db.leaveTypes)..where((t) => t.id.equals(id))).go();
        break;
      case 'leave_package':
        await (_db.delete(
          _db.leavePackages,
        )..where((t) => t.id.equals(id))).go();
        break;
      case 'holiday_list':
        await (_db.delete(
          _db.holidayLists,
        )..where((t) => t.id.equals(id))).go();
        break;
      case 'gst':
        await (_db.delete(_db.gst)..where((t) => t.id.equals(id))).go();
        break;
      case 'per_emp_salary':
        await (_db.delete(
          _db.perEmpSalary,
        )..where((t) => t.id.equals(id))).go();
        break;
      case 'emp_bank_details':
        await (_db.delete(
          _db.empBankDetails,
        )..where((t) => t.id.equals(id))).go();
        break;
      case 'per_employee_pf_config':
        await (_db.delete(
          _db.perEmployeePfConfigs,
        )..where((t) => t.id.equals(id))).go();
        break;
    }
  }

  static Future<dynamic> _getExistingLocal(String tableName, String id) async {
    switch (tableName) {
      case 'firms':
        return await (_db.select(
          _db.firms,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'designation':
        return await (_db.select(
          _db.designation,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'users':
        return await (_db.select(
          _db.appUsers,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'district':
        return await (_db.select(
          _db.districts,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'time_slot':
        // time_slot table has been removed - return null
        return null;
      case 'notifications':
        return await (_db.select(
          _db.appNotifications,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'cases':
        return await (_db.select(
          _db.cases,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'hearing_date':
        return await (_db.select(
          _db.hearingDates,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'tasks':
        return await (_db.select(
          _db.appTasks,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'assigned_task':
        return await (_db.select(
          _db.assignedTasks,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'appointments':
        return await (_db.select(
          _db.appointments,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'profiles':
        return await (_db.select(
          _db.profiles,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'last_notification_updated_at':
        return await (_db.select(
          _db.lastNotificationUpdatedAts,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'clients':
        return await (_db.select(
          _db.clients,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'services':
        return await (_db.select(
          _db.services,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'expenses':
        return await (_db.select(
          _db.expenses,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'recurring_expense_header':
        return await (_db.select(
          _db.recurringExpenseHeaders,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'invoice':
        return await (_db.select(
          _db.invoices,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'invoice_templates':
        return await (_db.select(
          _db.invoiceTemplates,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'invoice_settings':
        return await (_db.select(
          _db.invoiceSettings,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'permissions':
        return await (_db.select(
          _db.permissions,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'global_approval':
        return await (_db.select(
          _db.globalApprovals,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'logs':
        return await (_db.select(
          _db.logs,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'appointment_access':
        return await (_db.select(
          _db.appointmentAccess,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'receipt_payment':
        return await (_db.select(
          _db.receiptPayment,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'file_manager':
        return await (_db.select(
          _db.fileManager,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'attendance':
        return await (_db.select(
          _db.attendance,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'leaves':
        return await (_db.select(
          _db.leaves,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'loan':
        return await (_db.select(
          _db.loans,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'leave_type':
        return await (_db.select(
          _db.leaveTypes,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'leave_package':
        return await (_db.select(
          _db.leavePackages,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'holiday_list':
        return await (_db.select(
          _db.holidayLists,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'gst':
        return await (_db.select(
          _db.gst,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'per_emp_salary':
        return await (_db.select(
          _db.perEmpSalary,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'emp_bank_details':
        return await (_db.select(
          _db.empBankDetails,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      case 'per_employee_pf_config':
        return await (_db.select(
          _db.perEmployeePfConfigs,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      default:
        return null;
    }
  }

  // --- Utility Helpers ---

  static String _parsePermArray(dynamic v) {
    if (v == null) return '[]';
    if (v is String) return v;
    if (v is List) return jsonEncode(v);
    return '[]';
  }

  static Value<T> _v<T>(
    String key,
    Map<String, dynamic> data, {
    T Function(dynamic)? parser,
  }) {
    if (!data.containsKey(key)) return const Value.absent();
    final raw = data[key];
    if (parser != null) return Value(parser(raw));
    return Value(raw as T);
  }

  static DateTime? _parseDT(dynamic value) {
    if (value == null) return null;
    if (value is DateTime) return value;
    return DateTime.tryParse(value.toString())?.toUtc();
  }

  /// Truncates [value] to its local calendar day — the representation the
  /// app stores for date-only columns (in Drift and in Postgres alike).
  static DateTime _dateOnly(DateTime value) =>
      DateTime(value.year, value.month, value.day);

  /// Formats a date-only value as the 'yyyy-MM-dd' string a Postgres `date`
  /// column expects. Null stays null so the column is cleared on save.
  static String? _isoDate(DateTime? value) {
    if (value == null) return null;
    final day = _dateOnly(value);
    final month = day.month.toString().padLeft(2, '0');
    final dayOfMonth = day.day.toString().padLeft(2, '0');
    return '${day.year.toString().padLeft(4, '0')}-$month-$dayOfMonth';
  }

  static DateTime? _parseDateOnly(dynamic value) {
    if (value == null) return null;
    if (value is DateTime) return DateTime(value.year, value.month, value.day);
    final str = value.toString();
    if (str.length >= 10) {
      final datePart = str.substring(0, 10);
      final parts = datePart.split('-');
      if (parts.length == 3) {
        final y = int.tryParse(parts[0]);
        final m = int.tryParse(parts[1]);
        final d = int.tryParse(parts[2]);
        if (y != null && m != null && d != null) {
          return DateTime(y, m, d);
        }
      }
    }
    final dt = DateTime.tryParse(str);
    if (dt != null) {
      return DateTime(dt.year, dt.month, dt.day);
    }
    return null;
  }

  /// Converts epoch millisecond timestamps to ISO 8601 format for Supabase
  static void _convertEpochDatesToIso8601(Map<String, dynamic> data) {
    // Common date field names across all tables
    const dateFields = {
      'created_at',
      'updated_at',
      'approved_date',
      'denied_date',
      'decision_date',
      'case_filling_date',
      'next_hearing_date',
      'hearing_date',
      'date',
      'filing_date',
      'registration_date',
      'start_date',
      'end_date',
      'dob',
      'joining_date',
      'terminated_at',
      'establishment_date',
      'gst_reg_date',
      'appointment_date',
      'from_time',
      'to_time',
      'expected_submission_date',
      'actual_submitted_date',
      'starts_at',
      'ends_at',
      'last_updated_at',
    };

    for (final entry in data.entries.toList()) {
      final fieldName = entry.key;
      final rawValue = entry.value;
      if (rawValue == null) continue;

      // Only convert if this field is a known date field
      if (!dateFields.contains(fieldName)) continue;

      if (rawValue is int) {
        // Likely epoch milliseconds -> ISO 8601
        data[entry.key] = DateTime.fromMillisecondsSinceEpoch(
          rawValue,
          isUtc: true,
        ).toIso8601String();
      } else if (rawValue is String) {
        // If it's a string but looks like a number, convert it
        final parsed = int.tryParse(rawValue);
        if (parsed != null) {
          data[entry.key] = DateTime.fromMillisecondsSinceEpoch(
            parsed,
            isUtc: true,
          ).toIso8601String();
        }
        // If it's already a valid ISO string, leave it as-is
      } else if (rawValue is DateTime) {
        data[entry.key] = rawValue.toIso8601String();
      }
    }
  }

  /// Deletes files that were uploaded for ops [fromIndex].. but never made it
  /// into a saved row (the save failed), so they don't linger as orphans.
  ///
  /// Files uploaded through [SyncOp.files] are certainly new. Files a caller
  /// uploaded itself and merely put in the op's data (web uploads) are only
  /// deleted if they were written moments ago — an existing file that another
  /// row also uses is never touched. A file the previous row already points at
  /// is always kept.
  static Future<void> _discardUnsavedUploads(
    List<SyncOp> ops,
    List<dynamic> oldRows,
    Map<int, Set<String>> uploadedByOp,
    int fromIndex, {
    bool onlyCertain = false,
  }) async {
    for (var i = fromIndex; i < ops.length; i++) {
      final op = ops[i];
      final oldRow = i < oldRows.length ? oldRows[i] : null;
      final certain = uploadedByOp[i] ?? const <String>{};
      final candidates = <String, bool>{for (final u in certain) u: true};

      // Without the previous row we cannot tell a live file from a new one, so
      // only the files this batch definitely uploaded are eligible.
      final canJudgeOthers =
          !onlyCertain && (op.type == SyncType.insert || oldRow != null);
      if (canJudgeOthers) {
        for (final field in _storageFileFields[op.tableName] ?? const []) {
          final v = op.data[field];
          if (v is String && v.isNotEmpty) {
            candidates.putIfAbsent(v, () => false);
          }
        }
      }

      for (final entry in candidates.entries) {
        final url = entry.key;
        // Never delete a file the saved (previous) row still references.
        final keepsOld = (_storageFileFields[op.tableName] ?? const [])
            .map((f) => _getOldUrlFromRow(op.tableName, oldRow, f))
            .any(
              (old) =>
                  old != null &&
                  old.isNotEmpty &&
                  _isSameStorageObject(old, url),
            );
        if (keepsOld) continue;

        final isNew =
            entry.value || await SupabaseStorageService.wasWrittenRecently(url);
        if (!isNew) continue;
        debugPrint('LocalToCloud: discarding unsaved upload $url');
        await _deleteFileFromStorage(url);
      }
    }
  }

  /// Columns that hold a reference to a file in storage, per table.
  static const Map<String, List<String>> _storageFileFields = {
    'users': ['user_image', 'enrolement_file_path', 'adhar_file_path'],
    // payment_qr_url is deliberately not listed: payment QR images now belong
    // to bank accounts (JSON in bank_accounts) and are referenced by the copies
    // frozen on invoices, so a replaced QR must not be deleted on save. The
    // storage orphan cleanup removes it once no row mentions it.
    'invoice_settings': ['custom_logo_url', 'signature_url'],
    'cases': ['final_order_judgement_file'],
    'firms': ['firm_logo'],
    'expenses': ['expence_file_url'],
    'recurring_expense_header': ['file_upload_url'],
    'file_manager': ['file_url'],
  };

  /// After an update synced successfully, removes the files that are no longer
  /// referenced:
  ///  - a field now pointing at a different object  → the previous object
  ///    (works for native uploads, web direct uploads, and any caller, whether
  ///    or not it set [SyncOp.deleteOldFile]);
  ///  - a field listed in [SyncOp.clearFiles]       → its previous object.
  /// A file the new row still points at is never deleted, even when a
  /// replacement reused the same storage key.
  static Future<void> _deleteReplacedFiles(SyncOp op, dynamic oldRow) async {
    final fields = _storageFileFields[op.tableName];
    if (fields == null) return;

    for (final field in fields) {
      final oldUrl = _getOldUrlFromRow(op.tableName, oldRow, field);
      if (oldUrl == null || oldUrl.isEmpty) continue;

      final cleared = op.clearFiles?.contains(field) ?? false;
      final newValue = op.data[field];
      final newUrl = newValue is String ? newValue : null;

      if (cleared && (newUrl == null || newUrl.isEmpty)) {
        await _deleteFileFromStorage(oldUrl);
        continue;
      }
      if (newUrl != null &&
          newUrl.isNotEmpty &&
          !_isSameStorageObject(oldUrl, newUrl)) {
        await _deleteFileFromStorage(oldUrl);
      }
    }
  }

  static bool _isSameStorageObject(String a, String b) {
    if (a == b) return true;
    final keyA = SupabaseStorageService.extractObjectKeyFromUrl(a);
    final keyB = SupabaseStorageService.extractObjectKeyFromUrl(b);
    return keyA != null && keyA == keyB;
  }

  static String? _getOldUrlFromRow(
    String tableName,
    dynamic row,
    String fieldName,
  ) {
    if (row is AppUser) {
      if (fieldName == 'user_image') return row.userImage;
      if (fieldName == 'enrolement_file_path') return row.enrolementFilePath;
      if (fieldName == 'adhar_file_path') return row.adharFilePath;
    }
    if (row is InvoiceSetting) {
      if (fieldName == 'custom_logo_url') return row.customLogoUrl;
      if (fieldName == 'signature_url') return row.signatureUrl;
      if (fieldName == 'payment_qr_url') return row.paymentQrUrl;
    }
    if (row is Case && fieldName == 'final_order_judgement_file') {
      return row.finalOrderJudgementFile;
    }
    if (row is Firm && fieldName == 'firm_logo') return row.firmLogo;
    if (row is Expense && fieldName == 'expence_file_url') {
      return row.expenceFileUrl;
    }
    if (row is RecurringExpenseHeader && fieldName == 'file_upload_url') {
      return row.fileUploadUrl;
    }
    if (row is FileManagerData && fieldName == 'file_url') return row.fileUrl;
    return null;
  }

  static Future<void> _deleteFileFromStorage(String url) async {
    try {
      await SupabaseStorageService.deleteFileByUrl(fileUrl: url);
      debugPrint('LocalToCloud: ✓ Deleted old file');
    } catch (e) {
      debugPrint('LocalToCloud: Failed to delete old file ($url): $e');
    }
  }

  /// Upserts attendance_configuration directly to Supabase (no local Drift),
  /// updates [DashboardCache.attendanceConfig], and writes an audit log.
  static Future<void> saveAttendanceConfig(Map<String, dynamic> data) async {
    final now = DateTime.now().toUtc();
    data['updated_at'] = now.toIso8601String();

    // Optimistically update global
    final prev = DashboardCache.attendanceConfig;
    DashboardCache.attendanceConfig = AttendanceConfiguration(
      id: data['id'] as String,
      createdAt: prev?.createdAt ?? now,
      updatedAt: now,
      rowDeleted: false,
      firmId: data['firm_id'] as String?,
      selfServiceAttendance: data['self_service_attendance'] as bool? ?? false,
      setCheckinTimeGlobal: data['set_checkin_time_global'] as bool? ?? false,
      setCheckoutTimeGlobal: data['set_checkout_time_global'] as bool? ?? false,
      checkinGraceMinutes: (data['checkin_grace_minutes'] as int?) ?? 0,
      needLocation: data['need_location'] as bool? ?? false,
      firmLocationLatLon: data['firm_location_lat_lon'] as String?,
      maxDistanceAllowed: data['max_distance_allowed'] as int?,
      useQr: data['use_qr'] as bool? ?? false,
      otpAttendance: data['otp_attendance'] as bool? ?? false,
      otpRecepentType: data['otp_recepent_type'] as String?,
      customUsersForOtp: jsonEncode(data['custom_users_for_otp'] ?? []),
      otpValidityDuration: data['otp_validity_duration'] as int?,
      fieldAttendance: data['field_attendance'] as bool? ?? false,
      eligableUserForField: jsonEncode(data['eligable_user_for_field'] ?? []),
      selectedFirmAddress: data['selected_firm_address'] as String?,
      allowOutsideMaxDistance:
          data['allow_outside_max_distance'] as bool? ?? false,
      allowCheckin: data['allow_checkin'] as bool? ?? true,
      deductOnAbsent: data['deduct_on_absent'] as bool? ?? false,
      absentDeductionType:
          data['absent_deduction_type'] as String? ?? 'per_day_salary',
      absentCustomDeductionAmount:
          (data['absent_custom_deduction_amount'] as num?)?.toDouble(),
      absentDeductionCustomAssignedTo: jsonEncode(
        data['absent_deduction_custom_assigned_to'] ?? [],
      ),
      absentDeductionAssignmentType:
          data['absent_deduction_assignment_type'] as String? ?? 'all',
      workingDays: jsonEncode(data['working_days'] ?? []),
    );

    String logStatus = 'success';
    String? logError;
    try {
      await _supa
          .from('attendance_configuration')
          .update(data)
          .eq('firm_id', data['firm_id'] as String);
    } catch (e) {
      logStatus = 'failed';
      logError = e.toString();
      // Rollback global
      DashboardCache.attendanceConfig = prev;
      debugPrint('LocalToCloud saveAttendanceConfig error: $e');
      ToastService.show(
        'Unable to sync to cloud, check internet connection',
        type: ToastType.error,
      );
    } finally {
      try {
        final logData = {
          'id': const Uuid().v4(),
          'created_at': now.toIso8601String(),
          'firm_id': Globals.firmDetails?.id,
          'user_id': Globals.userDetails?.id,
          'action': 'update',
          'table_name': 'attendance_configuration',
          'row_id': data['id'],
          'description': 'Updated attendance configuration',
          'source': 'local',
          'status': logStatus,
          'error_message': logError,
        };
        final logCompanion = _mapToCompanion('logs', logData);
        if (logCompanion != null) await _insertLocal('logs', logCompanion);
        final cloudLog = await _cloudLogs([logData]);
        if (cloudLog != null) await _supa.from('logs').insert(cloudLog);
      } catch (logEx) {
        debugPrint('LocalToCloud: ⚠ Failed to record audit log: $logEx');
      }
    }
  }

  /// Upserts loan_configuration directly to Supabase (no local Drift),
  /// updates [DashboardCache.loanConfig], and writes an audit log.
  static Future<void> saveLoanConfig(Map<String, dynamic> data) async {
    final now = DateTime.now().toUtc();
    data['updated_at'] = now.toIso8601String();

    // Optimistically update global
    final prev = DashboardCache.loanConfig;
    DashboardCache.loanConfig = LoanConfiguration(
      id: data['id'] as String,
      createdAt: prev?.createdAt ?? now,
      updatedAt: now,
      rowDeleted: false,
      firmId: data['firm_id'] as String?,
      eligibilityValue: data['eligibility_value'] as int? ?? 1,
      eligibilityUnit: data['eligibility_unit'] as String? ?? 'months',
      minLoanAmount: data['min_loan_amount'] as int?,
      maxLoanAmount: data['max_loan_amount'] as int?,
      minTenureMonths: data['min_tenure_months'] as int?,
      maxTenureMonths: data['max_tenure_months'] as int?,
      multipleLoansAllowed: data['multiple_loans_allowed'] as bool? ?? false,
      autoDenyEnabled: data['auto_deny_enabled'] as bool? ?? false,
      autoDenyDays: data['auto_deny_days'] as int?,
    );

    String logStatus = 'success';
    String? logError;
    try {
      final firmId = data['firm_id'] as String?;
      if (firmId != null && firmId.isNotEmpty) {
        final existing = await _supa
            .from('loan_configuration')
            .select('id')
            .eq('firm_id', firmId)
            .maybeSingle();
        if (existing != null) {
          await _supa
              .from('loan_configuration')
              .update(data)
              .eq('firm_id', firmId);
        } else {
          await _supa.from('loan_configuration').insert(data);
        }
      } else {
        await _supa.from('loan_configuration').upsert(data);
      }

      // Persist to local Drift database
      try {
        final db = AppDatabase.instance;
        await db
            .into(db.loanConfigurations)
            .insertOnConflictUpdate(
              LoanConfigurationsCompanion(
                id: Value(data['id'] as String),
                createdAt: Value(prev?.createdAt ?? now),
                updatedAt: Value(now),
                rowDeleted: const Value(false),
                firmId: Value(data['firm_id'] as String?),
                eligibilityValue: Value(data['eligibility_value'] as int? ?? 1),
                eligibilityUnit: Value(
                  data['eligibility_unit'] as String? ?? 'months',
                ),
                minLoanAmount: Value(data['min_loan_amount'] as int?),
                maxLoanAmount: Value(data['max_loan_amount'] as int?),
                minTenureMonths: Value(data['min_tenure_months'] as int?),
                maxTenureMonths: Value(data['max_tenure_months'] as int?),
                multipleLoansAllowed: Value(
                  data['multiple_loans_allowed'] as bool? ?? false,
                ),
                autoDenyEnabled: Value(
                  data['auto_deny_enabled'] as bool? ?? false,
                ),
                autoDenyDays: Value(data['auto_deny_days'] as int?),
              ),
            );
      } catch (driftEx) {
        debugPrint(
          'LocalToCloud: ⚠ Failed to save loanConfig to Drift: $driftEx',
        );
      }
    } catch (e) {
      logStatus = 'failed';
      logError = e.toString();
      // Rollback global
      DashboardCache.loanConfig = prev;
      debugPrint('LocalToCloud saveLoanConfig error: $e');
      ToastService.show(
        'Unable to sync to cloud, check internet connection',
        type: ToastType.error,
      );
    } finally {
      try {
        final logData = {
          'id': const Uuid().v4(),
          'created_at': now.toIso8601String(),
          'firm_id': Globals.firmDetails?.id,
          'user_id': Globals.userDetails?.id,
          'action': 'update',
          'table_name': 'loan_configuration',
          'row_id': data['id'],
          'description': 'Updated loan configuration',
          'source': 'local',
          'status': logStatus,
          'error_message': logError,
        };
        final logCompanion = _mapToCompanion('logs', logData);
        if (logCompanion != null) await _insertLocal('logs', logCompanion);
        final cloudLog = await _cloudLogs([logData]);
        if (cloudLog != null) await _supa.from('logs').insert(cloudLog);
      } catch (logEx) {
        debugPrint('LocalToCloud: ⚠ Failed to record audit log: $logEx');
      }
    }
  }

  /// Upserts payroll_configuration directly to Supabase, updates
  /// [DashboardCache.payrollConfig], mirrors into local Drift, and writes an
  /// audit log.
  static Future<void> savePayrollConfig(Map<String, dynamic> data) async {
    final now = DateTime.now().toUtc();
    data['updated_at'] = now.toIso8601String();

    // Optimistically update global
    final prev = DashboardCache.payrollConfig;
    DashboardCache.payrollConfig = PayrollConfiguration(
      id: data['id'] as String,
      createdAt: prev?.createdAt ?? now,
      updatedAt: now,
      rowDeleted: false,
      firmId: data['firm_id'] as String?,
      pfEnabled: data['pf_enabled'] as bool? ?? false,
      epfoEstablishmentId: data['epfo_establishment_id'] as String?,
    );

    String logStatus = 'success';
    String? logError;
    try {
      final firmId = data['firm_id'] as String?;
      if (firmId != null && firmId.isNotEmpty) {
        final existing = await _supa
            .from('payroll_configuration')
            .select('id')
            .eq('firm_id', firmId)
            .maybeSingle();
        if (existing != null) {
          await _supa
              .from('payroll_configuration')
              .update(data)
              .eq('firm_id', firmId);
        } else {
          await _supa.from('payroll_configuration').insert(data);
        }
      } else {
        await _supa.from('payroll_configuration').upsert(data);
      }

      // Persist to local Drift database
      try {
        final db = AppDatabase.instance;
        await db
            .into(db.payrollConfigurations)
            .insertOnConflictUpdate(
              PayrollConfigurationsCompanion(
                id: Value(data['id'] as String),
                createdAt: Value(prev?.createdAt ?? now),
                updatedAt: Value(now),
                rowDeleted: const Value(false),
                firmId: Value(data['firm_id'] as String?),
                pfEnabled: Value(data['pf_enabled'] as bool? ?? false),
                epfoEstablishmentId: Value(
                  data['epfo_establishment_id'] as String?,
                ),
              ),
            );
      } catch (driftEx) {
        debugPrint(
          'LocalToCloud: ⚠ Failed to save payrollConfig to Drift: $driftEx',
        );
      }
    } catch (e) {
      logStatus = 'failed';
      logError = e.toString();
      // Rollback global
      DashboardCache.payrollConfig = prev;
      debugPrint('LocalToCloud savePayrollConfig error: $e');
      ToastService.show(
        'Unable to sync to cloud, check internet connection',
        type: ToastType.error,
      );
    } finally {
      try {
        final logData = {
          'id': const Uuid().v4(),
          'created_at': now.toIso8601String(),
          'firm_id': Globals.firmDetails?.id,
          'user_id': Globals.userDetails?.id,
          'action': 'update',
          'table_name': 'payroll_configuration',
          'row_id': data['id'],
          'description': 'Updated payroll configuration',
          'source': 'local',
          'status': logStatus,
          'error_message': logError,
        };
        final logCompanion = _mapToCompanion('logs', logData);
        if (logCompanion != null) await _insertLocal('logs', logCompanion);
        final cloudLog = await _cloudLogs([logData]);
        if (cloudLog != null) await _supa.from('logs').insert(cloudLog);
      } catch (logEx) {
        debugPrint('LocalToCloud: ⚠ Failed to record audit log: $logEx');
      }
    }
  }

  /// Upserts one `payslip_list` row to Supabase and mirrors it into local
  /// Drift. [salaryAddition] / [salaryDeduction] are the decoded JSON lists
  /// — sent to Supabase as JSONB arrays and stored JSON-encoded in Drift.
  /// Returns true when the cloud write succeeded.
  static Future<bool> savePayslip({
    required String id,
    String? firmId,
    String? employeeId,
    required String monthYear,
    List<Map<String, dynamic>> salaryAddition = const [],
    List<Map<String, dynamic>> salaryDeduction = const [],
    String? pfJsonId,
    DateTime? payslipGeneratedDate,
    DateTime? salaryPaidDate,
  }) async {
    final now = DateTime.now().toUtc();
    final data = <String, dynamic>{
      'id': id,
      'firm_id': firmId,
      'employee_id': employeeId,
      'month_year': monthYear,
      'salary_addition': salaryAddition,
      'salary_deduction': salaryDeduction,
      'pf_json_id': pfJsonId,
      'row_deleted': false,
      'updated_at': now.toIso8601String(),
    };
    if (payslipGeneratedDate != null) {
      data['payslip_generated_date'] = payslipGeneratedDate
          .toUtc()
          .toIso8601String();
    }
    if (salaryPaidDate != null) {
      data['salary_paid_date'] = salaryPaidDate.toUtc().toIso8601String();
    }

    String logStatus = 'success';
    String? logError;
    String action = 'update';
    try {
      final existing = await _supa
          .from('payslip_list')
          .select('id, created_at')
          .eq('id', id)
          .maybeSingle();
      DateTime createdAtLocal = now;
      if (existing != null) {
        final existingCreated = DateTime.tryParse(
          existing['created_at']?.toString() ?? '',
        );
        if (existingCreated != null) createdAtLocal = existingCreated;
        await _supa.from('payslip_list').update(data).eq('id', id);
      } else {
        action = 'create';
        data['created_at'] = now.toIso8601String();
        await _supa.from('payslip_list').insert(data);
      }

      // Persist to local Drift database
      try {
        final db = AppDatabase.instance;
        await db
            .into(db.payslipLists)
            .insertOnConflictUpdate(
              PayslipListsCompanion(
                id: Value(id),
                createdAt: Value(createdAtLocal),
                updatedAt: Value(now),
                rowDeleted: const Value(false),
                firmId: Value(firmId),
                employeeId: Value(employeeId),
                monthYear: Value(monthYear),
                salaryAddition: Value(jsonEncode(salaryAddition)),
                salaryDeduction: Value(jsonEncode(salaryDeduction)),
                pfJsonId: Value(pfJsonId),
                payslipGeneratedDate: Value(payslipGeneratedDate),
                salaryPaidDate: Value(salaryPaidDate),
              ),
            );
      } catch (driftEx) {
        debugPrint('LocalToCloud: ⚠ Failed to save payslip to Drift: $driftEx');
      }
      return true;
    } catch (e) {
      logStatus = 'failed';
      logError = e.toString();
      debugPrint('LocalToCloud savePayslip error: $e');
      ToastService.show(
        'Unable to sync to cloud, check internet connection',
        type: ToastType.error,
      );
      return false;
    } finally {
      try {
        final logData = {
          'id': const Uuid().v4(),
          'created_at': now.toIso8601String(),
          'firm_id': firmId,
          'user_id': Globals.userDetails?.id,
          'action': action,
          'table_name': 'payslip_list',
          'row_id': id,
          'description': action == 'create'
              ? 'Created payslip for $monthYear'
              : 'Updated payslip for $monthYear',
          'source': 'local',
          'status': logStatus,
          'error_message': logError,
        };
        final logCompanion = _mapToCompanion('logs', logData);
        if (logCompanion != null) await _insertLocal('logs', logCompanion);
        final cloudLog = await _cloudLogs([logData]);
        if (cloudLog != null) await _supa.from('logs').insert(cloudLog);
      } catch (logEx) {
        debugPrint('LocalToCloud: ⚠ Failed to record audit log: $logEx');
      }
    }
  }

  /// Ungenerates a payslip: soft-deletes the `payslip_list` row in Supabase
  /// (`row_deleted = true`) and removes it from the local Drift table, so the
  /// month returns to the "not generated" state. The cloud write goes first —
  /// the local row is only dropped once it succeeded.
  static Future<bool> deletePayslip({
    required String id,
    String? firmId,
    required String monthYear,
  }) async {
    final now = DateTime.now().toUtc();
    String logStatus = 'success';
    String? logError;
    try {
      await _supa
          .from('payslip_list')
          .update({'row_deleted': true, 'updated_at': now.toIso8601String()})
          .eq('id', id);
      try {
        await (_db.delete(
          _db.payslipLists,
        )..where((t) => t.id.equals(id))).go();
      } catch (driftEx) {
        debugPrint(
          'LocalToCloud: ⚠ Failed to delete payslip from Drift: $driftEx',
        );
      }
      return true;
    } catch (e) {
      logStatus = 'failed';
      logError = e.toString();
      debugPrint('LocalToCloud deletePayslip error: $e');
      ToastService.show(
        'Unable to sync to cloud, check internet connection',
        type: ToastType.error,
      );
      return false;
    } finally {
      try {
        final logData = {
          'id': const Uuid().v4(),
          'created_at': now.toIso8601String(),
          'firm_id': firmId,
          'user_id': Globals.userDetails?.id,
          'action': 'delete',
          'table_name': 'payslip_list',
          'row_id': id,
          'description': 'Ungenerated payslip for $monthYear',
          'source': 'local',
          'status': logStatus,
          'error_message': logError,
        };
        final logCompanion = _mapToCompanion('logs', logData);
        if (logCompanion != null) await _insertLocal('logs', logCompanion);
        final cloudLog = await _cloudLogs([logData]);
        if (cloudLog != null) await _supa.from('logs').insert(cloudLog);
      } catch (logEx) {
        debugPrint('LocalToCloud: ⚠ Failed to record audit log: $logEx');
      }
    }
  }

  /// Saves one `emp_payroll_addition` locally in Drift first (instant and
  /// offline-safe) and then pushes it to Supabase in the background.
  static Future<bool> saveEmpPayrollAddition({
    required String id,
    String? firmId,
    String? employeeId,
    required String name,
    required double amount,
    String? category,
    String frequency = 'Monthly',
    required String startMonth,
    String? endMonth,
    bool isOngoing = false,
    String status = 'Active',
    String? description,
  }) async {
    final now = DateTime.now().toUtc();

    // paused_date is a date-only column (Postgres `date`): it holds the local
    // calendar day the item was paused on, matching the app's other date-only
    // columns. It is stamped the moment the item transitions to 'Paused'
    // (paused items are auto-deleted 14 days after this date) and cleared
    // whenever the item is saved with any other status.
    final pausedDate = status == 'Paused' ? _dateOnly(DateTime.now()) : null;

    // 1. Persist locally in Drift first — instant feedback, offline-safe.
    DateTime createdAt = now;
    bool isCreate = true;
    try {
      final db = AppDatabase.instance;
      final existingRow =
          await (db.select(db.empPayrollAdditions)
                ..where((t) => t.id.equals(id))
                ..limit(1))
              .getSingleOrNull();
      isCreate = existingRow == null;
      createdAt = existingRow?.createdAt ?? now;

      await db
          .into(db.empPayrollAdditions)
          .insertOnConflictUpdate(
            EmpPayrollAdditionsCompanion(
              id: Value(id),
              createdAt: Value(createdAt),
              updatedAt: Value(now),
              rowDeleted: const Value(false),
              firmId: Value(firmId),
              employeeId: Value(employeeId),
              name: Value(name),
              amount: Value(amount),
              category: Value(category),
              frequency: Value(frequency),
              startMonth: Value(startMonth),
              endMonth: Value(endMonth),
              isOngoing: Value(isOngoing),
              status: Value(status),
              pausedDate: Value(pausedDate),
              description: Value(description),
            ),
          );
    } catch (driftEx) {
      debugPrint(
        'LocalToCloud: ⚠ Failed to save emp_payroll_addition to Drift: $driftEx',
      );
      return false;
    }

    // 2. Push to Supabase in the background — never blocks the UI.
    unawaited(
      _pushEmpPayrollAdditionToCloud(<String, dynamic>{
        'id': id,
        'firm_id': firmId,
        'employee_id': employeeId,
        'name': name,
        'amount': amount,
        'category': category,
        'frequency': frequency,
        'start_month': startMonth,
        'end_month': endMonth,
        'is_ongoing': isOngoing,
        'status': status,
        'paused_date': _isoDate(pausedDate),
        'description': description,
        'row_deleted': false,
        'created_at': createdAt.toIso8601String(),
        'updated_at': now.toIso8601String(),
      }),
    );

    // 3. Audit log in `logs` — never blocks the UI.
    final additionAction = isCreate ? 'create' : 'update';
    unawaited(() async {
      try {
        final logData = {
          'id': const Uuid().v4(),
          'created_at': now.toIso8601String(),
          'firm_id': firmId,
          'user_id': Globals.userDetails?.id,
          'action': additionAction,
          'table_name': 'emp_payroll_addition',
          'row_id': id,
          'description': isCreate
              ? "Added payroll addition '$name' (₹$amount)"
              : "Updated payroll addition '$name' (₹$amount)",
          'source': 'local',
          'status': 'success',
          'error_message': null,
        };
        final logCompanion = _mapToCompanion('logs', logData);
        if (logCompanion != null) await _insertLocal('logs', logCompanion);
        final cloudLog = await _cloudLogs([logData]);
        if (cloudLog != null) await _supa.from('logs').insert(cloudLog);
      } catch (logEx) {
        debugPrint(
          'LocalToCloud: ⚠ Failed to record audit log for emp_payroll_addition: $logEx',
        );
      }
    }());

    return true;
  }

  /// Background Supabase push for one `emp_payroll_addition` row. Keeps the
  /// local Drift row even if the push fails — the next realtime event or app
  /// sync converges the state.
  static Future<void> _pushEmpPayrollAdditionToCloud(
    Map<String, dynamic> data,
  ) async {
    final id = data['id'] as String;
    try {
      final existing = await _supa
          .from('emp_payroll_addition')
          .select('id, created_at')
          .eq('id', id)
          .maybeSingle();
      if (existing != null) {
        // Preserve the original creation timestamp on update.
        data.remove('created_at');
        await _supa.from('emp_payroll_addition').update(data).eq('id', id);
      } else {
        await _supa.from('emp_payroll_addition').insert(data);
      }
      debugPrint(
        'LocalToCloud: ✓ Synced emp_payroll_addition ($id) to Supabase',
      );
    } catch (e) {
      debugPrint(
        'LocalToCloud: ⚠ Background sync failed for emp_payroll_addition ($id): $e',
      );
      ToastService.show(
        'Saved on this device. Could not sync to cloud',
        type: ToastType.error,
      );
    }
  }

  /// Soft-deletes one `emp_payroll_addition` on Supabase and marks it deleted in Drift.
  static Future<bool> deleteEmpPayrollAddition(String id) async {
    final now = DateTime.now().toUtc();
    try {
      await _supa
          .from('emp_payroll_addition')
          .update({'row_deleted': true, 'updated_at': now.toIso8601String()})
          .eq('id', id);

      try {
        final db = AppDatabase.instance;
        await (db.update(
          db.empPayrollAdditions,
        )..where((t) => t.id.equals(id))).write(
          EmpPayrollAdditionsCompanion(
            rowDeleted: const Value(true),
            updatedAt: Value(now),
          ),
        );
      } catch (driftEx) {
        debugPrint(
          'LocalToCloud: ⚠ Failed to soft-delete addition in Drift: $driftEx',
        );
      }
      return true;
    } catch (e) {
      debugPrint('LocalToCloud deleteEmpPayrollAddition error: $e');
      return false;
    }
  }

  /// Saves one `emp_payroll_deduction` locally in Drift first (instant and
  /// offline-safe) and then pushes it to Supabase in the background.
  static Future<bool> saveEmpPayrollDeduction({
    required String id,
    String? firmId,
    String? employeeId,
    required String name,
    required double amount,
    String? category,
    String frequency = 'Monthly',
    required String startMonth,
    String? endMonth,
    bool isOngoing = false,
    String status = 'Active',
    String? description,
  }) async {
    final now = DateTime.now().toUtc();

    // paused_date is a date-only column (Postgres `date`): it holds the local
    // calendar day the item was paused on, matching the app's other date-only
    // columns. It is stamped the moment the item transitions to 'Paused'
    // (paused items are auto-deleted 14 days after this date) and cleared
    // whenever the item is saved with any other status.
    final pausedDate = status == 'Paused' ? _dateOnly(DateTime.now()) : null;

    // 1. Persist locally in Drift first — instant feedback, offline-safe.
    DateTime createdAt = now;
    bool isCreate = true;
    try {
      final db = AppDatabase.instance;
      final existingRow =
          await (db.select(db.empPayrollDeductions)
                ..where((t) => t.id.equals(id))
                ..limit(1))
              .getSingleOrNull();
      isCreate = existingRow == null;
      createdAt = existingRow?.createdAt ?? now;

      await db
          .into(db.empPayrollDeductions)
          .insertOnConflictUpdate(
            EmpPayrollDeductionsCompanion(
              id: Value(id),
              createdAt: Value(createdAt),
              updatedAt: Value(now),
              rowDeleted: const Value(false),
              firmId: Value(firmId),
              employeeId: Value(employeeId),
              name: Value(name),
              amount: Value(amount),
              category: Value(category),
              frequency: Value(frequency),
              startMonth: Value(startMonth),
              endMonth: Value(endMonth),
              isOngoing: Value(isOngoing),
              status: Value(status),
              pausedDate: Value(pausedDate),
              description: Value(description),
            ),
          );
    } catch (driftEx) {
      debugPrint(
        'LocalToCloud: ⚠ Failed to save emp_payroll_deduction to Drift: $driftEx',
      );
      return false;
    }

    // 2. Push to Supabase in the background — never blocks the UI.
    unawaited(
      _pushEmpPayrollDeductionToCloud(<String, dynamic>{
        'id': id,
        'firm_id': firmId,
        'employee_id': employeeId,
        'name': name,
        'amount': amount,
        'category': category,
        'frequency': frequency,
        'start_month': startMonth,
        'end_month': endMonth,
        'is_ongoing': isOngoing,
        'status': status,
        'paused_date': _isoDate(pausedDate),
        'description': description,
        'row_deleted': false,
        'created_at': createdAt.toIso8601String(),
        'updated_at': now.toIso8601String(),
      }),
    );

    // 3. Audit log in `logs` — never blocks the UI.
    final deductionAction = isCreate ? 'create' : 'update';
    unawaited(() async {
      try {
        final logData = {
          'id': const Uuid().v4(),
          'created_at': now.toIso8601String(),
          'firm_id': firmId,
          'user_id': Globals.userDetails?.id,
          'action': deductionAction,
          'table_name': 'emp_payroll_deduction',
          'row_id': id,
          'description': isCreate
              ? "Added payroll deduction '$name' (₹$amount)"
              : "Updated payroll deduction '$name' (₹$amount)",
          'source': 'local',
          'status': 'success',
          'error_message': null,
        };
        final logCompanion = _mapToCompanion('logs', logData);
        if (logCompanion != null) await _insertLocal('logs', logCompanion);
        final cloudLog = await _cloudLogs([logData]);
        if (cloudLog != null) await _supa.from('logs').insert(cloudLog);
      } catch (logEx) {
        debugPrint(
          'LocalToCloud: ⚠ Failed to record audit log for emp_payroll_deduction: $logEx',
        );
      }
    }());

    return true;
  }

  /// Background Supabase push for one `emp_payroll_deduction` row. Keeps the
  /// local Drift row even if the push fails — the next realtime event or app
  /// sync converges the state.
  static Future<void> _pushEmpPayrollDeductionToCloud(
    Map<String, dynamic> data,
  ) async {
    final id = data['id'] as String;
    try {
      final existing = await _supa
          .from('emp_payroll_deduction')
          .select('id, created_at')
          .eq('id', id)
          .maybeSingle();
      if (existing != null) {
        // Preserve the original creation timestamp on update.
        data.remove('created_at');
        await _supa.from('emp_payroll_deduction').update(data).eq('id', id);
      } else {
        await _supa.from('emp_payroll_deduction').insert(data);
      }
      debugPrint(
        'LocalToCloud: ✓ Synced emp_payroll_deduction ($id) to Supabase',
      );
    } catch (e) {
      debugPrint(
        'LocalToCloud: ⚠ Background sync failed for emp_payroll_deduction ($id): $e',
      );
      ToastService.show(
        'Saved on this device. Could not sync to cloud',
        type: ToastType.error,
      );
    }
  }

  /// Soft-deletes one `emp_payroll_deduction` on Supabase and marks it deleted in Drift.
  static Future<bool> deleteEmpPayrollDeduction(String id) async {
    final now = DateTime.now().toUtc();
    try {
      await _supa
          .from('emp_payroll_deduction')
          .update({'row_deleted': true, 'updated_at': now.toIso8601String()})
          .eq('id', id);

      try {
        final db = AppDatabase.instance;
        await (db.update(
          db.empPayrollDeductions,
        )..where((t) => t.id.equals(id))).write(
          EmpPayrollDeductionsCompanion(
            rowDeleted: const Value(true),
            updatedAt: Value(now),
          ),
        );
      } catch (driftEx) {
        debugPrint(
          'LocalToCloud: ⚠ Failed to soft-delete deduction in Drift: $driftEx',
        );
      }
      return true;
    } catch (e) {
      debugPrint('LocalToCloud deleteEmpPayrollDeduction error: $e');
      return false;
    }
  }
}

/// A save was refused because the firm turned end-to-end encryption on
/// after this device last synced. Nothing was kept; the device is catching
/// up, and the same save works in a moment.
class E2eeTurnedOnException implements Exception {
  const E2eeTurnedOnException();

  @override
  String toString() =>
      'Your firm has just turned on encryption. This device is updating - '
      'please try again in a moment.';
}
