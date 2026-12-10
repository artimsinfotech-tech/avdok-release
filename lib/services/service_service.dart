import 'package:drift/drift.dart';
import '../database/database.dart';
import 'globals.dart';

class ServiceService {
  static final AppDatabase _db = AppDatabase.instance;

  /// Provides a reactive stream of services for the current firm from local Drift DB.
  static Stream<List<Service>> streamServices() {
    final firmId = Globals.firmDetails?.id;

    final query = _db.select(_db.services)
      ..where((t) => t.rowDeleted.equals(false))
      ..orderBy([(t) => OrderingTerm.asc(t.serviceName)]);

    if (firmId != null) {
      query.where((t) => t.firmId.equals(firmId));
    }

    return query.watch();
  }
}
