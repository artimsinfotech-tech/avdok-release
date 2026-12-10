import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../database/database.dart';
import 'package:avdok/Global/Constants/permission_keys.dart';
import '../Global/Constants/tab_bar_values.dart';
import 'globals.dart';
import 'package:avdok/services/hierarchy.dart';

class DesignationService {
  static final AppDatabase _db = AppDatabase.instance;

  /// Fetches designations from local Drift DB.
  static Future<List<DesignationData>> getDesignations() async {
    final firmId = Globals.firmDetails?.id;

    final query = _db.select(_db.designation)
      ..orderBy([(t) => OrderingTerm.asc(t.designationName)]);

    if (firmId != null) {
      query.where((t) => t.showToAll.equals(true) | t.firmId.equals(firmId));
    } else {
      query.where((t) => t.showToAll.equals(true));
    }

    return await query.get();
  }

  /// Encodes a list of tab IDs as a JSON array string for Drift storage.
  static String _encodeArray(List<String> ids) {
    if (ids.isEmpty) return '[]';
    return '[${ids.map((s) => '"$s"').join(',')}]';
  }

  /// Saves a new designation and its associated permissions.
  /// [permissions] is a `Map<String, bool>` with keys matching the 8 permission
  /// field names. When a key is true, ALL showInPermission tabs are granted
  /// that permission by default (can be fine-tuned later in the UI).
  static Future<DesignationData> saveDesignation({
    required String name,
    required List<String> reportsTo,
    required String firmId,
    required Map<String, bool> permissions,
  }) async {
    final id = const Uuid().v4();

    await _db
        .into(_db.designation)
        .insert(
          DesignationCompanion.insert(
            id: id,
            designationName: Value(name),
            reportsToIds: Value(encodeIdList(reportsTo)),
            firmId: Value(firmId),
            showToAll: const Value(false),
          ),
        );

    // Build arrays: if the permission is true, include all relevant tab IDs.
    // (The designation can refine per-tab later from the Permissions UI.)
    // We pass '[]' for false, and the caller can pre-fill with specific tabs.
    final defaultTabIds = tabBarValues
        .where((t) => t.considerDefaultPermission)
        .map((t) => t.id)
        .toList();

    // For now we just store empty arrays; the UI lets users configure per-tab.
    final permId = const Uuid().v4();
    await _db
        .into(_db.permissions)
        .insert(
          PermissionsCompanion.insert(
            id: permId,
            firmId: Value(firmId),
            dsgId: Value(id),
            // No tab_id — one row per designation, arrays hold tab IDs.
            managesApproval: Value(
              _encodeArray(
                permissions[PermissionKeys.managesApproval] == true
                    ? defaultTabIds
                    : [],
              ),
            ),
            canView: Value(
              _encodeArray(
                permissions[PermissionKeys.canView] != false
                    ? defaultTabIds
                    : [],
              ),
            ),
            canCreate: Value(
              _encodeArray(
                permissions[PermissionKeys.canCreate] != false
                    ? defaultTabIds
                    : [],
              ),
            ),
            createNeedsApproval: Value(
              _encodeArray(
                permissions[PermissionKeys.createNeedsApproval] != false
                    ? defaultTabIds
                    : [],
              ),
            ),
            canUpdate: Value(
              _encodeArray(
                permissions[PermissionKeys.canUpdate] != false
                    ? defaultTabIds
                    : [],
              ),
            ),
            updateNeedsApproval: Value(
              _encodeArray(
                permissions[PermissionKeys.updateNeedsApproval] != false
                    ? defaultTabIds
                    : [],
              ),
            ),
            canDelete: Value(
              _encodeArray(
                permissions[PermissionKeys.canDelete] == true
                    ? defaultTabIds
                    : [],
              ),
            ),
            deleteNeedsApproval: Value(
              _encodeArray(
                permissions[PermissionKeys.deleteNeedsApproval] == true
                    ? defaultTabIds
                    : [],
              ),
            ),
          ),
        );

    // Read back the inserted row.
    return await (_db.select(
      _db.designation,
    )..where((t) => t.id.equals(id))).getSingle();
  }

  /// Updates an existing designation.
  static Future<DesignationData> updateDesignation({
    required String id,
    required String name,
    required List<String> reportsTo,
    required String firmId,
  }) async {
    await (_db.update(_db.designation)..where((t) => t.id.equals(id))).write(
      DesignationCompanion(
        designationName: Value(name),
        reportsToIds: Value(encodeIdList(reportsTo)),
      ),
    );

    return await (_db.select(
      _db.designation,
    )..where((t) => t.id.equals(id))).getSingle();
  }

  /// Deletes a designation and its associated permissions.
  static Future<void> deleteDesignation(String id) async {
    await (_db.delete(_db.permissions)..where((t) => t.dsgId.equals(id))).go();
    await (_db.delete(_db.designation)..where((t) => t.id.equals(id))).go();
  }

  /// Provides a reactive stream of designations from local Drift DB.
  static Stream<List<DesignationData>> streamDesignations() {
    final firmId = Globals.firmDetails?.id;

    final query = _db.select(_db.designation)
      ..orderBy([(t) => OrderingTerm.asc(t.designationName)]);

    if (firmId != null) {
      query.where((t) => t.showToAll.equals(true) | t.firmId.equals(firmId));
    } else {
      query.where((t) => t.showToAll.equals(true));
    }

    return query.watch();
  }

  /// Provides a reactive stream of employee counts per designation.
  static Stream<Map<String, int>> streamEmployeeCounts() {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return Stream.value({});

    final query = _db.select(_db.appUsers)
      ..where((t) => t.firmId.equals(firmId));

    return query.watch().map((users) {
      final counts = <String, int>{};
      for (final user in users) {
        final dsgId = user.designationId;
        if (dsgId != null) {
          counts[dsgId] = (counts[dsgId] ?? 0) + 1;
        }
      }
      return counts;
    });
  }
}
