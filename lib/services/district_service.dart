import 'package:drift/drift.dart';
import '../database/database.dart';

class DistrictService {
  static final AppDatabase _db = AppDatabase.instance;

  /// Provides a reactive stream of all districts from local Drift DB.
  ///
  /// Districts are global data (the `firm_id` column was removed from both
  /// Supabase and Drift), so every user of every firm sees the full list.
  static Stream<List<District>> streamDistricts() {
    final query = _db.select(_db.districts)
      ..where((t) => t.rowDeleted.equals(false))
      ..orderBy([(t) => OrderingTerm.asc(t.districtName)]);

    return query.watch();
  }
}
