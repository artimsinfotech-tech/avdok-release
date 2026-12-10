import 'package:drift/drift.dart';

import '../database/database.dart';
import 'globals.dart';

class UserService {
  static final AppDatabase _db = AppDatabase.instance;

  /// Fetches users (employees) from local Drift DB where admin == false.
  static Future<List<AppUser>> getUsers() async {
    final firmId = Globals.firmDetails?.id;

    final query = _db.select(_db.appUsers)
      ..where((t) => t.admin.equals(false))
      ..orderBy([(t) => OrderingTerm.asc(t.name)]);

    if (firmId != null) {
      query.where((t) => t.firmId.equals(firmId));
    }

    return await query.get();
  }

  /// Provides a reactive stream of users from local Drift DB.
  static Stream<List<AppUser>> streamUsers() {
    final firmId = Globals.firmDetails?.id;

    final query = _db.select(_db.appUsers)
      ..where((t) => t.admin.equals(false) & t.terminated.equals(false))
      ..orderBy([(t) => OrderingTerm.asc(t.name)]);

    if (firmId != null) {
      query.where((t) => t.firmId.equals(firmId));
    }

    return query.watch();
  }

  /// Provides a reactive stream of all non-deleted users (including admins) from local Drift DB.
  static Stream<List<AppUser>> streamAllUsers() {
    final firmId = Globals.firmDetails?.id;

    final query = _db.select(_db.appUsers)
      ..where((t) => t.rowDeleted.equals(false))
      ..orderBy([(t) => OrderingTerm.asc(t.name)]);

    if (firmId != null) {
      query.where((t) => t.firmId.equals(firmId));
    }

    return query.watch();
  }
}
