import 'package:drift/drift.dart';
import '../../../database/sync_to_drift_and_subscribe.dart' show SyncOnDemand;
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../Global/functions/user_permission.dart';
import '../../../database/database.dart';
import '../../../services/globals.dart';
import 'package:avdok/services/hierarchy.dart';

/// What kind of record a [GlobalSearchHit] points at.
enum GlobalSearchKind {
  caseRecord,
  task,
  hearing,
  appointment,
  invoice,
  expense,
  receipt,
  client,
}

/// One record found by [GlobalSearchData.search].
class GlobalSearchHit {
  final GlobalSearchKind kind;

  /// The record's own id.
  final String id;
  final String title;
  final String subtitle;

  /// The `tabBarValues` id of the section that shows this record.
  final String tabId;

  /// What the section should select (`SectionFocusRequest.targetId`). For a
  /// receipt this is the client whose ledger holds it.
  final String targetId;

  /// Hearings / appointments: the day to open in the calendar.
  final DateTime? date;

  const GlobalSearchHit({
    required this.kind,
    required this.id,
    required this.title,
    required this.subtitle,
    required this.tabId,
    required this.targetId,
    this.date,
  });

  IconData get icon => switch (kind) {
    GlobalSearchKind.caseRecord => Icons.gavel_rounded,
    GlobalSearchKind.task => Icons.task_alt_rounded,
    GlobalSearchKind.hearing => Icons.calendar_month_rounded,
    GlobalSearchKind.appointment => Icons.event_available_rounded,
    GlobalSearchKind.invoice => Icons.receipt_long_rounded,
    GlobalSearchKind.expense => Icons.money_off_rounded,
    GlobalSearchKind.receipt => Icons.payments_rounded,
    GlobalSearchKind.client => Icons.person_pin_rounded,
  };

  /// Section label shown before the title, e.g. "Cases".
  String get sectionLabel => switch (kind) {
    GlobalSearchKind.caseRecord => 'Cases',
    GlobalSearchKind.task => 'Pending Task',
    GlobalSearchKind.hearing => 'Hearing Date',
    GlobalSearchKind.appointment => 'Appointment',
    GlobalSearchKind.invoice => 'Invoice',
    GlobalSearchKind.expense => 'Expense',
    GlobalSearchKind.receipt => 'Receipt',
    GlobalSearchKind.client => 'Client',
  };
}

/// Searches the local database for global search.
///
/// Nothing is read until the user types (see [minQueryLength]). Every query
/// filters in SQL with a LIKE on the searched columns and returns at most
/// [perKindLimit] rows, so a search never loads a whole table. Each record
/// kind is searched only if the user can open its section, and rows are
/// narrowed with the same rules that section uses (e.g. a user without
/// "view all" on Cases only finds cases where they or their subordinates are
/// the advocate).
class GlobalSearchData {
  GlobalSearchData({AppDatabase? db}) : _db = db ?? AppDatabase.instance;

  static const int minQueryLength = 2;
  static const int perKindLimit = 5;

  /// Max clients matched by name; their ids widen the case / invoice /
  /// receipt / hearing searches to rows that only store a client id.
  static const int _clientIdLimit = 50;

  final AppDatabase _db;

  // Per-dialog caches: permission scope doesn't change while typing.
  Future<_Scope>? _scope;

  /// Drops cached permission data, e.g. after the user's permissions change.
  void resetScope() => _scope = null;

  Future<List<GlobalSearchHit>> search(
    String rawQuery,
    Set<String> visibleTabIds,
  ) async {
    final query = rawQuery.trim();
    final firmId = Globals.firmDetails?.id ?? Globals.userDetails?.firmId;
    if (query.length < minQueryLength || firmId == null) return const [];

    final scope = await (_scope ??= _loadScope(firmId));
    final pattern = '%${_escapeLike(query)}%';

    bool can(String tabId) => visibleTabIds.contains(tabId);

    final needsClientIds =
        can('cases') ||
        can('calender_hearing_date') ||
        can('accounts_invoice') ||
        can('accounts_receipts');
    final clientIds = needsClientIds
        ? await _matchingClientIds(firmId, pattern)
        : const <String>[];

    final results = await Future.wait<List<GlobalSearchHit>>([
      if (can('cases')) _searchCases(firmId, pattern, clientIds, scope),
      if (can('tasks')) _searchTasks(firmId, pattern, scope),
      if (can('calender_hearing_date'))
        _searchHearings(firmId, pattern, clientIds, scope),
      if (can('calender_appointments'))
        _searchAppointments(firmId, pattern, scope),
      if (can('accounts_invoice')) _searchInvoices(firmId, pattern, clientIds),
      if (can('accounts_expenses')) _searchExpenses(firmId, pattern),
      if (can('accounts_receipts')) _searchReceipts(firmId, pattern, clientIds),
      if (can('clients')) _searchClients(firmId, pattern),
    ]);
    return [for (final list in results) ...list];
  }

  // ── Partial sync ──────────────────────────────────────────────────────────

  /// Whether every case is on this device (small firms, or all fetched).
  /// Everything else global search shows is always local: pending tasks,
  /// hearings and appointments from today on (with their cases), and the
  /// fully synced accounts and clients.
  Future<bool> allCasesLocal() => SyncOnDemand.isComplete('cases');

  /// Asks the server for cases matching [rawQuery] that may not be on this
  /// device (older than the synced window) and stores them, so the next
  /// [search] finds them. Narrowed on the server to the cases this user may
  /// see. Returns the matching ids, or null when the server could not be
  /// asked (offline, failed); then only local cases are shown.
  Future<List<String>?> searchOlderCases(
    String rawQuery,
    Set<String> visibleTabIds,
  ) async {
    final query = rawQuery.trim();
    final firmId = Globals.firmDetails?.id ?? Globals.userDetails?.firmId;
    if (query.length < minQueryLength || firmId == null) return const [];
    if (!visibleTabIds.contains('cases')) return const [];
    final scope = await (_scope ??= _loadScope(firmId));
    return SyncOnDemand.searchCases(
      query,
      // Enough for the first results however recent the local matches are.
      limit: 25,
      advocateIds: scope.canViewAllCases ? null : scope.caseAdvocateIds,
    );
  }

  // ── Permission scope ──────────────────────────────────────────────────────

  Future<_Scope> _loadScope(String firmId) async {
    final user = Globals.userDetails;
    final userId = user?.id ?? '';
    final isAdmin = user?.admin == true || user?.adminAdvocate == true;

    // Cases (and the calendar's hearings) use the Cases "view all" right.
    var canViewAllCases = isAdmin;
    if (!canViewAllCases) {
      try {
        canViewAllCases = (await userPermission('cases')).hasCanViewAll;
      } catch (_) {}
    }

    // Without "view all", the Cases page shows cases whose advocate is the
    // user or anyone below them in the reporting chain.
    Set<String> caseAdvocateIds = const {};
    if (!canViewAllCases && userId.isNotEmpty) {
      final rows =
          await (_db.selectOnly(_db.appUsers)
                ..addColumns([_db.appUsers.id, _db.appUsers.managerIds])
                ..where(
                  _db.appUsers.firmId.equals(firmId) &
                      _db.appUsers.rowDeleted.equals(false),
                ))
              .get();
      final reports = <String, List<String>>{};
      for (final r in rows) {
        final id = r.read(_db.appUsers.id);
        if (id == null) continue;
        for (final manager in decodeIdList(r.read(_db.appUsers.managerIds))) {
          reports.putIfAbsent(manager, () => []).add(id);
        }
      }
      final ids = <String>{userId};
      final queue = [userId];
      while (queue.isNotEmpty) {
        for (final sub in reports[queue.removeLast()] ?? const <String>[]) {
          if (ids.add(sub)) queue.add(sub);
        }
      }
      caseAdvocateIds = ids;
    }

    // Calendar: only a firm admin sees every appointment; others see their
    // own and those of people who granted them access.
    final seesAllAppointments = user?.admin == true;
    Set<String> appointmentOwnerIds = const {};
    if (!seesAllAppointments && userId.isNotEmpty) {
      final rows =
          await (_db.selectOnly(_db.appointmentAccess)
                ..addColumns([_db.appointmentAccess.ownerId])
                ..where(
                  _db.appointmentAccess.accessGivenTo.equals(userId) &
                      _db.appointmentAccess.rowDeleted.equals(false),
                ))
              .get();
      appointmentOwnerIds = {
        userId,
        for (final r in rows) ?r.read(_db.appointmentAccess.ownerId),
      };
    }

    var canCreateTasks = isAdmin;
    if (!isAdmin) {
      try {
        canCreateTasks = (await userPermission('tasks')).hasCanCreate;
      } catch (_) {}
    }

    return _Scope(
      userId: userId,
      isAdmin: isAdmin,
      canViewAllCases: canViewAllCases,
      caseAdvocateIds: caseAdvocateIds,
      seesAllAppointments: seesAllAppointments,
      appointmentOwnerIds: appointmentOwnerIds,
      canCreateTasks: canCreateTasks,
    );
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  static String _escapeLike(String input) => input
      .replaceAll(r'\', r'\\')
      .replaceAll('%', r'\%')
      .replaceAll('_', r'\_');

  static Expression<bool> _like(Expression<String> column, String pattern) =>
      column.like(pattern, escapeChar: r'\');

  static final DateFormat _dateFormat = DateFormat('dd MMM yyyy');
  static final DateFormat _timeFormat = DateFormat('hh:mm a');
  static final NumberFormat _amountFormat = NumberFormat.currency(
    locale: 'en_IN',
    symbol: '₹',
    decimalDigits: 2,
  );

  static String _date(DateTime? d) =>
      d == null ? '' : _dateFormat.format(d.toLocal());

  static String _amount(double? v) => v == null ? '' : _amountFormat.format(v);

  static String _join(Iterable<String?> parts) => parts
      .where((p) => p != null && p.trim().isNotEmpty)
      .map((p) => p!.trim())
      .join(' · ');

  static DateTime _startOfToday() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  Future<List<String>> _matchingClientIds(String firmId, String pattern) async {
    final rows =
        await (_db.selectOnly(_db.clients)
              ..addColumns([_db.clients.id])
              ..where(
                _db.clients.firmId.equals(firmId) &
                    _db.clients.rowDeleted.equals(false) &
                    (_like(_db.clients.name, pattern) |
                        _like(_db.clients.refFirmName, pattern)),
              )
              ..limit(_clientIdLimit))
            .get();
    return [for (final r in rows) ?r.read(_db.clients.id)];
  }

  Future<Map<String, String>> _clientNames(Iterable<String?> ids) async {
    final wanted = {for (final id in ids) ?id};
    if (wanted.isEmpty) return const {};
    final rows =
        await (_db.selectOnly(_db.clients)
              ..addColumns([
                _db.clients.id,
                _db.clients.name,
                _db.clients.refFirmName,
                _db.clients.clientSource,
              ])
              ..where(_db.clients.id.isIn(wanted)))
            .get();
    return {
      for (final r in rows)
        r.read(_db.clients.id)!: _clientLabel(
          r.read(_db.clients.name),
          r.read(_db.clients.refFirmName),
          r.read(_db.clients.clientSource),
        ),
    };
  }

  static String _clientLabel(String? name, String? refFirm, String? source) {
    if (source == 'Referred' && (refFirm ?? '').trim().isNotEmpty) {
      return (name ?? '').trim().isEmpty ? refFirm! : '$refFirm ($name)';
    }
    return name ?? 'Unknown client';
  }

  static String _parties(Case c, Map<String, String> clientNames) {
    final applicant = clientNames[c.applicantClientId] ?? c.applicantName;
    final respondent = clientNames[c.respondentClientId] ?? c.respondentName;
    if ((applicant ?? '').isEmpty && (respondent ?? '').isEmpty) return '';
    return '${applicant ?? '—'} vs ${respondent ?? '—'}';
  }

  /// Case-text match shared by cases and hearings.
  Expression<bool> _caseMatches(String pattern, List<String> clientIds) {
    final c = _db.cases;
    return _like(c.caseNumber, pattern) |
        _like(c.cnrNumber, pattern) |
        _like(c.applicantName, pattern) |
        _like(c.respondentName, pattern) |
        (clientIds.isEmpty
            ? const Constant(false)
            : c.applicantClientId.isIn(clientIds) |
                  c.respondentClientId.isIn(clientIds));
  }

  // ── Per-kind searches ─────────────────────────────────────────────────────

  Future<List<GlobalSearchHit>> _searchCases(
    String firmId,
    String pattern,
    List<String> clientIds,
    _Scope scope,
  ) async {
    // Older cases not on this device come from [searchOlderCases].
    final c = _db.cases;
    final query = _db.select(c)
      ..where(
        (t) =>
            t.firmId.equals(firmId) &
            t.rowDeleted.equals(false) &
            _caseMatches(pattern, clientIds),
      )
      ..orderBy([(t) => OrderingTerm.desc(t.createdAt)])
      ..limit(perKindLimit);
    if (!scope.canViewAllCases) {
      if (scope.caseAdvocateIds.isEmpty) return const [];
      query.where(
        (t) =>
            t.applicantAdvocateId.isIn(scope.caseAdvocateIds) |
            t.respondentAdvocateId.isIn(scope.caseAdvocateIds),
      );
    }
    final rows = await query.get();
    final names = await _clientNames(
      rows.expand((r) => [r.applicantClientId, r.respondentClientId]),
    );
    return [
      for (final r in rows)
        GlobalSearchHit(
          kind: GlobalSearchKind.caseRecord,
          id: r.id,
          title: (r.caseNumber ?? '').trim().isNotEmpty
              ? r.caseNumber!
              : (r.cnrNumber ?? 'Case'),
          subtitle: _join([_parties(r, names), r.caseStatus]),
          tabId: 'cases',
          targetId: r.id,
        ),
    ];
  }

  /// Pending tasks only, with the Tasks page's visibility: admins see every
  /// task that isn't completed; others see tasks assigned to them that they
  /// haven't submitted, plus tasks they created (when they may create tasks)
  /// that aren't completed yet.
  Future<List<GlobalSearchHit>> _searchTasks(
    String firmId,
    String pattern,
    _Scope scope,
  ) async {
    final t = _db.appTasks;
    final a = _db.assignedTasks;

    // "Completed" = has assignees and every one of them submitted.
    final hasOpenAssignment = existsQuery(
      _db.selectOnly(a)
        ..addColumns([a.id])
        ..where(
          a.taskId.equalsExp(t.id) &
              a.rowDeleted.equals(false) &
              a.submitted.equals(false),
        ),
    );
    final hasAnyAssignment = existsQuery(
      _db.selectOnly(a)
        ..addColumns([a.id])
        ..where(a.taskId.equalsExp(t.id) & a.rowDeleted.equals(false)),
    );
    final notCompleted = hasOpenAssignment | hasAnyAssignment.not();

    Expression<bool> visible;
    if (scope.isAdmin) {
      visible = notCompleted;
    } else {
      if (scope.userId.isEmpty) return const [];
      final pendingForMe = existsQuery(
        _db.selectOnly(a)
          ..addColumns([a.id])
          ..where(
            a.taskId.equalsExp(t.id) &
                a.rowDeleted.equals(false) &
                a.assignedTo.equals(scope.userId) &
                a.pending.equals(true),
          ),
      );
      visible = scope.canCreateTasks
          ? pendingForMe |
                (t.taskCreatedBy.equals(scope.userId) & notCompleted)
          : pendingForMe;
    }

    final rows =
        await (_db.select(t)
              ..where(
                (r) =>
                    r.firmId.equals(firmId) &
                    r.rowDeleted.equals(false) &
                    (_like(r.taskType, pattern) |
                        _like(r.taskDetails, pattern)) &
                    visible,
              )
              ..orderBy([(r) => OrderingTerm.desc(r.createdAt)])
              ..limit(perKindLimit))
            .get();
    return [
      for (final r in rows)
        GlobalSearchHit(
          kind: GlobalSearchKind.task,
          id: r.id,
          title: (r.taskType ?? '').trim().isEmpty ? 'Task' : r.taskType!,
          subtitle: _join([
            r.taskDetails?.replaceAll('\n', ' '),
            if (r.dueDate != null) 'Due ${_date(r.dueDate)}',
          ]),
          tabId: 'tasks',
          targetId: r.id,
        ),
    ];
  }

  /// Hearings from today onward, with the Calendar's visibility: users without
  /// Cases "view all" see hearings of their own cases or assigned to them.
  Future<List<GlobalSearchHit>> _searchHearings(
    String firmId,
    String pattern,
    List<String> clientIds,
    _Scope scope,
  ) async {
    final h = _db.hearingDates;
    final c = _db.cases;
    final query =
        _db.select(h).join([innerJoin(c, c.id.equalsExp(h.caseId))])
          ..where(
            h.firmId.equals(firmId) &
                h.rowDeleted.equals(false) &
                h.date.isBiggerOrEqualValue(_startOfToday()) &
                (_caseMatches(pattern, clientIds) | _like(h.summary, pattern)),
          )
          ..orderBy([OrderingTerm.asc(h.date)])
          ..limit(perKindLimit);
    if (!scope.canViewAllCases) {
      if (scope.userId.isEmpty) return const [];
      query.where(
        c.applicantAdvocateId.equals(scope.userId) |
            c.respondentAdvocateId.equals(scope.userId) |
            h.assignedTo.equals(scope.userId),
      );
    }
    final rows = await query.get();
    final cases = [for (final r in rows) r.readTable(c)];
    final names = await _clientNames(
      cases.expand((r) => [r.applicantClientId, r.respondentClientId]),
    );
    return [
      for (final r in rows)
        () {
          final hearing = r.readTable(h);
          final caseRow = r.readTable(c);
          return GlobalSearchHit(
            kind: GlobalSearchKind.hearing,
            id: hearing.id,
            title: (caseRow.caseNumber ?? '').trim().isEmpty
                ? 'Hearing'
                : caseRow.caseNumber!,
            subtitle: _join([
              _date(hearing.date),
              _parties(caseRow, names),
              hearing.hearingMode,
            ]),
            tabId: 'calendar',
            targetId: hearing.id,
            date: hearing.date?.toLocal(),
          );
        }(),
    ];
  }

  /// Appointments from today onward, with the Calendar's visibility.
  Future<List<GlobalSearchHit>> _searchAppointments(
    String firmId,
    String pattern,
    _Scope scope,
  ) async {
    final query = _db.select(_db.appointments)
      ..where(
        (t) =>
            t.firmId.equals(firmId) &
            t.rowDeleted.equals(false) &
            t.appointmentDate.isBiggerOrEqualValue(_startOfToday()) &
            (_like(t.customerName, pattern) |
                _like(t.customerPhoneNumber, pattern) |
                _like(t.customerEmail, pattern) |
                _like(t.message, pattern)),
      )
      ..orderBy([
        (t) => OrderingTerm.asc(t.appointmentDate),
        (t) => OrderingTerm.asc(t.fromTime),
      ])
      ..limit(perKindLimit);
    if (!scope.seesAllAppointments) {
      if (scope.appointmentOwnerIds.isEmpty) return const [];
      query.where((t) => t.appointmentFor.isIn(scope.appointmentOwnerIds));
    }
    final rows = await query.get();
    return [
      for (final r in rows)
        GlobalSearchHit(
          kind: GlobalSearchKind.appointment,
          id: r.id,
          title: (r.customerName ?? '').trim().isEmpty
              ? 'Appointment'
              : r.customerName!,
          subtitle: _join([
            _date(r.appointmentDate),
            if (r.fromTime != null) _timeFormat.format(r.fromTime!.toLocal()),
            r.customerPhoneNumber,
          ]),
          tabId: 'calendar',
          targetId: r.id,
          date: r.appointmentDate?.toLocal(),
        ),
    ];
  }

  Future<List<GlobalSearchHit>> _searchInvoices(
    String firmId,
    String pattern,
    List<String> clientIds,
  ) async {
    final rows =
        await (_db.select(_db.invoices)
              ..where(
                (t) =>
                    t.firmId.equals(firmId) &
                    t.rowDeleted.equals(false) &
                    (_like(t.invoiceNumber, pattern) |
                        (clientIds.isEmpty
                            ? const Constant(false)
                            : t.clientId.isIn(clientIds))),
              )
              ..orderBy([(t) => OrderingTerm.desc(t.invoiceDate)])
              ..limit(perKindLimit))
            .get();
    final names = await _clientNames(rows.map((r) => r.clientId));
    return [
      for (final r in rows)
        GlobalSearchHit(
          kind: GlobalSearchKind.invoice,
          id: r.id,
          title: (r.invoiceNumber ?? '').trim().isEmpty
              ? 'Invoice'
              : r.invoiceNumber!,
          subtitle: _join([
            names[r.clientId],
            _amount(r.grandTotal),
            _date(r.invoiceDate),
          ]),
          tabId: 'accounts_invoice',
          targetId: r.id,
        ),
    ];
  }

  Future<List<GlobalSearchHit>> _searchExpenses(
    String firmId,
    String pattern,
  ) async {
    final rows =
        await (_db.select(_db.expenses)
              ..where(
                (t) =>
                    t.firmId.equals(firmId) &
                    t.rowDeleted.equals(false) &
                    (_like(t.expenceNumber, pattern) |
                        _like(t.expenceDetails, pattern)),
              )
              ..orderBy([(t) => OrderingTerm.desc(t.date)])
              ..limit(perKindLimit))
            .get();
    return [
      for (final r in rows)
        GlobalSearchHit(
          kind: GlobalSearchKind.expense,
          id: r.id,
          title: (r.expenceNumber ?? '').trim().isEmpty
              ? 'Expense'
              : r.expenceNumber!,
          subtitle: _join([
            r.expenceDetails?.replaceAll('\n', ' '),
            _amount(r.expenceAmount),
            _date(r.date),
          ]),
          tabId: 'accounts_expenses',
          targetId: r.id,
        ),
    ];
  }

  /// Receipts open the client's ledger in Accounts › Receipts.
  Future<List<GlobalSearchHit>> _searchReceipts(
    String firmId,
    String pattern,
    List<String> clientIds,
  ) async {
    final rows =
        await (_db.select(_db.receiptPayment)
              ..where(
                (t) =>
                    t.firmId.equals(firmId) &
                    t.rowDeleted.equals(false) &
                    t.clientId.isNotNull() &
                    (_like(t.paymentNumber, pattern) |
                        _like(t.summary, pattern) |
                        (clientIds.isEmpty
                            ? const Constant(false)
                            : t.clientId.isIn(clientIds))),
              )
              ..orderBy([(t) => OrderingTerm.desc(t.paymentDate)])
              ..limit(perKindLimit))
            .get();
    final names = await _clientNames(rows.map((r) => r.clientId));
    return [
      for (final r in rows)
        GlobalSearchHit(
          kind: GlobalSearchKind.receipt,
          id: r.id,
          title: (r.paymentNumber ?? '').trim().isEmpty
              ? 'Receipt'
              : r.paymentNumber!,
          subtitle: _join([
            names[r.clientId],
            _amount(r.paymentAmount),
            _date(r.paymentDate),
          ]),
          tabId: 'accounts_receipts',
          targetId: r.clientId!,
        ),
    ];
  }

  Future<List<GlobalSearchHit>> _searchClients(
    String firmId,
    String pattern,
  ) async {
    final rows =
        await (_db.select(_db.clients)
              ..where(
                (t) =>
                    t.firmId.equals(firmId) &
                    t.rowDeleted.equals(false) &
                    (_like(t.name, pattern) |
                        _like(t.refFirmName, pattern) |
                        _like(t.email, pattern) |
                        _like(t.contactNumber1, pattern) |
                        _like(t.contactNumber2, pattern)),
              )
              ..orderBy([(t) => OrderingTerm.asc(t.name)])
              ..limit(perKindLimit))
            .get();
    return [
      for (final r in rows)
        GlobalSearchHit(
          kind: GlobalSearchKind.client,
          id: r.id,
          title: _clientLabel(r.name, r.refFirmName, r.clientSource),
          subtitle: _join([r.contactNumber1, r.email]),
          tabId: 'clients',
          targetId: r.id,
        ),
    ];
  }
}

class _Scope {
  final String userId;
  final bool isAdmin;
  final bool canViewAllCases;
  final Set<String> caseAdvocateIds;
  final bool seesAllAppointments;
  final Set<String> appointmentOwnerIds;
  final bool canCreateTasks;

  const _Scope({
    required this.userId,
    required this.isAdmin,
    required this.canViewAllCases,
    required this.caseAdvocateIds,
    required this.seesAllAppointments,
    required this.appointmentOwnerIds,
    required this.canCreateTasks,
  });
}
