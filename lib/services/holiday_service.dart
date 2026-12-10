import 'package:drift/drift.dart';

import '../database/database.dart';
import 'globals.dart';

/// Reads the firm's `holiday_list` rows from the local Drift DB.
class HolidayService {
  static final AppDatabase _db = AppDatabase.instance;

  /// Date-only ISO8601 key used to index holidays/records by day.
  static String dateKey(DateTime date) =>
      DateTime(date.year, date.month, date.day).toIso8601String();

  /// Live list of the firm's holidays, oldest first.
  static Stream<List<HolidayList>> streamHolidays() {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return Stream.value(const <HolidayList>[]);

    final query = _db.select(_db.holidayLists)
      ..where((t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false))
      ..orderBy([(t) => OrderingTerm.asc(t.holidayDate)]);

    return query.watch();
  }

  /// Live map of `dateKey` → holiday name for the firm.
  static Stream<Map<String, String>> streamHolidayNamesByDate() {
    return streamHolidays().map((rows) {
      final map = <String, String>{};
      for (final row in rows) {
        final date = row.holidayDate;
        if (date == null) continue;
        map[dateKey(date)] = row.holidayDetails ?? 'Holiday';
      }
      return map;
    });
  }
}
