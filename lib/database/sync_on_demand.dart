part of 'sync_to_drift_and_subscribe.dart';

/// Brings rows of the partly-downloaded tables onto the device when a screen
/// needs them (see [SyncToDriftAndSubscribe.scopedTables]).
///
/// A full download keeps only the rows in scope: open, recent, or linked to
/// such a row. Anything else - an old month in the calendar, an old case with
/// its hearings, older attendance - is fetched
/// here first and then read from Drift exactly like the rest, so screens and
/// reports keep their local queries.
///
/// Why a fetched range stays complete without being fetched again: nothing
/// is ever evicted from the device, and every later insert, change or
/// deletion of a row is recent, so realtime or the incremental pull delivers
/// it. The record of what was fetched ([SyncCoverages]) is wiped together
/// with the data by `clearAllTables`.
///
/// Every `ensure…` returns true when the local rows are complete for the
/// request, false when they may not be (offline, or the fetch failed): the
/// caller then shows what is on the device and says so.
class SyncOnDemand {
  SyncOnDemand._();

  static AppDatabase get _db => SyncToDriftAndSubscribe._db;
  static SupabaseClient get _supa => SyncToDriftAndSubscribe._supa;

  static const _timeout = Duration(seconds: 60);

  /// Date column each scoped table's period rules are about.
  static const rangeColumns = <String, String>{
    'hearing_date': 'date',
    'appointments': 'appointment_date',
    'attendance': 'date',
    // Not a scope rule: the Cases list of a large firm loads cases by age.
    'cases': 'created_at',
  };

  /// Child rows that always travel with their parent: every hearing of a
  /// case on the device, every assignment of a task.
  static const _childTable = <String, ({String table, String column})>{
    'cases': (table: 'hearing_date', column: 'case_id'),
    'tasks': (table: 'assigned_task', column: 'task_id'),
  };

  /// Requests in flight, so two screens asking for the same thing share one
  /// fetch.
  static final Map<String, Future<bool>> _inFlight = {};

  // ──────────────────────────────────────────────────────────────
  //  Scope bounds
  // ──────────────────────────────────────────────────────────────

  /// First calendar day from which every row of [table] (by its
  /// [rangeColumns] column) is on this device, or null when unknown.
  ///
  /// Taken from the bounds the server used for the full download (stored in
  /// [Globals.syncScopeBounds]), one day later than the server's own bound
  /// because the server adds one day of margin. A device whose data predates
  /// partial sync has everything: the stored bound is then 1970.
  static DateTime? scopeStart(String table) {
    final bounds = Globals.syncScopeBounds;
    if (bounds == null) return null;
    final key = switch (table) {
      'hearing_date' || 'appointments' => 'activity_from',
      'attendance' => 'attendance_from',
      _ => null,
    };
    if (key == null) return null;
    final raw = bounds[key];
    final parsed = raw is String ? DateTime.tryParse(raw) : null;
    if (parsed == null) return null;
    return _day(parsed).add(const Duration(days: 1));
  }

  /// Calendar day of [d] as a UTC midnight (time and zone dropped).
  static DateTime _day(DateTime d) => DateTime.utc(d.year, d.month, d.day);

  static String _ymd(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  // ──────────────────────────────────────────────────────────────
  //  Public API
  // ──────────────────────────────────────────────────────────────

  /// Every row of [table] whose date (see [rangeColumns]) falls on a calendar
  /// day from [from] up to (not including) [toExclusive]. Pass null for an
  /// open end. Ranges inside the downloaded scope cost nothing.
  static Future<bool> ensureRange(
    String table,
    DateTime? from,
    DateTime? toExclusive,
  ) async {
    final column = rangeColumns[table];
    if (column == null) {
      throw ArgumentError.value(table, 'table', 'has no date range');
    }
    final fromDay = from == null ? null : _day(from);
    final toDay = toExclusive == null ? null : _day(toExclusive);
    if (toDay != null && fromDay != null && !toDay.isAfter(fromDay)) {
      return true;
    }
    final start = scopeStart(table);
    if (start != null && fromDay != null && !fromDay.isBefore(start)) {
      return true;
    }
    // Only the part before the scope needs fetching.
    final fetchTo = start == null
        ? toDay
        : (toDay == null || toDay.isAfter(start) ? start : toDay);
    final key =
        'range|$table|${fromDay == null ? '' : _ymd(fromDay)}|'
        '${fetchTo == null ? '' : _ymd(fetchTo)}';
    return _once(key, () => _rangeCovered(table, fromDay, fetchTo), () async {
      // One extra day each side: dates are saved at UTC midnight by some
      // paths and at India midnight by others.
      var query = _supa.from(table).select().eq('firm_id', _firmId());
      if (fromDay != null) {
        query = query.gte(
          column,
          _boundValue(table, fromDay.subtract(const Duration(days: 1))),
        );
      }
      if (fetchTo != null) {
        query = query.lt(
          column,
          _boundValue(table, fetchTo.add(const Duration(days: 1))),
        );
      }
      await _fetchInto(table, query);
    });
  }

  /// Every row of [table] whose [column] equals [value] (for example all
  /// attendance of one employee, all hearings of one case).
  static Future<bool> ensureWhere(String table, String column, String value) {
    if (value.isEmpty) return Future.value(true);
    final key = 'eq|$table|$column|$value';
    return _once(
      key,
      () async => await _isCovered(key) || await _isCovered('all|$table'),
      () => _fetchInto(
        table,
        _supa.from(table).select().eq('firm_id', _firmId()).eq(column, value),
      ),
    );
  }

  /// Every row of [table] (for example all tasks, for the full task list).
  /// All cases bring all hearings, all tasks all assignments.
  static Future<bool> ensureAll(String table) {
    final key = 'all|$table';
    return _once(key, () => _isCovered(key), () async {
      await _fetchInto(
        table,
        _supa.from(table).select().eq('firm_id', _firmId()),
        withChildren: false,
      );
      final child = _childTable[table];
      if (child != null && !await ensureAll(child.table)) {
        throw StateError('${child.table} could not be fetched');
      }
    });
  }

  /// Records every partly synced table as complete on the device (it was
  /// downloaded whole: an older backend, or data from before partial sync).
  static Future<void> markAllComplete() async {
    for (final table in SyncToDriftAndSubscribe.scopedTables) {
      await _markCovered('all|$table');
    }
  }

  /// Tables a screen may hold completely when they are small: fetched whole
  /// once when the firm has at most this many rows; above it, screens work
  /// with periods and server totals instead.
  static const smallTableLimit = 5000;

  /// Whether every row of [table] is on the device (fetched whole before).
  static Future<bool> isComplete(String table) => _isCovered('all|$table');

  /// Makes [table] complete on the device when the firm has at most [limit]
  /// rows of it. True when complete; false for a larger firm, or when
  /// offline before it was ever completed.
  static Future<bool> ensureAllIfSmall(
    String table, {
    int limit = smallTableLimit,
  }) async {
    if (await isComplete(table)) return true;
    final count = await serverCount(table);
    if (count == null || count > limit) return false;
    return ensureAll(table);
  }

  // ──────────────────────────────────────────────────────────────
  //  Older cases, newest first (the Cases list of a large firm)
  // ──────────────────────────────────────────────────────────────

  static const _olderCasesKey = 'since|cases|created_at';

  /// Every case created at or after this moment is on the device: the first
  /// download holds every case created in the last six months, and
  /// [loadOlderCases] moves the moment back. Null when unknown.
  static Future<DateTime?> casesCompleteSince() async {
    if (await isComplete('cases')) return DateTime.utc(1970);
    final row = await (_db.select(
      _db.syncCoverages,
    )..where((t) => t.key.equals(_olderCasesKey))).getSingleOrNull();
    if (row != null) return row.fetchedAt.toUtc();
    final raw = Globals.syncScopeBounds?['activity_from'];
    final parsed = raw is String ? DateTime.tryParse(raw) : null;
    // A case created after the bound was also updated after it.
    return parsed?.toUtc().add(const Duration(days: 1));
  }

  static Future<bool>? _olderCasesRunning;

  /// Brings the next [pageSize] older cases (with all their hearings) onto
  /// the device. False when offline or the fetch failed. Once the oldest case
  /// is reached the cases table is complete ([isComplete]).
  static Future<bool> loadOlderCases({int pageSize = 300}) =>
      _olderCasesRunning ??= _loadOlderCases(
        pageSize,
      ).whenComplete(() => _olderCasesRunning = null);

  static Future<bool> _loadOlderCases(int pageSize) async {
    if (await isComplete('cases')) return true;
    if (!Globals.internet.value) return false;
    try {
      final since = await casesCompleteSince();
      var query = _supa
          .from('cases')
          .select()
          .eq('firm_id', _firmId())
          .eq('row_deleted', false);
      if (since != null) {
        query = query.lt('created_at', since.toIso8601String());
      }
      final rows = await query
          .order('created_at', ascending: false)
          .order('id')
          .limit(pageSize)
          .timeout(_timeout);
      await _store('cases', rows);
      if (rows.length < pageSize) {
        await _markCovered('all|cases');
        return true;
      }
      // Cases created at the same moment as the last one may continue past
      // the page: take them all, so the new bound leaves none behind.
      final last = rows.last['created_at'] as String;
      final ties = await _supa
          .from('cases')
          .select()
          .eq('firm_id', _firmId())
          .eq('row_deleted', false)
          .eq('created_at', last)
          .timeout(_timeout);
      await _store('cases', ties);
      // Saved to the second: round up, so the next page starts no later than
      // this one ended (a re-fetched row is skipped, a missed one would be
      // lost).
      final oldest = DateTime.parse(last).toUtc();
      final bound = DateTime.fromMicrosecondsSinceEpoch(
        ((oldest.microsecondsSinceEpoch + 999999) ~/ 1000000) * 1000000,
        isUtc: true,
      );
      await _db
          .into(_db.syncCoverages)
          .insertOnConflictUpdate(
            SyncCoveragesCompanion.insert(
              key: _olderCasesKey,
              fetchedAt: bound,
            ),
          );
      return true;
    } catch (e) {
      debugPrint('SyncOnDemand: loadOlderCases failed: $e');
      return false;
    }
  }

  // ──────────────────────────────────────────────────────────────
  //  Case statistics and search (server side, for large firms)
  // ──────────────────────────────────────────────────────────────

  /// The firm's real case totals, narrowed to cases one of [advocateIds] is
  /// an advocate on (null: all). Null when it cannot be asked.
  static Future<({int total, int ongoing, int closed})?> serverCaseCounts(
    Iterable<String>? advocateIds,
  ) async {
    if (!Globals.internet.value) return null;
    try {
      final res = await _supa
          .rpc<List<dynamic>>(
            'case_counts',
            params: {'p_advocate_ids': advocateIds?.toList()},
          )
          .timeout(const Duration(seconds: 20));
      if (res.isEmpty) return null;
      final row = res.first as Map;
      int n(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
      return (
        total: n(row['total']),
        ongoing: n(row['ongoing']),
        closed: n(row['closed']),
      );
    } catch (e) {
      debugPrint('SyncOnDemand: case_counts failed: $e');
      return null;
    }
  }

  /// Ongoing cases without a hearing today or later (the "No next date"
  /// rule), brought onto the device with their hearings. Null when it
  /// cannot be asked.
  static Future<Set<String>?> casesNeedingNextDate(
    Iterable<String>? advocateIds,
  ) async {
    if (!Globals.internet.value) return null;
    try {
      final res = await _supa
          .rpc<List<dynamic>>(
            'case_ids_needing_next_date',
            params: {'p_advocate_ids': advocateIds?.toList()},
          )
          .timeout(const Duration(seconds: 30));
      final ids = {for (final id in res) '$id'};
      if (!await ensureRows('cases', ids)) return null;
      return ids;
    } catch (e) {
      debugPrint('SyncOnDemand: case_ids_needing_next_date failed: $e');
      return null;
    }
  }

  /// Cases matching [query] on the server (number, CNR, diary number, party
  /// or client names), brought onto the device with their hearings, newest
  /// first. Null when it cannot be asked.
  ///
  /// [advocateIds] narrows to cases of those advocates ON THE SERVER, for a
  /// user without Cases "view all": otherwise the firm's newest matches fill
  /// [limit] and that user's own older cases are never brought.
  static Future<List<String>?> searchCases(
    String query, {
    int limit = 100,
    Set<String>? advocateIds,
  }) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    if (advocateIds != null && advocateIds.isEmpty) return const [];
    if (!Globals.internet.value) return null;
    try {
      List<dynamic> res;
      final scoped = _scopedCaseSearch
          ? await _caseSearchParams(q, limit, advocateIds)
          : null;
      try {
        res = scoped == null
            ? await _legacyCaseSearch(q, limit)
            : await _supa
                  .rpc<List<dynamic>>('search_case_ids_scoped', params: scoped)
                  .timeout(const Duration(seconds: 20));
      } on PostgrestException catch (e) {
        // Server without the scoped search yet: the older one (firm-wide).
        if (e.code != 'PGRST202' && e.code != '42883') rethrow;
        _scopedCaseSearch = false;
        res = await _legacyCaseSearch(q, limit);
      }
      final ids = [for (final id in res) '$id'];
      if (!await ensureRows('cases', ids)) return null;
      return ids;
    } catch (e) {
      debugPrint('SyncOnDemand: case search failed: $e');
      return null;
    }
  }

  /// False once the server turned out not to have `search_case_ids_scoped`.
  static bool _scopedCaseSearch = true;

  /// Parameters of `search_case_ids_scoped` for [q]. For an encrypted firm
  /// the query text never leaves the device: it is sent as keyed search
  /// tokens (matched against the cases' `search_tokens`). Clients whose name
  /// or referring firm matches are looked up locally (every client is on the
  /// device), the same rule global search and the Cases page use.
  static Future<Map<String, dynamic>> _caseSearchParams(
    String q,
    int limit,
    Set<String>? advocateIds,
  ) async {
    final ring = E2ee.keyring;
    final encrypted = E2eeSync.encryptWrites && ring != null;
    return {
      'p_query': encrypted ? null : q,
      'p_tokens': encrypted
          ? await E2eeSearch.queryTokens(ring.searchKey, q)
          : const <String>[],
      'p_client_ids': await _localClientIdsMatching(q),
      'p_advocate_ids': advocateIds?.toList(),
      'p_limit': limit,
    };
  }

  @visibleForTesting
  static Future<Map<String, dynamic>> debugCaseSearchParams(
    String q, {
    int limit = 100,
    Set<String>? advocateIds,
  }) => _caseSearchParams(q, limit, advocateIds);

  /// The older, firm-wide search (servers without the scoped one).
  static Future<List<dynamic>> _legacyCaseSearch(String q, int limit) async {
    final ring = E2ee.keyring;
    final encrypted = E2eeSync.encryptWrites && ring != null;
    return _supa
        .rpc<List<dynamic>>(
          'search_case_ids',
          params: encrypted
              ? {
                  'p_query': null,
                  'p_limit': limit,
                  'p_tokens': await E2eeSearch.queryTokens(ring.searchKey, q),
                  'p_client_ids': await _localClientIdsMatching(q),
                }
              : {'p_query': q, 'p_limit': limit},
        )
        .timeout(const Duration(seconds: 20));
  }

  /// Ids of the firm's clients whose name or referring firm contains [q].
  static Future<List<String>> _localClientIdsMatching(String q) async {
    final pattern =
        '%${q.replaceAll(r'\', r'\\').replaceAll('%', r'\%').replaceAll('_', r'\_')}%';
    final c = _db.clients;
    final rows =
        await (_db.selectOnly(c)
              ..addColumns([c.id])
              ..where(
                c.rowDeleted.equals(false) &
                    (c.name.like(pattern, escapeChar: r'\') |
                        c.refFirmName.like(pattern, escapeChar: r'\')),
              )
              ..limit(200))
            .get();
    return [for (final r in rows) ?r.read(c.id)];
  }

  /// The rows of [table] with these [ids], with their parents. Rows already on
  /// the device are kept as they are (sync keeps them current).
  static Future<bool> ensureRows(String table, Iterable<String?> ids) async {
    final wanted = {
      for (final id in ids)
        if (id != null && id.isNotEmpty) id,
    };
    if (wanted.isEmpty) return true;
    final missing = wanted.difference(await _localIds(table, wanted));
    if (missing.isEmpty) return true;
    if (!Globals.internet.value) return false;
    try {
      await _fetchByIds(table, missing);
      return true;
    } catch (e) {
      debugPrint('SyncOnDemand: ensureRows($table) failed: $e');
      return false;
    }
  }

  /// A case with everything its screen shows: its hearings and its tasks
  /// (with their assignments).
  static Future<bool> ensureCase(String caseId) async {
    final results = await Future.wait([
      ensureRows('cases', [caseId]),
      ensureWhere('hearing_date', 'case_id', caseId),
      ensureWhere('tasks', 'case_id', caseId),
    ]);
    return results.every((ok) => ok);
  }

  /// Every case [clientId] is a party to (as applicant or respondent).
  static Future<bool> ensureClientCases(String clientId) async {
    final results = await Future.wait([
      ensureWhere('cases', 'applicant_client_id', clientId),
      ensureWhere('cases', 'respondent_client_id', clientId),
    ]);
    return results.every((ok) => ok);
  }

  /// [columns] of every live row of [table] on the server, read without
  /// storing them (a whole-firm check such as import duplicates). Null when
  /// it cannot be read.
  static Future<List<Map<String, dynamic>>?> serverColumns(
    String table,
    String columns,
  ) async {
    if (!Globals.internet.value) return null;
    try {
      // Encrypted columns are decrypted here: fetch the id they are bound
      // to as well.
      final spec = E2eeFields.tables[table];
      final wanted = columns.split(',').map((c) => c.trim()).toSet();
      final encrypted =
          spec != null &&
          E2eeSync.encryptWrites &&
          wanted.any(spec.encrypted.contains);
      final select = encrypted ? '$columns,id' : columns;
      final rows = <Map<String, dynamic>>[];
      await for (final batch in SyncToDriftAndSubscribe._pagedBatches(
        _supa
            .from(table)
            .select(select)
            .eq('firm_id', _firmId())
            .eq('row_deleted', false),
      )) {
        rows.addAll(encrypted ? await E2eeSync.decryptAll(table, batch) : batch);
      }
      return rows;
    } catch (e) {
      debugPrint('SyncOnDemand: serverColumns($table) failed: $e');
      return null;
    }
  }

  /// Exact number of live rows of [table] on the server (dated from [from]
  /// to [toExclusive] when given), or null when it cannot be asked. Counts
  /// and plan limits must not be taken from a partial local copy.
  static Future<int?> serverCount(
    String table, {
    DateTime? from,
    DateTime? toExclusive,
  }) async {
    if (!Globals.internet.value) return null;
    try {
      final res = await _supa
          .rpc<dynamic>(
            'sync_count',
            params: {
              'p_table': table,
              'p_from': from?.toUtc().toIso8601String(),
              'p_to': toExclusive?.toUtc().toIso8601String(),
            },
          )
          .timeout(const Duration(seconds: 20));
      if (res is int) return res;
      if (res is num) return res.toInt();
      return int.tryParse('$res');
    } catch (e) {
      debugPrint('SyncOnDemand: serverCount($table) failed: $e');
      return null;
    }
  }

  // ──────────────────────────────────────────────────────────────
  //  Parents
  // ──────────────────────────────────────────────────────────────

  /// Ids of [rows] of [table] that are already on the device, for tables
  /// whose new rows need their children fetched ([afterRemoteRows]); null
  /// for other tables.
  static Future<Set<String>?> localIdsBefore(
    String table,
    List<Map<String, dynamic>> rows,
  ) async {
    if (!_childTable.containsKey(table)) return null;
    return _localIds(table, rows.map((r) => r['id'] as String));
  }

  /// After sync or realtime wrote [rows] of [table]: their parents must be on
  /// the device, and a case or task that was not on it before
  /// ([localBefore], from [localIdsBefore]) brings all its hearings or
  /// assignments - an old case edited today must not show without its
  /// hearing history. Throws when a fetch fails (see [hydrateParents]).
  static Future<void> afterRemoteRows(
    String table,
    List<Map<String, dynamic>> rows,
    Set<String>? localBefore,
  ) async {
    await hydrateParents(table, rows);
    final child = _childTable[table];
    if (child == null || localBefore == null) return;
    final added = [
      for (final r in rows)
        if (r['row_deleted'] != true && !localBefore.contains(r['id']))
          r['id'] as String,
    ];
    for (var i = 0; i < added.length; i += 100) {
      final chunk = added.sublist(i, math.min(i + 100, added.length));
      await for (final batch in SyncToDriftAndSubscribe._pagedBatches(
        _supa.from(child.table).select().inFilter(child.column, chunk),
      )) {
        await _store(child.table, batch);
      }
    }
  }

  /// Makes sure the parents of these [rows] of [table] are on the device: a
  /// hearing's or task's case, an assignment's task. Throws when a fetch fails, so an incremental sync is retried
  /// instead of moving its watermark past a child whose parent is missing.
  static Future<void> hydrateParents(
    String table,
    List<Map<String, dynamic>> rows,
  ) async {
    final live = rows.where((r) => r['row_deleted'] != true);
    final Set<String> ids;
    final String parent;
    switch (table) {
      case 'hearing_date':
      case 'tasks':
        parent = 'cases';
        ids = {for (final r in live) ?r['case_id'] as String?};
      case 'assigned_task':
        parent = 'tasks';
        ids = {for (final r in live) ?r['task_id'] as String?};
      default:
        return;
    }
    ids.removeWhere((id) => id.isEmpty);
    if (ids.isEmpty) return;
    final missing = ids.difference(await _localIds(parent, ids));
    if (missing.isEmpty) return;
    await _fetchByIds(parent, missing);
  }

  // ──────────────────────────────────────────────────────────────
  //  Internals
  // ──────────────────────────────────────────────────────────────

  static String _firmId() {
    final firmId = Globals.firmDetails?.id ?? Globals.userDetails?.firmId;
    if (firmId == null) throw StateError('No firm');
    return firmId;
  }

  /// Runs [fetch] once per [key] at a time. True right away when [covered]
  /// says the rows are already complete; false when offline or failed.
  static Future<bool> _once(
    String key,
    Future<bool> Function() covered,
    Future<void> Function() fetch,
  ) {
    final running = _inFlight[key];
    if (running != null) return running;
    final future = () async {
      try {
        if (await covered()) return true;
        if (!Globals.internet.value) {
          _retryWhenOnline(key, () => _once(key, covered, fetch));
          return false;
        }
        await fetch();
        await _markCovered(key);
        return true;
      } catch (e) {
        debugPrint('SyncOnDemand: $key failed: $e');
        _retryWhenOnline(key, () => _once(key, covered, fetch));
        return false;
      } finally {
        _inFlight.remove(key);
      }
    }();
    _inFlight[key] = future;
    return future;
  }

  /// Fetches that could not run (offline, or failed), redone once the
  /// connection is back, so a screen opened offline fills in by itself.
  static final Map<String, Future<bool> Function()> _retries = {};
  static bool _listeningForInternet = false;

  static void _retryWhenOnline(String key, Future<bool> Function() retry) {
    _retries[key] = retry;
    if (_listeningForInternet) return;
    _listeningForInternet = true;
    Globals.internet.addListener(_onInternetChanged);
  }

  /// Forgets pending retries; called when the local data is wiped.
  static void reset() => _retries.clear();

  @visibleForTesting
  static int get pendingRetries => _retries.length;

  static void _onInternetChanged() {
    if (!Globals.internet.value || _retries.isEmpty) return;
    final pending = Map.of(_retries);
    _retries.clear();
    for (final retry in pending.values) {
      // Failures register themselves again; nothing to handle here.
      unawaited(retry());
    }
  }

  /// [stream], started only once [ensure] has finished, so a screen never
  /// shows (or exports) totals of a half-fetched table. When [ensure] could
  /// not complete (offline), the local rows are shown anyway - the best
  /// there is - and the screen fills in when the connection returns.
  ///
  /// Like the drift query streams it wraps, the result may be listened to
  /// more than once; [ensure] runs once for all listeners.
  static Stream<T> afterEnsure<T>(
    Future<bool> ensure,
    Stream<T> Function() stream,
  ) => Stream<T>.multi((controller) {
    controller
        .addStream(Stream.fromFuture(ensure).asyncExpand((_) => stream()))
        .whenComplete(controller.close);
  });

  /// A `timestamptz` bound at UTC midnight, or a plain date for date columns.
  static String _boundValue(String table, DateTime day) =>
      table == 'attendance' ? _ymd(day) : day.toIso8601String();

  static Future<bool> _isCovered(String key) async {
    final row = await (_db.select(
      _db.syncCoverages,
    )..where((t) => t.key.equals(key))).getSingleOrNull();
    return row != null;
  }

  /// Whether an earlier range fetch of [table] already covers [from, to).
  static Future<bool> _rangeCovered(
    String table,
    DateTime? from,
    DateTime? to,
  ) async {
    if (await _isCovered('all|$table')) return true;
    final rows = await (_db.select(
      _db.syncCoverages,
    )..where((t) => t.key.like('range|$table|%'))).get();
    for (final r in rows) {
      final parts = r.key.split('|');
      if (parts.length != 4) continue;
      final f = parts[2].isEmpty
          ? null
          : DateTime.tryParse('${parts[2]}T00:00:00Z');
      final t = parts[3].isEmpty
          ? null
          : DateTime.tryParse('${parts[3]}T00:00:00Z');
      final startsOk = f == null || (from != null && !from.isBefore(f));
      final endsOk = t == null || (to != null && !to.isAfter(t));
      if (startsOk && endsOk) return true;
    }
    return false;
  }

  static Future<void> _markCovered(String key) async {
    await _db
        .into(_db.syncCoverages)
        .insertOnConflictUpdate(
          SyncCoveragesCompanion.insert(key: key, fetchedAt: DateTime.now()),
        );
  }

  /// Ids among [ids] that are on the device.
  static Future<Set<String>> _localIds(
    String table,
    Iterable<String> ids,
  ) async {
    if (!SyncToDriftAndSubscribe.scopedTables.contains(table)) {
      throw ArgumentError.value(table, 'table');
    }
    final list = ids.toSet().toList();
    final found = <String>{};
    for (var i = 0; i < list.length; i += 500) {
      final chunk = list.sublist(i, math.min(i + 500, list.length));
      final rows = await _db
          .customSelect(
            'SELECT id FROM "$table" WHERE id IN '
            '(${List.filled(chunk.length, '?').join(',')})',
            variables: [for (final id in chunk) Variable.withString(id)],
          )
          .get();
      found.addAll(rows.map((r) => r.read<String>('id')));
    }
    return found;
  }

  /// Fetches [ids] of [table] (in chunks short enough for a URL) and adds
  /// the ones missing locally, with their parents.
  static Future<void> _fetchByIds(String table, Set<String> ids) async {
    final list = ids.toList();
    for (var i = 0; i < list.length; i += 100) {
      final chunk = list.sublist(i, math.min(i + 100, list.length));
      final rows = await _supa
          .from(table)
          .select()
          .inFilter('id', chunk)
          .timeout(_timeout);
      await _store(table, rows);
    }
  }

  /// Pulls every page of [query] and adds the rows missing locally.
  static Future<void> _fetchInto(
    String table,
    PostgrestFilterBuilder<List<Map<String, dynamic>>> query, {
    bool withChildren = true,
  }) async {
    await for (final batch in SyncToDriftAndSubscribe._pagedBatches(query)) {
      await _store(table, batch, withChildren: withChildren);
    }
  }

  /// Adds the live [rows] that are not on the device yet, then their parents
  /// and (unless [withChildren] is false because the caller fetches the
  /// whole child table) their children: all hearings of a new case, all
  /// assignments of a new task.
  static Future<void> _store(
    String table,
    List<Map<String, dynamic>> rows, {
    bool withChildren = true,
  }) async {
    final live = [
      for (final r in rows)
        if (r['row_deleted'] != true) r,
    ];
    if (live.isEmpty) return;
    final added = <String>[];
    // Check and insert in one transaction: a row that realtime or a sync
    // wrote meanwhile is newer than this copy and must not be overwritten.
    await _db.transaction(() async {
      final have = await _localIds(table, live.map((r) => r['id'] as String));
      for (final row in live) {
        final id = row['id'] as String;
        if (have.contains(id)) continue;
        await _apply(table, row);
        added.add(id);
      }
    });
    await hydrateParents(table, live);
    final child = _childTable[table];
    if (!withChildren || child == null || added.isEmpty) return;
    for (var i = 0; i < added.length; i += 100) {
      final chunk = added.sublist(i, math.min(i + 100, added.length));
      await for (final batch in SyncToDriftAndSubscribe._pagedBatches(
        _supa.from(child.table).select().inFilter(child.column, chunk),
      )) {
        await _store(child.table, batch);
      }
    }
  }

  static Future<void> _apply(String table, Map<String, dynamic> row) {
    return switch (table) {
      'cases' => SyncToDriftAndSubscribe._upsertCase(row),
      'hearing_date' => SyncToDriftAndSubscribe._upsertHearingDate(row),
      'tasks' => SyncToDriftAndSubscribe._upsertAppTask(row),
      'assigned_task' => SyncToDriftAndSubscribe._upsertAssignedTask(row),
      'appointments' => SyncToDriftAndSubscribe._upsertAppointment(row),
      'attendance' => SyncToDriftAndSubscribe._upsertAttendance(row),
      _ => throw ArgumentError.value(table, 'table'),
    };
  }
}
