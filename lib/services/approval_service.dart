import 'package:avdok/services/e2ee/e2ee_sync.dart';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:drift/drift.dart';
import 'package:rxdart/rxdart.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../database/database.dart';
import 'globals.dart';
import 'package:avdok/services/hierarchy.dart';

class ApprovalWithUser {
  final GlobalApproval approval;
  final AppUser? actionByUser;
  final AppUser? approvedByUser;
  final AppUser? deniedByUser;

  ApprovalWithUser({
    required this.approval,
    this.actionByUser,
    this.approvedByUser,
    this.deniedByUser,
  });
}

class ApprovalService {
  static final AppDatabase _db = AppDatabase.instance;

  static Future<List<ApprovalWithUser>> _fetchApprovalsFromSupabase({
    required String status,
    required String? searchQuery,
    required bool onlySentByMe,
    required String myUserId,
    required String firmId,
    required bool isAdmin,
    required List<String> subordinateIds,
  }) async {
    final supa = Supabase.instance.client;

    var query = supa.from('global_approval').select();

    query = query.eq('firm_id', firmId);
    if (status != 'All') {
      query = query.ilike('status', status);
    }

    if (onlySentByMe) {
      query = query.eq('action_by', myUserId);
    } else {
      query = query.neq('action_by', myUserId);
      if (!isAdmin) {
        if (subordinateIds.isEmpty) {
          return [];
        }
        query = query.inFilter('action_by', subordinateIds);
      }
    }

    final response = await E2eeSync.decryptAll(
      'global_approval',
      (await query.order(
        'created_at',
        ascending: false,
      )).cast<Map<String, dynamic>>(),
    );

    // Fetch users from Drift to match
    final allUsersList = await _db.select(_db.appUsers).get();
    final userMap = {for (final u in allUsersList) u.id: u};

    final List<ApprovalWithUser> results = [];

    for (final row in response) {
      final reqName = userMap[row['action_by']]?.name?.toLowerCase() ?? '';

      // Local text search
      if (searchQuery != null && searchQuery.isNotEmpty) {
        final searchLower = searchQuery.toLowerCase();
        final desc = (row['description'] as String?)?.toLowerCase() ?? '';

        if (!desc.contains(searchLower) && !reqName.contains(searchLower)) {
          continue;
        }
      }

      final approval = GlobalApproval(
        id: row['id'] as String,
        createdAt:
            DateTime.tryParse(row['created_at']?.toString() ?? '') ??
            DateTime.now(),
        updatedAt: row['updated_at'] != null
            ? DateTime.tryParse(row['updated_at'].toString())
            : null,
        rowDeleted: row['row_deleted'] as bool? ?? false,
        description: row['description'] as String?,
        approvalType: row['approval_type'] as String?,
        status: row['status'] as String?,
        approvedBy: row['approved_by'] as String?,
        approvedDate: row['approved_date'] != null
            ? DateTime.tryParse(row['approved_date'].toString())
            : null,
        actionBy: row['action_by'] as String?,
        deniedBy: row['denied_by'] as String?,
        deniedDate: row['denied_date'] != null
            ? DateTime.tryParse(row['denied_date'].toString())
            : null,
        deniedReason: row['denied_reason'] as String?,
        firmId: row['firm_id'] as String?,
        relatedTableName: row['table_name'] as String?,
        newData: row['new_data'] is! String
            ? jsonEncode(row['new_data'])
            : row['new_data'] as String?,
        oldData: row['old_data'] is! String
            ? jsonEncode(row['old_data'])
            : row['old_data'] as String?,
        updateOrDeleteRowId: row['update_or_delete_row_id'] as String?,
      );

      results.add(
        ApprovalWithUser(
          approval: approval,
          actionByUser: userMap[row['action_by']],
          approvedByUser: userMap[row['approved_by']],
          deniedByUser: userMap[row['denied_by']],
        ),
      );
    }

    return results;
  }

  /// Provides a reactive stream of approvals joined with user details.
  static Stream<List<ApprovalWithUser>> watchApprovals({
    String? status,
    String? searchQuery,
    bool onlySentByMe = false,
  }) {
    final user = Globals.userDetails;
    final firmId = Globals.firmDetails?.id;
    if (user == null || firmId == null) return Stream.value([]);

    final myUserId = user.id;
    final myDsgId = user.designationId;
    final isAdmin = user.admin == true || user.adminAdvocate == true;

    Stream<List<String>> subordinatesStream;

    if (onlySentByMe || isAdmin) {
      subordinatesStream = Stream.value(<String>[]);
    } else {
      final designationsStream = _db.select(_db.designation).watch();
      final usersStream = _db.select(_db.appUsers).watch();

      subordinatesStream = Rx.combineLatest2(designationsStream, usersStream, (
        dsgs,
        users,
      ) {
        if (myDsgId == null) return <String>[];

        final childrenMap = <String, List<String>>{};
        for (final d in dsgs) {
          for (final parentId in d.parentIds) {
            childrenMap.putIfAbsent(parentId, () => []).add(d.id);
          }
        }

        final descendantDsgIds = <String>{};
        final queue = [myDsgId];
        while (queue.isNotEmpty) {
          final current = queue.removeAt(0);
          final children = childrenMap[current] ?? [];
          for (final child in children) {
            if (!descendantDsgIds.contains(child)) {
              descendantDsgIds.add(child);
              queue.add(child);
            }
          }
        }

        final subordinateUserIds = users
            .where(
              (u) =>
                  u.designationId != null &&
                  descendantDsgIds.contains(u.designationId!),
            )
            .map((u) => u.id)
            .toList();

        return subordinateUserIds;
      });
    }

    return subordinatesStream.switchMap((subordinateIds) {
      if (status != null &&
          status.toLowerCase() != 'pending' &&
          status != 'All') {
        // Fetch Approved/Denied directly from Supabase
        return Stream.fromFuture(
          _fetchApprovalsFromSupabase(
            status: status,
            searchQuery: searchQuery,
            onlySentByMe: onlySentByMe,
            myUserId: myUserId,
            firmId: firmId,
            isAdmin: isAdmin,
            subordinateIds: subordinateIds,
          ),
        );
      }

      final requester = _db.appUsers;
      final approver = _db.alias(_db.appUsers, 'approver');
      final denier = _db.alias(_db.appUsers, 'denier');

      final query = _db.select(_db.globalApprovals).join([
        leftOuterJoin(
          requester,
          requester.id.equalsExp(_db.globalApprovals.actionBy),
        ),
        leftOuterJoin(
          approver,
          approver.id.equalsExp(_db.globalApprovals.approvedBy),
        ),
        leftOuterJoin(
          denier,
          denier.id.equalsExp(_db.globalApprovals.deniedBy),
        ),
      ]);

      query.where(_db.globalApprovals.firmId.equals(firmId));

      if (status != null && status != 'All') {
        query.where(_db.globalApprovals.status.equals(status));
      }

      if (searchQuery != null && searchQuery.isNotEmpty) {
        final searchLower = '%${searchQuery.toLowerCase()}%';
        query.where(
          _db.globalApprovals.description.lower().like(searchLower) |
              requester.name.lower().like(searchLower),
        );
      }

      if (onlySentByMe) {
        query.where(_db.globalApprovals.actionBy.equals(myUserId));
      } else {
        // ALWAYS exclude my own requests from Received
        query.where(_db.globalApprovals.actionBy.isNotValue(myUserId));

        if (!isAdmin) {
          // Additionally restrict to subordinate users
          if (subordinateIds.isEmpty) {
            // Cannot see anyone's requests if no subordinates
            return Stream.value(<ApprovalWithUser>[]);
          }
          query.where(_db.globalApprovals.actionBy.isIn(subordinateIds));
        }
      }

      query.orderBy([OrderingTerm.desc(_db.globalApprovals.createdAt)]);

      return query.watch().map((rows) {
        return rows.map((row) {
          return ApprovalWithUser(
            approval: row.readTable(_db.globalApprovals),
            actionByUser: row.readTableOrNull(requester),
            approvedByUser: row.readTableOrNull(approver),
            deniedByUser: row.readTableOrNull(denier),
          );
        }).toList();
      });
    });
  }

  /// Provides a reactive stream of IDs that have a pending approval request.
  /// Used to lock editing on those specific rows in the UI.
  static Stream<List<String>> watchPendingApprovalIds(String tableName) {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return Stream.value([]);

    return (_db.select(_db.globalApprovals)..where(
          (t) =>
              t.firmId.equals(firmId) &
              t.relatedTableName.equals(tableName) &
              t.status.lower().equals('pending') &
              t.rowDeleted.equals(false),
        ))
        .watch()
        .map(
          (list) => list
              .map((a) => a.updateOrDeleteRowId)
              .whereType<String>()
              .toList(),
        );
  }

  /// Fetches the current row from the database using a raw SQL query.
  /// Used to display the 'Old' data pane in an Update approval request.
  static Future<Map<String, dynamic>?> fetchOldData(
    String tableName,
    String rowId,
  ) async {
    try {
      // Validate table name to prevent SQL injection (basic check)
      if (!RegExp(r'^[a-zA-Z0-9_]+$').hasMatch(tableName)) return null;

      final result = await _db
          .customSelect(
            'SELECT * FROM $tableName WHERE id = ? LIMIT 1',
            variables: [Variable.withString(rowId)],
          )
          .getSingleOrNull();

      if (result == null) return null;

      // Filter out system columns and normalize keys (remove table prefix if any, etc)
      final Map<String, dynamic> data = Map.of(result.data);
      final ignoredKeys = [
        'id',
        'firm_id',
        'created_at',
        'updated_at',
        'row_deleted',
        'entry_by',
        'action_by',
      ];

      data.removeWhere((key, value) => ignoredKeys.contains(key.toLowerCase()));
      return data;
    } catch (e) {
      debugPrint('Error fetching old data for $tableName/$rowId: $e');
      return null;
    }
  }
}
