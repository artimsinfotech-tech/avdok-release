import 'dart:async';

import '../../../database/sync_to_drift_and_subscribe.dart';

/// Brings the hearings and appointments of the months the calendar shows onto
/// the device. The first download only holds the last six months and every
/// future date (partial sync); paging back to an older month fetches that
/// month once (with its neighbours, so a week across a month edge is whole)
/// and the calendar's streams fill in as the rows arrive. Months inside the
/// downloaded period cost nothing.
class CalendarRangeLoader {
  final Set<String> _asked = {};

  void ensureMonthOf(DateTime day) {
    final start = DateTime(day.year, day.month - 1, 1);
    final end = DateTime(day.year, day.month + 2, 1);
    final key = '${start.year}-${start.month}';
    if (!_asked.add(key)) return;
    unawaited(_ensure(key, start, end));
  }

  Future<void> _ensure(String key, DateTime start, DateTime end) async {
    final results = await Future.wait([
      SyncOnDemand.ensureRange('hearing_date', start, end),
      SyncOnDemand.ensureRange('appointments', start, end),
    ]);
    // Not complete (offline): ask again next time this month is shown
    // (SyncOnDemand also retries by itself once the connection is back).
    if (results.contains(false)) _asked.remove(key);
  }
}
