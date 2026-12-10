import '../../../../database/database.dart';

/// Label of the Cases filter that lists open cases with no upcoming hearing.
const String kNoNextDateFilter = 'No Next Date';

/// Ids of the open (not Closed) cases that need a next hearing date: the case
/// has no hearing date at all, or its latest hearing date is already past.
/// A hearing today still counts as upcoming.
Set<String> caseIdsNeedingNextDate(
  Iterable<Case> cases,
  Iterable<HearingDate> hearingDates,
) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);

  final latestByCase = <String, DateTime>{};
  for (final h in hearingDates) {
    final caseId = h.caseId;
    final date = h.date;
    if (caseId == null || date == null || h.rowDeleted) continue;
    final day = DateTime(date.year, date.month, date.day);
    final current = latestByCase[caseId];
    if (current == null || day.isAfter(current)) latestByCase[caseId] = day;
  }

  return {
    for (final c in cases)
      if (c.caseStatus != 'Closed' &&
          (latestByCase[c.id] == null || latestByCase[c.id]!.isBefore(today)))
        c.id,
  };
}
