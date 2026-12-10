import 'package:flutter/foundation.dart';

/// A request for the phone home screen to select one of its bottom-nav tabs.
///
/// On iOS / Android, Cases, Calendar and Tasks are tabs of the home screen
/// (`HomePagePhone`), not standalone pages. Notification taps therefore must
/// not push those pages on top of the navigator; they post a request here and
/// the home screen switches to the matching tab instead.
class HomeTabRequest {
  const HomeTabRequest._({
    required this.tabIndex,
    required this.id,
    this.openHearingsTab = false,
    this.openAppointmentsTab = false,
    this.calendarDate,
  });

  /// Bottom-nav indices — keep in sync with `HomePagePhone`.
  static const int dashboardTab = 0;
  static const int casesTab = 1;
  static const int calendarTab = 2;
  static const int tasksTab = 3;

  final int tabIndex;

  /// Unique per request, so the home screen can rebuild the target tab (e.g.
  /// the calendar re-reads its initial sub-tab/date) even when the same tab is
  /// requested twice in a row.
  final int id;

  /// Calendar only: select the Hearings / Appointments sub-tab.
  final bool openHearingsTab;
  final bool openAppointmentsTab;

  /// Calendar only: the day to preselect.
  final DateTime? calendarDate;

  static int _nextId = 0;

  /// The latest unconsumed request. `HomePagePhone` listens to this; if the
  /// home screen isn't built yet (cold start) it reads it once it mounts.
  static final ValueNotifier<HomeTabRequest?> pending =
      ValueNotifier<HomeTabRequest?>(null);

  static void request({
    required int tabIndex,
    bool openHearingsTab = false,
    bool openAppointmentsTab = false,
    DateTime? calendarDate,
  }) {
    pending.value = HomeTabRequest._(
      tabIndex: tabIndex,
      id: _nextId++,
      openHearingsTab: openHearingsTab,
      openAppointmentsTab: openAppointmentsTab,
      calendarDate: calendarDate,
    );
  }

  /// Marks [request] as handled, unless a newer one has already replaced it.
  static void consume(HomeTabRequest request) {
    if (identical(pending.value, request)) pending.value = null;
  }
}

/// Asks the wide-layout (web / macOS / Windows) calendar to show a particular
/// sub-tab and day, e.g. when a hearing or appointment notification is tapped.
///
/// The section itself is selected through `selectedTabId`; this only carries
/// the calendar-specific details. If the calendar isn't built yet the request
/// stays pending until it is.
class CalendarFocusRequest {
  const CalendarFocusRequest._({
    required this.id,
    required this.openHearingsTab,
    required this.openAppointmentsTab,
    required this.date,
  });

  final int id;
  final bool openHearingsTab;
  final bool openAppointmentsTab;
  final DateTime? date;

  static int _nextId = 0;

  static final ValueNotifier<CalendarFocusRequest?> pending =
      ValueNotifier<CalendarFocusRequest?>(null);

  static void request({
    bool openHearingsTab = false,
    bool openAppointmentsTab = false,
    DateTime? date,
  }) {
    pending.value = CalendarFocusRequest._(
      id: _nextId++,
      openHearingsTab: openHearingsTab,
      openAppointmentsTab: openAppointmentsTab,
      date: date,
    );
  }

  static void consume(CalendarFocusRequest request) {
    if (identical(pending.value, request)) pending.value = null;
  }
}

/// Asks a wide-layout section to open one record or option, e.g. a case,
/// task, invoice or report picked in global search.
///
/// The section itself is selected through `selectedTabId` first; the section
/// whose [tabId] matches then consumes this request and selects [targetId].
/// Every wide-layout section stays mounted (IndexedStack), but a section that
/// isn't built yet reads the pending request once it mounts.
class SectionFocusRequest {
  const SectionFocusRequest._({
    required this.id,
    required this.tabId,
    required this.targetId,
  });

  final int id;

  /// The `tabBarValues` id of the section that should handle this request.
  final String tabId;

  /// What to open in that section: a record id (case, task, invoice, expense,
  /// client) or a report id.
  final String targetId;

  static int _nextId = 0;

  static final ValueNotifier<SectionFocusRequest?> pending =
      ValueNotifier<SectionFocusRequest?>(null);

  static void request({required String tabId, required String targetId}) {
    pending.value = SectionFocusRequest._(
      id: _nextId++,
      tabId: tabId,
      targetId: targetId,
    );
  }

  /// Returns the pending request for [tabId] and marks it handled, or null if
  /// the pending request (if any) is for another section.
  static SectionFocusRequest? take(String tabId) {
    final request = pending.value;
    if (request == null || request.tabId != tabId) return null;
    pending.value = null;
    return request;
  }
}

/// Asks the Cases section to apply a status filter, e.g. the dashboard's
/// "next hearing date not assigned" card opening Cases on the No Next Date
/// filter. The section itself is selected separately (`selectedTabId` on wide
/// layouts, the bottom-nav index on phones). The Cases page consumes the
/// request when it is built, or as soon as it is posted if already mounted.
class CasesFilterRequest {
  static final ValueNotifier<String?> pending = ValueNotifier<String?>(null);

  static void request(String filter) => pending.value = filter;

  /// Returns the pending filter and marks it handled.
  static String? take() {
    final filter = pending.value;
    pending.value = null;
    return filter;
  }
}
