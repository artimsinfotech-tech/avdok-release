import 'package:avdok/services/e2ee/e2ee.dart';
import 'package:avdok/services/e2ee/e2ee_fields.dart';
import 'package:avdok/services/e2ee/e2ee_search.dart';
import 'package:avdok/services/e2ee/e2ee_sync.dart';
import 'package:avdok/services/e2ee/e2ee_session.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show compute, kIsWeb;
import 'package:material_ui/material_ui.dart';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'database.dart';
import '../services/hierarchy.dart';
import 'local_to_cloud.dart';
import '../services/auth_services.dart';
import '../services/globals.dart';
import '../services/internet_checker_service.dart';
import '../all_pages_and_component_tree/Onboarding/Common/onboarding_page.dart';
import '../services/image_cache/storage_image_cache.dart';
import '../Global/Components/loader.dart';
import '../Global/Components/permission_revoked_dialog.dart';
import '../Global/toast/toast_service.dart';

import '../models/user_model.dart';
import '../services/member_pause.dart';
import '../models/firm_model.dart';
import '../models/subscription_model.dart';

part 'sync_on_demand.dart';

/// Utility to parse a raw Supabase JSON value as a [DateTime?].
DateTime? _parseDateTime(dynamic v) {
  if (v == null) return null;
  return DateTime.tryParse(v as String);
}

/// Utility to parse a raw Supabase JSON value as a 'yyyy-MM' month-year [String].
String _parseMonthYearString(dynamic v, {String fallback = ''}) {
  if (v == null) return fallback;
  final str = v.toString().trim();
  if (str.isEmpty) return fallback;
  if (RegExp(r'^\d{4}-\d{1,2}$').hasMatch(str)) return str;
  final dt = DateTime.tryParse(str);
  if (dt != null) {
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}';
  }
  return str;
}

/// Utility to parse a raw Supabase JSON value as an optional 'yyyy-MM'
/// month-year string. Null/blank values stay null so a missing schedule is
/// distinguishable from a stored one.
String? _parseMonthYearStringOrNull(dynamic v) {
  if (v == null) return null;
  final str = v.toString().trim();
  if (str.isEmpty) return null;
  return _parseMonthYearString(str);
}

/// Utility to parse a raw Supabase JSON value as a [bool].
bool _parseBool(dynamic v, {bool fallback = false}) {
  if (v == null) return fallback;
  if (v is bool) return v;
  return false;
}

/// Utility to parse a raw Supabase JSON value as a [DateTime?] (date-only, local midnight).
DateTime? _parseDateOnly(dynamic v) {
  if (v == null) return null;
  if (v is DateTime) return DateTime(v.year, v.month, v.day);
  final str = v.toString();
  if (str.length >= 10) {
    final datePart = str.substring(0, 10); // "YYYY-MM-DD"
    final parts = datePart.split('-');
    if (parts.length == 3) {
      final y = int.tryParse(parts[0]);
      final m = int.tryParse(parts[1]);
      final d = int.tryParse(parts[2]);
      if (y != null && m != null && d != null) {
        return DateTime(y, m, d);
      }
    }
  }
  final dt = DateTime.tryParse(str);
  if (dt != null) {
    return DateTime(dt.year, dt.month, dt.day);
  }
  return null;
}

/// The server no longer accepts this device's session; the user has to sign
/// in again. See [SyncToDriftAndSubscribe._ensureValidSession].
/// The firm's data is encrypted and this device is locked (see syncAll).
class _E2eeLockedSync implements Exception {
  const _E2eeLockedSync();
}

class _SessionExpiredException implements Exception {
  const _SessionExpiredException(this.reason);
  final String reason;
  @override
  String toString() => 'Session expired: $reason';
}

/// Accumulator for total bytes downloaded during the initial sync.
/// Updated by [safeSync] after each table fetch; read by the Loader UI.
int _syncTotalBytesDownloaded = 0;

/// UTF-8 byte size of a decoded JSON payload.
///
/// `jsonEncode(x).length` counts UTF-16 code units, not bytes, so any
/// non-ASCII content (names, addresses, ₹) gets undercounted. The response
/// arrived over the wire as UTF-8, so measure it the same way.
int _jsonByteSize(Object? payload) => utf8.encode(jsonEncode(payload)).length;

/// Avoid re-encoding a large response on the UI isolate just to update the
/// progress indicator. On web, compute runs on the UI thread, so encode rows
/// in small pieces and yield to the browser between them instead.
Future<int> _measureDownloadedBytes(Object? payload) async {
  if (payload is! List || payload.length < 16) return _jsonByteSize(payload);
  if (!kIsWeb) return compute(_jsonByteSize, payload);

  var bytes = 2; // JSON array brackets.
  for (var i = 0; i < payload.length; i++) {
    if (i > 0) bytes++; // Comma between rows.
    bytes += _jsonByteSize(payload[i]);
    if ((i + 1) % 16 == 0) {
      await Future<void>.delayed(Duration.zero);
    }
  }
  return bytes;
}

/// Fetches every matching page, including an exact multiple of [pageSize].
Stream<List<T>> fetchAllPages<T>(
  Future<List<T>> Function(int start, int end) fetchPage, {
  int pageSize = 1000,
}) async* {
  if (pageSize <= 0) throw ArgumentError.value(pageSize, 'pageSize');
  for (var offset = 0; ; offset += pageSize) {
    final rows = await fetchPage(offset, offset + pageSize - 1);
    if (rows.isNotEmpty) yield rows;
    if (rows.length < pageSize) break;
  }
}

/// Fetches pages in parallel batches instead of one sequential loop.
///
/// Pages are requested [concurrency] at a time via [Future.wait] and yielded
/// back in offset order, so callers still observe stable `order('id')`
/// pagination. An exact multiple of [pageSize] still terminates via one final
/// (possibly partially wasted) batch containing an empty page.
///
/// The first page is fetched alone so small tables (single-row configs, tiny
/// masters) cost exactly one request instead of [concurrency] requests.
Stream<List<T>> fetchAllPagesParallel<T>(
  Future<List<T>> Function(int start, int end) fetchPage, {
  int pageSize = 1000,
  int concurrency = 4,
}) async* {
  if (pageSize <= 0) throw ArgumentError.value(pageSize, 'pageSize');
  if (concurrency <= 0) throw ArgumentError.value(concurrency, 'concurrency');

  // Fast path for small tables: a single request proves there is nothing more.
  final first = await fetchPage(0, pageSize - 1);
  if (first.isNotEmpty) yield first;
  if (first.length < pageSize) return;

  var nextOffset = pageSize;
  while (true) {
    final futures = <Future<List<T>>>[
      for (var i = 0; i < concurrency; i++)
        fetchPage(
          nextOffset + i * pageSize,
          nextOffset + (i + 1) * pageSize - 1,
        ),
    ];
    final pages = await Future.wait(futures);

    var sawShortPage = false;
    for (final rows in pages) {
      if (rows.isNotEmpty) yield rows;
      if (rows.length < pageSize) {
        // A short (or empty) page marks the end of the result set. Later
        // pages in this already-fetched batch should normally be empty; yield
        // them anyway if they are not (rows shifted mid-sync) and then stop.
        sawShortPage = true;
      }
    }
    if (sawShortPage) break;
    nextOffset += concurrency * pageSize;
  }
}

/// Forwards app lifecycle changes to [SyncToDriftAndSubscribe] so the local
/// database catches up when the user comes back to the app.
class _ResumeSyncObserver with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      SyncToDriftAndSubscribe._onAppResumed();
    } else {
      SyncToDriftAndSubscribe._onAppLeft();
    }
  }
}

/// A table's sync gave up after its retries; keeps the table name with the
/// underlying error so the Loader can say what failed.
class _SyncStepException implements Exception {
  _SyncStepException(this.step, this.cause);
  final String step;
  final Object cause;
  @override
  String toString() => '$step: $cause';
}

String _describeSyncError(Object e) {
  final text = e.toString().replaceAll(RegExp(r'\s+'), ' ');
  return text.length > 220 ? '${text.substring(0, 220)}...' : text;
}

/// Central class to:
///   1. [syncAll]       – Pull every table from Supabase → local Drift SQLite.
///   2. [subscribeAll]  – Subscribe to Supabase Realtime to keep Drift in sync.
///   3. [dispose]       – Cancel all active realtime channels.
class SyncToDriftAndSubscribe {
  static AppDatabase get _db => debugDatabase ?? AppDatabase.instance;

  /// Tests point the sync code at an in-memory database.
  @visibleForTesting
  static AppDatabase? debugDatabase;
  static final _supa = Supabase.instance.client;

  static final List<RealtimeChannel> _channels = [];

  /// Whether each open channel is currently joined, keyed by channel. A channel
  /// that is absent from this map has been disposed, so late status callbacks
  /// from it are ignored.
  static final Map<RealtimeChannel, bool> _channelUp = {};

  /// `firmId|authUserId` the current channels were opened for. Channels opened
  /// for another firm or user must be rebuilt, never reused.
  static String? _subscribedKey;

  /// How far before a sync's start the next incremental pull begins. Covers
  /// rows committed while the sync was running, small device clock skew and
  /// writes made between the last query and the realtime join. Upserts are
  /// idempotent, so re-fetching this overlap is harmless.
  static const _watermarkSafetyMargin = Duration(minutes: 2);

  /// Minimum time between two automatic incremental syncs.
  static const _minSyncGap = Duration(seconds: 30);

  /// Leaving the app for less than this, with healthy channels, needs no sync:
  /// realtime already delivered everything.
  static const _minAwayForResumeSync = Duration(seconds: 30);

  /// Idle time after which the next user interaction triggers a catch-up sync
  /// (a backup for platforms that do not report lifecycle changes reliably).
  static const idleResyncAfter = Duration(minutes: 5);

  /// Longest one page request (up to 1000 rows) may take before it counts as
  /// failed. Generous for slow mobile data; only a stalled socket hits it.
  static const _pageTimeout = Duration(seconds: 90);

  /// Longest the pre-sync session refresh may take.
  static const _authTimeout = Duration(seconds: 25);

  /// True while the expired-session sign-out is running, so overlapping
  /// syncs don't sign out and navigate twice.
  static bool _handlingExpiredSession = false;

  static DateTime? _lastSyncStartedAt;
  static Timer? _deferredSyncTimer;
  static Timer? _reconnectSyncTimer;
  static DateTime? _leftAppAt;
  static _ResumeSyncObserver? _lifecycleObserver;

  // ──────────────────────────────────────────────────────────────
  //  PUBLIC ENTRY POINTS
  // ──────────────────────────────────────────────────────────────

  static bool _isSyncing = false;
  static bool _isSubscribing = false;
  static bool _measureSyncBytes = false;
  static Route<void>? _loaderRoute;

  static Future<void> _recordDownloadedBytes(Object? payload) async {
    if (_measureSyncBytes) {
      _syncTotalBytesDownloaded += await _measureDownloadedBytes(payload);
    }
  }

  /// Process each filtered table query in parallel page batches. Keep the
  /// filters on the builder so the watermark and any OR clauses apply to every
  /// page; an exact multiple of the page size needs one final empty request.
  ///
  /// `order`/`range` return a new builder copy (they never mutate [query]),
  /// so firing several page requests concurrently off the same base query is
  /// safe.
  static Stream<List<Map<String, dynamic>>> _pagedBatches(
    PostgrestFilterBuilder<List<Map<String, dynamic>>> query, {
    int pageSize = 1000,
    int concurrency = 4,
  }) async* {
    await for (final rows in fetchAllPagesParallel(
      // A request on a dead connection (a desktop that just woke up, a phone
      // that switched networks) can wait forever, freezing the download with
      // no error and no Redownload button. Time it out so safeSync retries.
      (start, end) => query.order('id').range(start, end).timeout(_pageTimeout),
      pageSize: pageSize,
      concurrency: concurrency,
    )) {
      await _recordDownloadedBytes(rows);
      yield rows;
    }
  }

  /// Collects every row for [query] using parallel page batches.
  ///
  /// Prefer streaming [_pagedBatches] when the caller can commit per batch;
  /// use this when rows from several queries must be merged (e.g. global +
  /// firm rows) before writing.
  static Future<List<Map<String, dynamic>>> _fetchAllRowsParallel(
    PostgrestFilterBuilder<List<Map<String, dynamic>>> query, {
    int pageSize = 1000,
    int concurrency = 4,
  }) async {
    final all = <Map<String, dynamic>>[];
    await for (final batch in _pagedBatches(
      query,
      pageSize: pageSize,
      concurrency: concurrency,
    )) {
      all.addAll(batch);
    }
    return all;
  }

  static Stream<Map<String, dynamic>> _pagedRows(
    PostgrestFilterBuilder<List<Map<String, dynamic>>> query,
  ) async* {
    await for (final rows in _pagedBatches(query)) {
      for (final row in rows) {
        yield row;
      }
    }
  }

  /// Tables that are only partly downloaded (the accounting tables are not:
  /// ledgers, reports and balances need every row): a full download takes the rows
  /// `public.sync_scope_ids` puts in scope (open, recent, or linked to such a
  /// row) instead of every row; screens fetch the rest through
  /// [SyncOnDemand]. Incremental pulls and realtime are unchanged: whatever
  /// changes is recent, and recent rows are always in scope.
  static const scopedTables = <String>{
    'cases',
    'hearing_date',
    'tasks',
    'assigned_task',
    'appointments',
    'attendance',
  };

  /// Rows per `sync_scoped_rows` page (the function's maximum).
  static const _scopedPageSize = 1000;

  /// False once the server answered that `sync_scoped_rows` does not exist
  /// (backend migration not applied yet): full downloads then fall back to
  /// whole tables, exactly as before partial sync.
  static bool _scopedSyncAvailable = true;

  /// The in-scope rows of [table], one page at a time, in id order.
  /// Yields nothing and returns false when the server has no scoped sync.
  static Stream<List<Map<String, dynamic>>> _scopedBatches(
    String table,
    void Function() onUnavailable,
  ) async* {
    String? after;
    while (true) {
      final List<dynamic> res;
      try {
        res = await _supa
            .rpc<List<dynamic>>(
              'sync_scoped_rows',
              params: {
                'p_table': table,
                'p_after': after,
                'p_limit': _scopedPageSize,
              },
            )
            .timeout(_pageTimeout);
      } on PostgrestException catch (e) {
        // PGRST202: function not found. Only trusted before the first page,
        // so a half-downloaded table is never silently completed another way.
        if (after == null && e.code == 'PGRST202') {
          onUnavailable();
          return;
        }
        rethrow;
      }
      final rows = [for (final r in res) Map<String, dynamic>.from(r as Map)];
      await _recordDownloadedBytes(rows);
      if (rows.isNotEmpty) yield rows;
      if (rows.length < _scopedPageSize) return;
      after = rows.last['id'] as String;
    }
  }

  /// Pulls [query] (already filtered to the firm and, for an incremental
  /// pull, to `updated_at >= watermark`) and hands every row to [apply].
  ///
  /// A full pull of a [scopedTables] table takes only the in-scope rows. Each
  /// page is written in one transaction: one commit (and one round of
  /// screen updates) per page instead of per row. After an incremental page,
  /// rows whose parent (case, task, invoice) is not on the device get it
  /// fetched, so a hearing or task is never shown without its case.
  static Future<void> _applyTableRows(
    String table,
    PostgrestFilterBuilder<List<Map<String, dynamic>>> query,
    Future<void> Function(Map<String, dynamic> row) apply, {
    required bool full,
  }) async {
    Future<void> write(List<Map<String, dynamic>> batch) async {
      // A full scoped download brings parents and hearing histories itself
      // (the scope includes them); only changes pulled since the watermark
      // can lack them.
      final before = full
          ? null
          : await SyncOnDemand.localIdsBefore(table, batch);
      await _db.transaction(() async {
        for (final row in batch) {
          await apply(row);
        }
      });
      if (!full) await SyncOnDemand.afterRemoteRows(table, batch, before);
    }

    if (full && scopedTables.contains(table) && _scopedSyncAvailable) {
      var unavailable = false;
      await for (final batch in _scopedBatches(
        table,
        () => unavailable = true,
      )) {
        await write(batch);
      }
      if (!unavailable) return;
      _scopedSyncAvailable = false;
      debugPrint('SyncAll: scoped sync unavailable, pulling all of $table');
    }
    await for (final batch in _pagedBatches(query)) {
      await write(batch);
    }
  }

  /// Prevents stacking multiple appointment-access-changed dialogs.
  static bool _appointmentAccessDialogShown = false;

  /// Whether an initial sync is currently in progress.
  /// Used by the sidebar to suppress false-positive permission dialogs.
  static bool get isSyncing => _isSyncing;

  /// Dismisses the Loader dialog that was pushed during an initial sync.
  ///
  /// Uses the global [ToastService.navigatorKey] so the dialog is always
  /// dismissed even when the calling widget's context has already been
  /// unmounted (e.g. the firm-details form pops itself right before
  /// triggering [syncAll] on first login, which invalidates its own context).
  static void _dismissLoaderDialog() {
    final route = _loaderRoute;
    _loaderRoute = null;
    if (route != null && route.isActive) {
      route.navigator?.removeRoute(route);
    }
  }

  /// Starts watching app lifecycle so the local database catches up when the
  /// user returns to the app. Safe to call more than once.
  static void startAutoSync() {
    if (_lifecycleObserver != null) return;
    final observer = _ResumeSyncObserver();
    _lifecycleObserver = observer;
    WidgetsBinding.instance.addObserver(observer);
  }

  static void _onAppLeft() {
    _leftAppAt ??= DateTime.now();
  }

  static void _onAppResumed() {
    final leftAt = _leftAppAt;
    _leftAppAt = null;
    final away = leftAt == null
        ? Duration.zero
        : DateTime.now().difference(leftAt);
    // A short absence with live channels means realtime kept us current.
    if (away < _minAwayForResumeSync && _realtimeHealthy) return;
    unawaited(requestSync(reason: 'app resumed after ${away.inSeconds}s'));
  }

  /// Asks for an incremental catch-up sync and applies the guard rails every
  /// automatic trigger shares: signed in, not mid-download, online, nothing
  /// already running, and at most one sync per [_minSyncGap].
  ///
  /// [ignoreThrottle] bypasses the gap (used when the connection just came
  /// back). [deferIfThrottled] schedules the sync for when the gap expires
  /// instead of dropping it (used when a missed-event gap is known).
  static Future<void> requestSync({
    required String reason,
    bool ignoreThrottle = false,
    bool deferIfThrottled = false,
  }) async {
    if (_supa.auth.currentUser == null) return;
    // A first/full download owns the local database; an incremental pull
    // against an empty or half-filled one would be wrong.
    if (Globals.afterlogin.value || Globals.pendingInitialSync) return;
    if (!Globals.internet.value) {
      debugPrint('Sync: skipping "$reason" - offline');
      return;
    }
    if (_isSyncing) return;

    final last = _lastSyncStartedAt;
    if (!ignoreThrottle && last != null) {
      final wait = _minSyncGap - DateTime.now().difference(last);
      if (wait > Duration.zero) {
        if (deferIfThrottled) {
          _deferredSyncTimer?.cancel();
          _deferredSyncTimer = Timer(
            wait,
            () => unawaited(requestSync(reason: '$reason (deferred)')),
          );
        }
        return;
      }
    }
    _deferredSyncTimer?.cancel();
    _deferredSyncTimer = null;
    debugPrint('Sync: starting incremental sync ($reason)');
    await syncAll(initialSync: false);
  }

  /// Called when a channel rejoins after a drop. Anything committed while the
  /// socket was down was never replayed, so pull it. Debounced because all the
  /// channels rejoin together.
  static void _onRealtimeReconnected() {
    _reconnectSyncTimer?.cancel();
    _reconnectSyncTimer = Timer(const Duration(seconds: 2), () {
      unawaited(
        requestSync(reason: 'realtime reconnected', deferIfThrottled: true),
      );
    });
  }

  static bool get _realtimeHealthy =>
      _channels.isNotEmpty && _channels.every((c) => _channelUp[c] == true);

  /// Waits until every channel is joined, up to [timeout].
  static Future<bool> _awaitChannelsUp(Duration timeout) async {
    final deadline = DateTime.now().add(timeout);
    while (!_realtimeHealthy) {
      if (DateTime.now().isAfter(deadline)) return false;
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    return true;
  }

  /// Incremental sync only learns about a deletion from the soft-deleted row
  /// (`row_deleted = true`), and the server removes those rows for good after
  /// 30 days (see migration soft_delete_retention_30_days). A device whose last
  /// successful sync is older than this has possibly missed tombstones for good,
  /// so it re-downloads everything instead of syncing incrementally. 5 days
  /// shorter than the server retention, as a safety gap.
  static const _tombstoneSafeWindow = Duration(days: 25);

  /// Sync task name -> server table, for tasks whose sync is a plain
  /// `firm_id + updated_at >= watermark` pull that the `changed_sync_tables`
  /// RPC can vouch for. Tasks not listed here (appointments, appointment
  /// access, the three configuration tables, last-notification) always run.
  static const _taskServerTable = <String, String>{
    'designation': 'designation',
    'appUsers': 'users',
    'districts': 'district',
    'cases': 'cases',
    'hearingDates': 'hearing_date',
    'appTasks': 'tasks',
    'assignedTasks': 'assigned_task',
    'clients': 'clients',
    'permissions': 'permissions',
    'globalApproval': 'global_approval',
    'services': 'services',
    'recurringExpenseHeaders': 'recurring_expense_header',
    'expenses': 'expenses',
    'invoice': 'invoice',
    'invoice_settings': 'invoice_settings',
    'receipt_payment': 'receipt_payment',
    'file_manager': 'file_manager',
    'attendance': 'attendance',
    'loan': 'loan',
    'leaves': 'leaves',
    'leaveType': 'leave_type',
    'leavePackage': 'leave_package',
    'holidayList': 'holiday_list',
    'gst': 'gst',
    'perEmpSalary': 'per_emp_salary',
    'empBankDetails': 'emp_bank_details',
    'perEmployeePfConfig': 'per_employee_pf_config',
    'payslipList': 'payslip_list',
    'empPayrollAddition': 'emp_payroll_addition',
    'empPayrollDeduction': 'emp_payroll_deduction',
  };

  /// Scope bounds meaning "everything is on this device".
  static const _completeHistoryBounds = <String, dynamic>{
    'activity_from': '1970-01-01T00:00:00Z',
    'attendance_from': '1970-01-01',
  };

  /// The bounds the server applies to this full download, or null when the
  /// server has no partial sync yet (it then downloads whole tables).
  static Future<Map<String, dynamic>?> _fetchScopeBounds() async {
    try {
      final res = await _supa
          .rpc<List<dynamic>>('sync_scope_bounds')
          .timeout(_pageTimeout);
      _scopedSyncAvailable = true;
      if (res.isEmpty) return null;
      return Map<String, dynamic>.from(res.first as Map);
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202') {
        _scopedSyncAvailable = false;
        return null;
      }
      rethrow;
    }
  }

  /// `authUserId|firmId` of the signed-in user, or null when signed out.
  static String? _localDataOwnerKey(String? firmId) {
    final authId = _supa.auth.currentUser?.id;
    if (authId == null) return null;
    return '$authId|${firmId ?? ''}';
  }

  /// Whether the data on this device can be kept on sign-in instead of being
  /// wiped and downloaded again: it was downloaded for this very user and
  /// firm, under the current scope and watermark rules, completely, and
  /// recently enough that no deletion can have been missed.
  static Future<bool> _canKeepLocalData() async {
    final firmId = Globals.firmDetails?.id ?? Globals.userDetails?.firmId;
    final keep = canKeepLocalData(
      signedInOwner: firmId == null ? null : _localDataOwnerKey(firmId),
      storedOwner: Globals.localDataOwner,
      lastDownloadedAt: Globals.lastDownloadedAt,
      now: DateTime.now().toUtc(),
      watermarkVersion: Globals.watermarkVersion,
      scopeVersion: Globals.syncScopeVersion,
    );
    if (!keep) return false;
    // Opening the database may have rebuilt a schema it could not migrate,
    // leaving the tables empty.
    try {
      await _db.customSelect('SELECT 1').get();
    } catch (_) {
      return false;
    }
    return !AppDatabase.localDataWasReset;
  }

  /// The rule behind [_canKeepLocalData], without its inputs' sources.
  @visibleForTesting
  static bool canKeepLocalData({
    required String? signedInOwner,
    required String? storedOwner,
    required DateTime? lastDownloadedAt,
    required DateTime now,
    required int watermarkVersion,
    required int scopeVersion,
  }) {
    if (signedInOwner == null || storedOwner != signedInOwner) return false;
    if (lastDownloadedAt == null ||
        now.difference(lastDownloadedAt) >= _tombstoneSafeWindow) {
      return false;
    }
    return watermarkVersion >= Globals.currentWatermarkVersion &&
        scopeVersion >= Globals.currentSyncScopeVersion;
  }

  /// Wipes the local data when [authUserId] / [firmId] is not whose data it
  /// is. Called at sign-in before any screen can show it, so a different
  /// user never sees the previous user's rows, not even for a moment.
  static Future<void> prepareLocalDataFor(
    String authUserId,
    String? firmId,
  ) async {
    final owner = '$authUserId|${firmId ?? ''}';
    final current = Globals.localDataOwner;
    if (current == owner) return;
    // The same user before their firm existed: nothing firm-specific was
    // downloaded, but there is no reason to keep it either.
    debugPrint('Sync: local data belongs to another account, wiping');
    Globals.localDataOwner = null;
    Globals.lastDownloadedAt = null;
    Globals.syncScopeBounds = null;
    SyncOnDemand.reset();
    await _db.clearAllTables();
  }

  /// Asks the server which tables changed since [since]. Returns null when it
  /// cannot tell (RPC missing or failing) - the caller then syncs everything.
  static Future<Set<String>?> _fetchChangedTables(
    String firmId,
    DateTime since,
  ) async {
    try {
      final res = await _supa.rpc<dynamic>(
        'changed_sync_tables',
        params: {
          'p_firm_id': firmId,
          'p_since': since.toUtc().toIso8601String(),
        },
      );
      if (res is List) return res.map((e) => e.toString()).toSet();
    } catch (e) {
      debugPrint('SyncAll: changed_sync_tables failed, syncing all tables: $e');
    }
    return null;
  }

  /// Makes sure the request token is valid before any query is sent.
  ///
  /// After days away the access token (1 hour) has long expired. If the
  /// refresh token was also rejected (session revoked from another device,
  /// refresh-token reuse detected, user removed), gotrue drops the session
  /// and every query after that runs as the anonymous role: tables come back
  /// empty or fail, so a full download could never succeed and the Loader
  /// would offer Redownload forever. Throws [_SessionExpiredException] in
  /// that case, and a [StateError] when the server simply couldn't be reached
  /// (the session is kept and a retry can still work).
  static Future<void> _ensureValidSession() async {
    final session = _supa.auth.currentSession;
    if (session == null) {
      throw const _SessionExpiredException('No session on this device');
    }
    // A session whose access token is still comfortably valid (just signed
    // in, or used recently) has by definition not been revoked away from under
    // us; only a stale one needs the refresh to prove its refresh token still
    // works. Forcing a refresh right after sign-in added a failure point
    // before the first download for nothing.
    final expiresAt = session.expiresAt;
    if (expiresAt != null) {
      final secondsLeft =
          expiresAt - DateTime.now().millisecondsSinceEpoch ~/ 1000;
      if (secondsLeft > 300) return;
    }
    try {
      await _supa.auth.refreshSession().timeout(_authTimeout);
    } catch (e) {
      // gotrue removes the session only when the server rejected the refresh
      // token; network failures and timeouts leave it in place.
      if (_supa.auth.currentSession == null) {
        throw _SessionExpiredException(e.toString());
      }
      throw StateError('Could not refresh the session: $e');
    }
  }

  /// Signs out a device whose session the server no longer accepts and sends
  /// the user to the sign-in screen, instead of leaving them on a download
  /// that cannot succeed. Local data is left alone; signing in again wipes it
  /// and downloads everything fresh.
  ///
  /// [paused]: an admin paused this user; the "access paused" dialog
  /// explains it instead of the expired-session toast.
  static Future<void> _handleExpiredSession({bool paused = false}) async {
    if (_handlingExpiredSession) return;
    _handlingExpiredSession = true;
    try {
      _deferredSyncTimer?.cancel();
      _deferredSyncTimer = null;
      syncDownloadError.value = null;
      Globals.afterlogin.value = false;
      _dismissLoaderDialog();
      try {
        await dispose();
      } catch (e) {
        debugPrint('SyncAll: closing realtime channels failed: $e');
      }
      try {
        await AuthService.signOut();
      } catch (e) {
        debugPrint('SyncAll: sign-out after expired session failed: $e');
      }
      Globals.userDetails = null;
      Globals.firmDetails = null;

      final navigator = ToastService.navigatorKey.currentState;
      navigator?.pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => const OnboardingPage()),
        (_) => false,
      );
      if (paused) {
        PausedAccountGuard.showDialogWhenReady();
      } else {
        ToastService.show(
          'Your session has expired. Please sign in again.',
          type: ToastType.error,
        );
      }
    } finally {
      _handlingExpiredSession = false;
    }
  }

  /// Re-reads the firm row (paid-up date, plan id), the plan and the signed-in
  /// user's own row (admin flag, designation, permissions, profile) from
  /// Supabase into [Globals].
  ///
  /// Both live in SharedPreferences, not in the synced Drift tables, so a
  /// device that was off for weeks keeps the old copies until this runs. The
  /// firm and the user are refreshed independently - a failure of one must not
  /// leave the other stale - and each gets one retry for a flaky connection.
  /// The first failure is rethrown at the end for a full download (it can't
  /// finish without them); an incremental sync just logs it and the next sync
  /// tries again.
  static Future<void> _refreshFirmAndUserGlobals(
    String firmId, {
    required bool initialSync,
  }) async {
    Object? firstError;

    Future<void> attempt(String what, Future<void> Function() fn) async {
      for (var tryNo = 1; ; tryNo++) {
        try {
          await fn();
          return;
        } catch (e) {
          if (tryNo >= 2) {
            debugPrint('SyncAll: failed to refresh $what globals: $e');
            firstError ??= e;
            return;
          }
          await Future<void>.delayed(const Duration(seconds: 2));
        }
      }
    }

    await attempt('firm', () async {
      final firmRes = await _supa
          .from('firms')
          .select()
          .eq('id', firmId)
          .maybeSingle()
          .timeout(_pageTimeout);
      if (firmRes != null) {
        Globals.firmDetails = FirmModel.fromJson(firmRes);
        Globals.firmConfirmedByServer.value = true;
      }
    });

    await attempt('user', () async {
      final authUserId = _supa.auth.currentUser?.id;
      if (authUserId == null) return;
      final userRes = await _supa
          .from('users')
          .select()
          .eq('user_id', authUserId)
          .eq('firm_id', firmId)
          .maybeSingle()
          .timeout(_pageTimeout);
      if (userRes == null) return;
      final freshUser = UserModel.fromJson(userRes);
      // Guard against a replication race: if the DB row still shows
      // firm_created=false but we already know the firm was just created
      // (Globals reflects the successful insert), keep the in-memory truth
      // so _checkOnboarding doesn't re-show the setup dialog.
      final prevUser = Globals.userDetails;
      if (prevUser != null &&
          prevUser.firmCreated == true &&
          freshUser.firmCreated == false) {
        Globals.userDetails = freshUser.copyWith(firmCreated: true);
      } else {
        Globals.userDetails = freshUser;
      }
    });

    // Sync subscription details based on firm's subscription_id
    await _syncSubscription();

    if (initialSync && firstError != null) throw firstError!;
  }

  /// Pull all tables from Supabase and upsert into Drift.
  ///
  /// [initialSync] asks for a full download, but a sign-in by the same user
  /// of the same firm keeps the local data and pulls only the changes (see
  /// [_canKeepLocalData]). [forceFullDownload] always wipes and downloads,
  /// for when what this user may see changed (permissions).
  static Future<void> syncAll({
    BuildContext? context,
    bool initialSync = false,
    bool forceFullDownload = false,
  }) async {
    if (_isSyncing || (!initialSync && syncDownloadError.value != null)) {
      debugPrint(
        'SyncAll: already running or full download awaiting retry, skipping',
      );
      return;
    }
    if (initialSync && !forceFullDownload && await _canKeepLocalData()) {
      // Signing in again as the same user of the same firm: the local copy is
      // complete and recent, so only what changed meanwhile is pulled - no
      // wipe, no full download, no Loader.
      debugPrint('SyncAll: same account, keeping local data (incremental)');
      initialSync = false;
      Globals.afterlogin.value = false;
      Globals.pendingInitialSync = false;
    }
    if (!initialSync && !Globals.internet.value) {
      debugPrint('SyncAll: offline, skipping incremental sync');
      return;
    }
    if (!initialSync) {
      // Opening the database may have had to rebuild a local schema it could
      // not migrate (see AppDatabase._guardedUpgrade); the tables are empty
      // then, and only a full download fills them again. The open happens on
      // the first query, so make it happen now.
      try {
        await _db.customSelect('SELECT 1').get();
      } catch (e) {
        debugPrint('SyncAll: local database did not open: $e');
      }
      if (AppDatabase.localDataWasReset &&
          (Globals.firmDetails?.id ?? Globals.userDetails?.firmId) != null) {
        debugPrint('SyncAll: local schema was rebuilt - full re-download');
        initialSync = true;
      }
    }
    if (!initialSync) {
      final lastOk = Globals.lastDownloadedAt;
      final hasFirm =
          (Globals.firmDetails?.id ?? Globals.userDetails?.firmId) != null;
      if (hasFirm &&
          lastOk != null &&
          DateTime.now().toUtc().difference(lastOk) >= _tombstoneSafeWindow) {
        debugPrint(
          'SyncAll: last sync was ${DateTime.now().toUtc().difference(lastOk).inDays} '
          'days ago, deletions may have been missed - full re-download',
        );
        initialSync = true;
      }
    }
    _isSyncing = true;
    fullSyncInProgress.value = initialSync;
    // Taken before any query is sent. This (minus a safety margin) becomes the
    // next watermark, so nothing changed during this sync can be skipped.
    final syncStartedAt = DateTime.now().toUtc();
    _lastSyncStartedAt = syncStartedAt;
    _measureSyncBytes = initialSync;
    if (initialSync) syncDownloadError.value = null;

    if (initialSync) {
      Globals.afterlogin.value = true;
    }

    if (initialSync && _loaderRoute?.isActive != true) {
      // Prefer the global navigator key so the Loader is shown even when the
      // calling widget's context is already unmounted (e.g. the firm-details
      // form pops itself right before calling syncAll on first login).
      final loaderCtx = (context != null && context.mounted)
          ? context
          : ToastService.navigatorKey.currentContext;
      if (loaderCtx != null && loaderCtx.mounted) {
        final route = DialogRoute<void>(
          context: loaderCtx,
          barrierDismissible: false,
          builder: (context) => PopScope(
            canPop: false,
            child: Loader(onRetry: () => syncAll(initialSync: true)),
          ),
        );
        _loaderRoute = route;
        Navigator.of(loaderCtx, rootNavigator: true).push(route);
      }
    }

    // Fallback to userDetails?.firmId if firmDetails is somehow empty from SharedPreferences
    final firmId = Globals.firmDetails?.id ?? Globals.userDetails?.firmId;
    debugPrint('SyncAll checkpoint: firmId=$firmId');

    if (firmId == null && !initialSync) {
      _isSyncing = false;
      fullSyncInProgress.value = false;
      _measureSyncBytes = false;
      return;
    }

    var downloadSucceeded = false;
    var sessionExpired = false;
    var e2eeLocked = false;
    try {
      if (firmId == null) {
        throw StateError('Firm not found. Please sign in again.');
      }
      if (initialSync) {
        if (!await InternetCheckerService.hasInternetAccess()) {
          throw StateError('No internet connection');
        }
      }
      // Before the wipe below: a full download with a dead session can only
      // fail, and would leave the device with no data at all.
      await _ensureValidSession();
      // End-to-end encryption, also before the wipe, the subscription and
      // any download: an encrypted firm's rows can only be stored once this
      // device holds the firm key. A locked device keeps its data and its
      // watermark; the encryption screen asks for the password and the
      // sync runs again afterwards (E2eeGateOverlay).
      if (!await E2eeSession.check(firmId)) {
        throw const _E2eeLockedSync();
      }
      // Which part of the partly-downloaded tables this full download keeps
      // (see SyncOnDemand.scopeStart). Asked before the wipe: a server that
      // cannot answer must not leave the device empty.
      Map<String, dynamic>? scopeBounds;
      if (initialSync) scopeBounds = await _fetchScopeBounds();
      if (initialSync) {
        // Forget the watermark and owner together with the data: a download
        // that fails halfway must never be mistaken for complete local data.
        Globals.localDataOwner = null;
        Globals.lastDownloadedAt = null;
        Globals.syncScopeBounds = null;
        SyncOnDemand.reset();
        await _db.clearAllTables();
        debugPrint('SyncAll: cleared all local tables for initialSync');
      }
      // A device synced under the old watermark rule may have gaps, so it
      // does one full (non-clearing) pull before trusting the new rule.
      final needsHealingPull =
          !initialSync &&
          Globals.watermarkVersion < Globals.currentWatermarkVersion;
      final minUpdatedAt = (initialSync || needsHealingPull)
          ? null
          : Globals.lastDownloadedAt;
      if (needsHealingPull) {
        debugPrint('SyncAll: one-time full pull to heal old watermark gaps');
      }

      debugPrint(
        'SyncAll: starting sync (initialSync=$initialSync, firmId=$firmId, minUpdatedAt=$minUpdatedAt)',
      );

      // Open (or verify) the realtime channels BEFORE pulling, so a change
      // committed during the pull arrives as an event instead of falling into
      // the gap between the last query and the subscription.
      try {
        await subscribeAll();
      } catch (e) {
        debugPrint('SyncAll: subscribe error (continuing with pull): $e');
      }

      // Firm, plan and own profile first, not after the table download: the
      // firm row (paid-up date, plan) is not one of the downloaded tables, it
      // lives in a SharedPreferences cache. Refreshing it only at the end
      // left a stale paid-up date on screen for the whole download - and for
      // good when the download failed - which showed a false "Subscription
      // Expired" dialog after a renewal the device missed while it was off.
      await _refreshFirmAndUserGlobals(firmId, initialSync: initialSync);

      // Helper to wrap each sync in its own try-catch so one failure
      // doesn't prevent other tables from syncing.
      Future<void> safeSync(String name, Future<void> Function() fn) async {
        int retryCount = 0;
        while (true) {
          try {
            await fn();
            debugPrint('SyncAll: ✓ $name');
            return;
          } catch (e) {
            retryCount++;
            if (retryCount >= 3) {
              // Name the failing step so the Loader can show it.
              throw _SyncStepException(name, e);
            }
            // Exponential backoff: 2s, 4s, 8s, 16s, 30s cap
            int delaySeconds = (retryCount * 2).clamp(2, 30);
            debugPrint(
              'SyncAll: ✗ $name FAILED: $e. Retrying in ${delaySeconds}s (Attempt $retryCount)...',
            );
            await Future.delayed(Duration(seconds: delaySeconds));
          }
        }
      }

      // ─────────────────────────────────────────────────────────────
      //  Smooth progress tracker for the Loader UI
      //
      //  • `_syncTotalBytesDownloaded` is incremented inside each
      //    `_syncXxx` after its Supabase fetch resolves — so it bumps in
      //    chunks, not continuously.
      //  • `tablesCompleted` increments when each `safeSync` resolves —
      //    a coarse but strictly monotonic signal.
      //  • A 100 ms periodic timer publishes both signals to the
      //    `syncProgress` notifier. The UI's `TweenAnimationBuilder`
      //    interpolates between updates, so the bar slides smoothly
      //    instead of jumping in big steps.
      // ─────────────────────────────────────────────────────────────
      _syncTotalBytesDownloaded = 0;
      int tablesCompleted = 0;

      // Build the sync task list once so we can use its length as the
      // "totalTables" signal without hard-coding a magic number.
      final syncTasks = <MapEntry<String, Future<void> Function()>>[
        MapEntry(
          'designation',
          () => _syncDesignation(firmId, minUpdatedAt: minUpdatedAt),
        ),
        MapEntry(
          'appUsers',
          () => _syncAppUsers(firmId, minUpdatedAt: minUpdatedAt),
        ),
        MapEntry('districts', () => _syncDistricts(minUpdatedAt: minUpdatedAt)),
        MapEntry('cases', () => _syncCases(firmId, minUpdatedAt: minUpdatedAt)),
        MapEntry(
          'hearingDates',
          () => _syncHearingDates(firmId, minUpdatedAt: minUpdatedAt),
        ),
        MapEntry(
          'appTasks',
          () => _syncAppTasks(firmId, minUpdatedAt: minUpdatedAt),
        ),
        MapEntry(
          'assignedTasks',
          () => _syncAssignedTasks(firmId, minUpdatedAt: minUpdatedAt),
        ),
        MapEntry(
          'appointments',
          () => _syncAppointments(firmId, minUpdatedAt: minUpdatedAt),
        ),
        MapEntry(
          'appointmentAccess',
          () => _syncAppointmentAccess(firmId, minUpdatedAt: minUpdatedAt),
        ),
        MapEntry(
          'clients',
          () => _syncClients(firmId, minUpdatedAt: minUpdatedAt),
        ),
        MapEntry(
          'permissions',
          () => _syncPermissions(firmId, minUpdatedAt: minUpdatedAt),
        ),
        MapEntry(
          'globalApproval',
          () => _syncGlobalApproval(firmId, minUpdatedAt: minUpdatedAt),
        ),
        MapEntry('lastNotificationReadAt', () => _syncLastNotificationReadAt()),
        MapEntry(
          'services',
          () => _syncServices(firmId, minUpdatedAt: minUpdatedAt),
        ),
        MapEntry(
          'recurringExpenseHeaders',
          () =>
              _syncRecurringExpenseHeaders(firmId, minUpdatedAt: minUpdatedAt),
        ),
        MapEntry(
          'expenses',
          () => _syncExpenses(firmId, minUpdatedAt: minUpdatedAt),
        ),
        MapEntry(
          'invoice',
          () => _syncInvoices(firmId, minUpdatedAt: minUpdatedAt),
        ),
        MapEntry(
          'invoice_settings',
          () => _syncInvoiceSettings(firmId, minUpdatedAt: minUpdatedAt),
        ),
        MapEntry(
          'receipt_payment',
          () => _syncReceiptPayment(firmId, minUpdatedAt: minUpdatedAt),
        ),
        MapEntry(
          'file_manager',
          () => _syncFileManager(firmId, minUpdatedAt: minUpdatedAt),
        ),
        MapEntry(
          'attendance',
          () => _syncAttendance(firmId, minUpdatedAt: minUpdatedAt),
        ),
        MapEntry(
          'attendanceConfiguration',
          () =>
              _syncAttendanceConfiguration(firmId, minUpdatedAt: minUpdatedAt),
        ),
        MapEntry(
          'loanConfiguration',
          () => _syncLoanConfiguration(firmId, minUpdatedAt: minUpdatedAt),
        ),
        MapEntry(
          'payrollConfiguration',
          () => _syncPayrollConfiguration(firmId, minUpdatedAt: minUpdatedAt),
        ),
        MapEntry('loan', () => _syncLoans(firmId, minUpdatedAt: minUpdatedAt)),
        MapEntry(
          'leaves',
          () => _syncLeaves(firmId, minUpdatedAt: minUpdatedAt),
        ),
        MapEntry(
          'leaveType',
          () => _syncLeaveType(firmId, minUpdatedAt: minUpdatedAt),
        ),
        MapEntry(
          'leavePackage',
          () => _syncLeavePackage(firmId, minUpdatedAt: minUpdatedAt),
        ),
        MapEntry(
          'holidayList',
          () => _syncHolidayList(firmId, minUpdatedAt: minUpdatedAt),
        ),
        MapEntry('gst', () => _syncGst(firmId, minUpdatedAt: minUpdatedAt)),
        MapEntry(
          'perEmpSalary',
          () => _syncPerEmpSalary(firmId, minUpdatedAt: minUpdatedAt),
        ),
        MapEntry(
          'empBankDetails',
          () => _syncEmpBankDetails(firmId, minUpdatedAt: minUpdatedAt),
        ),
        MapEntry(
          'perEmployeePfConfig',
          () => _syncPerEmployeePfConfig(firmId, minUpdatedAt: minUpdatedAt),
        ),
        MapEntry(
          'payslipList',
          () => _syncPayslipList(firmId, minUpdatedAt: minUpdatedAt),
        ),
        MapEntry(
          'empPayrollAddition',
          () => _syncEmpPayrollAddition(firmId, minUpdatedAt: minUpdatedAt),
        ),
        MapEntry(
          'empPayrollDeduction',
          () => _syncEmpPayrollDeduction(firmId, minUpdatedAt: minUpdatedAt),
        ),
      ];
      // Skip tables the server says have nothing new. Only for a real
      // incremental pull; a full pull (minUpdatedAt == null) syncs everything.
      if (minUpdatedAt != null) {
        final changed = await _fetchChangedTables(firmId, minUpdatedAt);
        if (changed != null) {
          final before = syncTasks.length;
          syncTasks.removeWhere((entry) {
            final table = _taskServerTable[entry.key];
            return table != null && !changed.contains(table);
          });
          debugPrint(
            'SyncAll: ${syncTasks.length}/$before tables need syncing '
            '(changed: ${changed.join(', ')})',
          );
        }
      }
      final int totalTables = syncTasks.length;

      // Byte target measured during the PREVIOUS successful sync. 0 means no
      // sync has ever finished on this device, and we deliberately leave it
      // unknown rather than inventing a number — a guessed total is exactly
      // what made the first-login loader read "0.3 MB / 20.0 MB". With a total
      // of 0 the bar is driven by the table counter and the UI shows only the
      // amount downloaded so far.
      final int initialEstimate = Globals.lastSyncTotalBytes;

      Timer? progressTimer;
      if (initialSync) {
        syncProgress.value = SyncProgress(
          total: initialEstimate,
          totalTables: totalTables,
          startedAt: DateTime.now(),
        );

        progressTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
          final p = syncProgress.value;
          if (p.done) return;

          final currentBytes = _syncTotalBytesDownloaded;

          // Grow the total ONLY when a real target exists and actual bytes
          // catch up to it, and grow gently (10% headroom) so the byte-fraction
          // keeps climbing toward — but not past — 99%. Never shrink, and never
          // conjure a total out of nothing when there isn't one.
          int newTotal = p.total;
          if (newTotal > 0 && currentBytes >= newTotal) {
            newTotal = (currentBytes * 1.10).round();
          }

          syncProgress.value = p.copyWith(
            bytes: currentBytes,
            total: newTotal,
            completed: tablesCompleted,
          );
        });
      }

      void onTableComplete() {
        // Strictly monotonic table counter; the timer above will pick it up
        // on the next tick and republish via `syncProgress`.
        tablesCompleted++;
      }

      try {
        // A full sync can contain large responses. Launching all tables at
        // once saturates JSON decoding and database writes on the UI isolate.
        // Keep a small number of independent table pipelines in flight.
        var nextTask = 0;
        Future<void> worker() async {
          while (nextTask < syncTasks.length) {
            final entry = syncTasks[nextTask++];
            await safeSync(entry.key, entry.value);
            onTableComplete();
          }
        }

        await Future.wait([
          for (var i = 0; i < 2 && i < syncTasks.length; i++) worker(),
        ]);
      } finally {
        progressTimer?.cancel();
      }

      debugPrint('SyncAll: completed (realtime already subscribed)');
      // Keep every employee photo and the firm logo on the device, so they
      // still show offline - also on screens not opened since they changed.
      unawaited(_prefetchProfileImages());
      // Only a fully successful sync moves the watermark, and only to this
      // sync's start minus a margin - never to "now" and never from realtime
      // events (see the comment in _subscribeTable).
      Globals.lastDownloadedAt = syncStartedAt.subtract(_watermarkSafetyMargin);
      Globals.watermarkVersion = Globals.currentWatermarkVersion;
      // A full download records whose data this is. An incremental sync of a
      // device that predates this record adopts it: the data on it can only
      // be this signed-in user's (older versions wiped it at every sign-in),
      // and it is a superset of the current scope.
      if (initialSync || Globals.localDataOwner == null) {
        final owner = _localDataOwnerKey(firmId);
        if (owner != null) {
          Globals.localDataOwner = owner;
          Globals.syncScopeVersion = Globals.currentSyncScopeVersion;
          // Whole tables (an older backend, or data from before partial
          // sync) mean every date is on the device.
          final scoped =
              initialSync && _scopedSyncAvailable && scopeBounds != null;
          Globals.syncScopeBounds = scoped
              ? scopeBounds
              : _completeHistoryBounds;
          // Every row is here: no screen needs to fetch older ones (or
          // offer "Load older cases").
          if (!scoped) await SyncOnDemand.markAllComplete();
        }
      }
      downloadSucceeded = true;
    } on _SessionExpiredException catch (e) {
      debugPrint('SyncAll: session expired, signing out ($e)');
      sessionExpired = true;
    } on _E2eeLockedSync {
      debugPrint('SyncAll: encryption locked on this device, nothing pulled');
      e2eeLocked = true;
      if (initialSync) E2eeSession.lockedDuringInitialSync = true;
    } catch (e, stackTrace) {
      debugPrint('SyncAll error: $e');
      debugPrint('SyncAll stackTrace: $stackTrace');
      if (initialSync) {
        final online = await InternetCheckerService.hasInternetAccess();
        final detail = _describeSyncError(e);
        syncDownloadError.value = !online
            ? 'Connection lost. Connect to the internet and redownload.'
            : 'Some data could not be downloaded. Please redownload to try again.\n($detail)';
        if (!online) {
          ToastService.show(
            'No internet connection. Reconnect and tap Redownload.',
            type: ToastType.error,
          );
        }
      }
    } finally {
      _isSyncing = false;
      fullSyncInProgress.value = false;
      _measureSyncBytes = false;
      if (initialSync && downloadSucceeded) {
        // Persist the actual total bytes downloaded so the NEXT sync has an
        // accurate byte target.
        if (_syncTotalBytesDownloaded > 0) {
          Globals.lastSyncTotalBytes = _syncTotalBytesDownloaded;
        }
        // Snap to 100% via the `done` flag — DON'T shrink `total` to match
        // `bytes`, that would make the displayed "X / Y MB" total appear to
        // jump backward and looks broken.
        final p = syncProgress.value;
        syncProgress.value = p.copyWith(
          bytes: _syncTotalBytesDownloaded,
          total: _syncTotalBytesDownloaded > p.total
              ? _syncTotalBytesDownloaded
              : p.total,
          completed: p.totalTables, // mark every table as done
          done: true,
        );
        Globals.afterlogin.value = false;
        Globals.pendingInitialSync = false;
        AppDatabase.localDataWasReset = false;
        _dismissLoaderDialog();
      }
      if (sessionExpired) unawaited(_handleExpiredSession());
      // The encryption screen takes over from the Loader.
      if (e2eeLocked) _dismissLoaderDialog();
    }
  }

  /// Runs the sync that a locked device skipped, once it is unlocked.
  static Future<void> resumeAfterUnlock() async {
    final full = E2eeSession.lockedDuringInitialSync;
    E2eeSession.lockedDuringInitialSync = false;
    await syncAll(initialSync: full);
  }

  static bool _isFetchingCases = false;

  /// Whether a scoped [fetchCases] run is currently in flight.
  static bool get isFetchingCases => _isFetchingCases;

  /// Manually re-pulls the case-related tables (cases, hearing dates, clients,
  /// court complexes, case types, districts, users) from Supabase into the
  /// local Drift database.
  ///
  /// Used by the "Fetch Case" button on the Cases page so users can refresh
  /// stale local data on demand without running a full [syncAll]. Each table
  /// is pulled without the [minUpdatedAt] watermark (a full fetch) so nothing
  /// is skipped, and [Globals.lastDownloadedAt] is deliberately left
  /// untouched — the next incremental [syncAll] still re-checks everything
  /// since its own watermark and heals any gap a partial fetch may have left.
  ///
  /// Returns true only when every table synced successfully.
  static Future<bool> fetchCases() async {
    if (_isSyncing || _isFetchingCases) {
      debugPrint(
        'fetchCases: skipped (syncAll running=$_isSyncing, fetch running=$_isFetchingCases)',
      );
      return false;
    }
    final firmId = Globals.firmDetails?.id ?? Globals.userDetails?.firmId;
    if (firmId == null) {
      debugPrint('fetchCases: no firmId available, aborting');
      return false;
    }

    _isFetchingCases = true;
    try {
      // Ensure the session is fresh before firing the parallel requests.
      try {
        await _supa.auth.refreshSession();
      } catch (e) {
        debugPrint('fetchCases: auth refresh error: $e');
      }

      // One try-catch per table so a single failure doesn't stop the rest.
      Future<bool> safeFetch(Future<void> Function() fn) async {
        try {
          await fn();
          return true;
        } catch (e) {
          debugPrint('fetchCases: task failed: $e');
          return false;
        }
      }

      final results = await Future.wait(<Future<bool>>[
        safeFetch(() => _syncCases(firmId)),
        safeFetch(() => _syncHearingDates(firmId)),
        safeFetch(() => _syncClients(firmId)),
        safeFetch(() => _syncDistricts()),
        safeFetch(() => _syncAppUsers(firmId)),
      ]);
      return results.every((ok) => ok);
    } finally {
      _isFetchingCases = false;
    }
  }

  /// Subscribe to Supabase Realtime for all tables, filtered by firm_id.
  ///
  /// Existing channels are kept when they belong to the same firm and user and
  /// are all joined (the client rejoins dropped channels by itself), so calling
  /// this on every sync costs nothing. They are rebuilt only when they are
  /// unhealthy, or when [force] is set.
  static Future<void> subscribeAll({bool force = false}) async {
    if (_isSubscribing) {
      debugPrint(
        'Sync: subscribeAll already running, skipping to avoid socket collisions',
      );
      return;
    }
    _isSubscribing = true;

    try {
      final firmId = Globals.firmDetails?.id ?? Globals.userDetails?.firmId;
      final authId = _supa.auth.currentUser?.id;
      final key = '$firmId|$authId';

      if (!force && _channels.isNotEmpty && _subscribedKey == key) {
        // Give channels that are already rejoining a moment to finish before
        // deciding to throw them away.
        if (await _awaitChannelsUp(const Duration(seconds: 3))) return;
        debugPrint('Sync: realtime channels unhealthy, rebuilding');
      }

      await dispose();

      // Give the Supabase socket a brief moment to fully clean up
      // avoiding 'Null check operator used on a null value' on immediate reconnect
      await Future.delayed(const Duration(milliseconds: 500));

      if (firmId == null) return;
      _subscribedKey = key;

      if (authId != null) {
        // Subscribe to updates exactly as requested
        _subscribeTable(
          channelId: 'realtime-last_notification-$authId',
          table: 'last_notification_updated_at',
          filter: 'id=eq.$authId',
          onUpsert: (row) async {
            final lastReadStr = row['last_updated_at'] as String?;
            if (lastReadStr != null) {
              lastNotificationReadAt.value = DateTime.tryParse(lastReadStr);
            }
          },
          onDelete: (row) async {
            lastNotificationReadAt.value = null;
          },
        );
      }

      _subscribeTable(
        channelId: 'realtime-firms-$firmId',
        table: 'firms',
        filter: 'id=eq.$firmId',
        onUpsert: (row) => _updateFirmGlobals(row),
        onDelete: (row) => _clearFirmGlobals(),
      );

      final subscriptionId = Globals.firmDetails?.subscriptionId;
      if (subscriptionId != null) {
        _subscribeTable(
          channelId: 'realtime-subscriptions-$subscriptionId',
          table: 'subscriptions',
          filter: 'id=eq.$subscriptionId',
          onUpsert: (row) => _updateSubscriptionGlobals(row),
          onDelete: (row) => _clearSubscriptionGlobals(),
        );
      }

      _subscribeTable(
        channelId: 'realtime-designation-$firmId',
        table: 'designation',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) => _upsertDesignation(row),
        onDelete: (row) => _deleteDesignation(row['id'] as String),
      );

      _subscribeTable(
        channelId: 'realtime-users-$firmId',
        table: 'users',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) {
          // An admin paused this user: sign out at once (their sessions are
          // already ended on the server) and say why.
          if (PausedAccountGuard.isOwnPausedRow(row)) {
            return _handleExpiredSession(paused: true);
          }
          return _upsertAppUser(row);
        },
        onDelete: (row) => _deleteAppUser(row['id'] as String),
      );

      // Districts are global — no firm filter, so every firm receives changes.
      _subscribeTable(
        channelId: 'realtime-district-$firmId',
        table: 'district',
        onUpsert: (row) => _upsertDistrict(row),
        onDelete: (row) => _deleteDistrict(row['id'] as String),
      );

      _subscribeTable(
        channelId: 'realtime-cases-$firmId',
        table: 'cases',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) => _upsertCase(row),
        onDelete: (row) => _deleteCase(row['id'] as String),
      );

      _subscribeTable(
        channelId: 'realtime-hearing_date-$firmId',
        table: 'hearing_date',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) => _upsertHearingDate(row),
        onDelete: (row) => _deleteHearingDate(row['id'] as String),
      );

      _subscribeTable(
        channelId: 'realtime-tasks-$firmId',
        table: 'tasks',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) => _upsertAppTask(row),
        onDelete: (row) => _deleteAppTask(row['id'] as String),
      );

      _subscribeTable(
        channelId: 'realtime-assigned_task-$firmId',
        table: 'assigned_task',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) => _upsertAssignedTask(row),
        onDelete: (row) => _deleteAssignedTask(row['id'] as String),
      );

      _subscribeTable(
        channelId: 'realtime-appointments-$firmId',
        table: 'appointments',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) => _upsertAppointment(row),
        onDelete: (row) => _deleteAppointment(row['id'] as String),
      );

      // Use the app-internal user UUID (users.id), NOT the Supabase auth UUID,
      // because owner_id and access_given_to store the app row UUID.
      final appUserId = Globals.userDetails?.id ?? '';

      _subscribeTable(
        channelId: 'realtime-appointment_access-owner-$firmId',
        table: 'appointment_access',
        filter: 'owner_id=eq.$appUserId',
        onUpsert: (row) => _upsertAppointmentAccess(row),
        onDelete: (row) => _deleteAppointmentAccess(row['id'] as String),
      );

      _subscribeTable(
        channelId: 'realtime-appointment_access-recipient-$firmId',
        table: 'appointment_access',
        filter: 'access_given_to=eq.$appUserId',
        onUpsert: (row) async {
          // Check if this is a change to existing access (not a brand-new grant)
          // by comparing with the locally stored record before upserting.
          await _checkAndNotifyAppointmentAccessChange(row);
          await _upsertAppointmentAccess(row);
        },
        onDelete: (row) async {
          await _deleteAppointmentAccess(row['id'] as String);
          _showAppointmentAccessChangedDialog();
        },
      );

      _subscribeTable(
        channelId: 'realtime-clients-$firmId',
        table: 'clients',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) => _upsertClients(row),
        onDelete: (row) => _deleteClients(row['id'] as String),
      );

      _subscribeTable(
        channelId: 'realtime-permissions-$firmId',
        table: 'permissions',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) => _upsertPermission(row),
        onDelete: (row) => _deletePermission(row['id'] as String),
      );

      _subscribeTable(
        channelId: 'realtime-global_approval-$firmId',
        table: 'global_approval',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) async {
          if (row['status']?.toString().toLowerCase() == 'pending') {
            await _upsertGlobalApproval(row);
          } else {
            await _deleteGlobalApproval(row['id'] as String);
          }
        },
        onDelete: (row) => _deleteGlobalApproval(row['id'] as String),
      );

      _subscribeTable(
        channelId: 'realtime-services-$firmId',
        table: 'services',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) => _upsertServices(row),
        onDelete: (row) => _deleteServices(row['id'] as String),
      );

      _subscribeTable(
        channelId: 'realtime-recurring_expense_header-$firmId',
        table: 'recurring_expense_header',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) => _upsertRecurringExpenseHeaders(row),
        onDelete: (row) => _deleteRecurringExpenseHeaders(row['id'] as String),
      );

      _subscribeTable(
        channelId: 'realtime-expenses-$firmId',
        table: 'expenses',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) => _upsertExpenses(row),
        onDelete: (row) => _deleteExpenses(row['id'] as String),
      );

      _subscribeTable(
        channelId: 'realtime-invoice-$firmId',
        table: 'invoice',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) => _upsertInvoices(row),
        onDelete: (row) => _deleteInvoices(row['id'] as String),
      );

      _subscribeTable(
        channelId: 'realtime-invoice_settings-$firmId',
        table: 'invoice_settings',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) => _upsertInvoiceSettings(row),
        onDelete: (row) => _deleteInvoiceSettings(row['id'] as String),
      );

      _subscribeTable(
        channelId: 'realtime-receipt_payment-$firmId',
        table: 'receipt_payment',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) => _upsertReceiptPayment(row),
        onDelete: (row) => _deleteReceiptPayment(row['id'] as String),
      );

      _subscribeTable(
        channelId: 'realtime-file_manager-$firmId',
        table: 'file_manager',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) => _upsertFileManager(row),
        onDelete: (row) => _deleteFileManager(row['id'] as String),
      );

      _subscribeTable(
        channelId: 'realtime-attendance-$firmId',
        table: 'attendance',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) => _upsertAttendance(row),
        onDelete: (row) => _deleteAttendance(row['id'] as String),
      );

      _subscribeTable(
        channelId: 'realtime-attendance_configuration-$firmId',
        table: 'attendance_configuration',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) => _upsertAttendanceConfiguration(row),
        onDelete: (row) => _deleteAttendanceConfiguration(row['id'] as String),
      );

      _subscribeTable(
        channelId: 'realtime-loan_configuration-$firmId',
        table: 'loan_configuration',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) => _upsertLoanConfiguration(row),
        onDelete: (row) => _deleteLoanConfiguration(row['id'] as String),
      );

      _subscribeTable(
        channelId: 'realtime-payroll_configuration-$firmId',
        table: 'payroll_configuration',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) => _upsertPayrollConfiguration(row),
        onDelete: (row) => _deletePayrollConfiguration(row['id'] as String),
      );

      // Subscribe to loan for this firm
      _subscribeTable(
        channelId: 'realtime-loan-$firmId',
        table: 'loan',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) => _upsertLoan(row),
        onDelete: (row) => _deleteLoan(row['id'] as String),
      );

      // Subscribe to leave_type for this firm
      _subscribeTable(
        channelId: 'realtime-leave_type-$firmId',
        table: 'leave_type',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) => _upsertLeaveType(row),
        onDelete: (row) => _deleteLeaveType(row['id'] as String),
      );

      // Subscribe to leaves for this firm
      _subscribeTable(
        channelId: 'realtime-leaves-$firmId',
        table: 'leaves',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) => _upsertLeave(row),
        onDelete: (row) => _deleteLeave(row['id'] as String),
      );

      // Subscribe to leave_package for this firm
      _subscribeTable(
        channelId: 'realtime-leave_package-$firmId',
        table: 'leave_package',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) => _upsertLeavePackage(row),
        onDelete: (row) => _deleteLeavePackage(row['id'] as String),
      );

      // Subscribe to holiday_list for this firm
      _subscribeTable(
        channelId: 'realtime-holiday_list-$firmId',
        table: 'holiday_list',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) => _upsertHolidayList(row),
        onDelete: (row) => _deleteHolidayList(row['id'] as String),
      );

      // Subscribe to gst. The realtime client cannot express an OR filter
      // (firm_id == this firm OR firm_id IS NULL for apply_to_all rows), so
      // subscribe to all gst changes and filter client-side.
      _subscribeTable(
        channelId: 'realtime-gst-$firmId',
        table: 'gst',
        onUpsert: (row) {
          final rowFirmId = row['firm_id'] as String?;
          if (rowFirmId == null || rowFirmId == firmId) {
            return _upsertGst(row);
          }
          return Future.value();
        },
        onDelete: (row) {
          final rowFirmId = row['firm_id'] as String?;
          if (rowFirmId == null || rowFirmId == firmId) {
            return _deleteGst(row['id'] as String);
          }
          return Future.value();
        },
      );

      // Subscribe to per_emp_salary for this firm
      _subscribeTable(
        channelId: 'realtime-per_emp_salary-$firmId',
        table: 'per_emp_salary',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) => _upsertPerEmpSalary(row),
        onDelete: (row) => _deletePerEmpSalary(row['id'] as String),
      );

      // Subscribe to emp_bank_details for this firm
      _subscribeTable(
        channelId: 'realtime-emp_bank_details-$firmId',
        table: 'emp_bank_details',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) => _upsertEmpBankDetails(row),
        onDelete: (row) => _deleteEmpBankDetails(row['id'] as String),
      );

      // Subscribe to per_employee_pf_config for this firm
      _subscribeTable(
        channelId: 'realtime-per_employee_pf_config-$firmId',
        table: 'per_employee_pf_config',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) => _upsertPerEmployeePfConfig(row),
        onDelete: (row) => _deletePerEmployeePfConfig(row['id'] as String),
      );

      // Subscribe to payslip_list for this firm
      _subscribeTable(
        channelId: 'realtime-payslip_list-$firmId',
        table: 'payslip_list',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) => _upsertPayslipList(row),
        onDelete: (row) => _deletePayslipList(row['id'] as String),
      );

      // Subscribe to emp_payroll_addition for this firm
      _subscribeTable(
        channelId: 'realtime-emp_payroll_addition-$firmId',
        table: 'emp_payroll_addition',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) => _upsertEmpPayrollAddition(row),
        onDelete: (row) => _deleteEmpPayrollAddition(row['id'] as String),
      );

      // Subscribe to emp_payroll_deduction for this firm
      _subscribeTable(
        channelId: 'realtime-emp_payroll_deduction-$firmId',
        table: 'emp_payroll_deduction',
        filter: 'firm_id=eq.$firmId',
        onUpsert: (row) => _upsertEmpPayrollDeduction(row),
        onDelete: (row) => _deleteEmpPayrollDeduction(row['id'] as String),
      );

      // Let the joins finish so the pull that follows cannot slip into the gap
      // before the subscriptions are live. Not fatal if some are still joining;
      // the next sync's overlap window covers that.
      await _awaitChannelsUp(const Duration(seconds: 5));
    } finally {
      _isSubscribing = false;
    }
  }

  /// Cancel all open Realtime channels.
  static Future<void> dispose() async {
    // Detach first so status callbacks fired by the removals below are ignored.
    final old = List<RealtimeChannel>.of(_channels);
    _channels.clear();
    _channelUp.clear();
    _subscribedKey = null;
    _reconnectSyncTimer?.cancel();
    for (final channel in old) {
      await _supa.removeChannel(channel);
    }
    // Intentionally avoiding _supa.removeAllChannels() here
    // because it destroys streams managed by other services (like NotificationService)
  }

  // ──────────────────────────────────────────────────────────────
  //  PRIVATE HELPERS
  // ──────────────────────────────────────────────────────────────

  /// Creates a generic Realtime subscription on a single table.
  static void _subscribeTable({
    required String channelId,
    required String table,
    String? filter,
    required Future<void> Function(Map<String, dynamic>) onUpsert,
    required Future<void> Function(Map<String, dynamic>) onDelete,
  }) {
    final RealtimeChannel channel;

    channel = _supa
        .channel(channelId)
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: table,
          filter: filter != null
              ? PostgresChangeFilter(
                  type: PostgresChangeFilterType.eq,
                  column: filter.split('=').first,
                  value: filter
                      .split('=')
                      .last
                      .replaceAll('eq.', '')
                      .replaceAll('cs.', ''),
                )
              : null,
          callback: (payload) async {
            try {
              // Realtime events must NOT move Globals.lastDownloadedAt. The
              // socket can miss events while down; if a later event advanced
              // the watermark past them, the next incremental sync would never
              // fetch them. Only a fully successful syncAll moves it.
              if (payload.eventType == PostgresChangeEvent.delete) {
                await onDelete(payload.oldRecord);
                return;
              }

              var row = payload.newRecord;
              // A large unchanged encrypted value may be missing from the
              // event: read the whole row rather than blank it locally.
              if (E2eeSync.isIncompleteRecord(table, row) &&
                  row['id'] != null) {
                final full = await _supa
                    .from(table)
                    .select()
                    .eq('id', row['id'] as Object)
                    .maybeSingle();
                if (full == null) return;
                row = full;
              }
              if (row['row_deleted'] == true) {
                await onDelete(row);
              } else {
                // A hearing/task for a case that is not on this device (an
                // old case outside the sync scope) brings its case along; an
                // old case edited now brings its hearing history.
                final before = await SyncOnDemand.localIdsBefore(table, [row]);
                await onUpsert(row);
                await SyncOnDemand.afterRemoteRows(table, [row], before);
              }
            } catch (e, st) {
              debugPrint('Sync: realtime handler error for $table: $e');
              debugPrint('$st');
            }
          },
        );

    _channels.add(channel);
    _channelUp[channel] = false;
    var wasDown = false;
    channel.subscribe((status, [error]) {
      // Disposed channels report `closed` on the way out - ignore them.
      if (!_channelUp.containsKey(channel)) return;
      if (status == RealtimeSubscribeStatus.subscribed) {
        _channelUp[channel] = true;
        debugPrint('Sync: Realtime for $table SUBSCRIBED successfully.');
        if (wasDown) {
          // Rejoined after a drop: events in between were never replayed.
          wasDown = false;
          _onRealtimeReconnected();
        }
        return;
      }
      _channelUp[channel] = false;
      wasDown = true;
      if (status == RealtimeSubscribeStatus.timedOut ||
          status == RealtimeSubscribeStatus.closed) {
        // Only log timeout/closed as warning, not error - Supabase auto-reconnects
        debugPrint(
          'Sync: Realtime for $table is $status. Will auto-reconnect.',
        );
      } else {
        debugPrint(
          'Sync: Realtime status for $table is $status. Error (if any): $error.',
        );
      }
    });
  }

  // ──────────────────────────────────────────────────────────────
  //  1. FIRMS
  // ──────────────────────────────────────────────────────────────

  /// Downloads (once) every firm member's photo and the firm logo into the
  /// persistent image cache. Already cached photos cost only a lookup.
  static Future<void> _prefetchProfileImages() async {
    try {
      final query = _db.selectOnly(_db.appUsers)
        ..addColumns([_db.appUsers.userImage]);
      final rows = await query.get();
      await StorageImageCache.prefetch([
        Globals.firmDetails?.firmLogo,
        Globals.userDetails?.userImage,
        ...rows.map((r) => r.read(_db.appUsers.userImage)),
      ]);
    } catch (e) {
      debugPrint('SyncAll: profile image prefetch failed: $e');
    }
  }

  static Future<void> _updateFirmGlobals(Map<String, dynamic> row) async {
    try {
      final firm = FirmModel.fromJson(row);
      Globals.firmDetails = firm;
      Globals.firmConfirmedByServer.value = true;
      unawaited(StorageImageCache.prefetch([firm.firmLogo]));
      debugPrint('Sync: Updated Globals.firmDetails from realtime');
      // Re-fetch subscription when firm's subscription_id changes
      await _syncSubscription();
    } catch (e) {
      debugPrint('Sync: Error updating Globals.firmDetails: $e');
    }
  }

  static Future<void> _clearFirmGlobals() async {
    Globals.firmDetails = null;
    Globals.subscriptionDetails = null;
    debugPrint('Sync: Cleared Globals.firmDetails from realtime (delete)');
  }

  // ──────────────────────────────────────────────────────────────
  //  SUBSCRIPTIONS
  // ──────────────────────────────────────────────────────────────

  /// Fetches the subscription row matching the firm's subscription_id
  /// and stores it in [Globals.subscriptionDetails].
  static Future<void> _syncSubscription() async {
    final subscriptionId = Globals.firmDetails?.subscriptionId;
    if (subscriptionId == null) {
      Globals.subscriptionDetails = null;
      return;
    }
    try {
      final res = await _supa
          .from('subscriptions')
          .select()
          .eq('id', subscriptionId)
          .maybeSingle()
          .timeout(_pageTimeout);
      if (res != null) {
        Globals.subscriptionDetails = SubscriptionModel.fromJson(res);
        debugPrint('Sync: ✓ Fetched subscription: ${res['subscription_name']}');
      } else {
        Globals.subscriptionDetails = null;
        debugPrint('Sync: No subscription found for id=$subscriptionId');
      }
    } catch (e) {
      debugPrint('Sync: ✗ Error fetching subscription: $e');
      if (_measureSyncBytes) rethrow;
    }
  }

  static Future<void> _updateSubscriptionGlobals(
    Map<String, dynamic> row,
  ) async {
    try {
      Globals.subscriptionDetails = SubscriptionModel.fromJson(row);
      debugPrint('Sync: Updated Globals.subscriptionDetails from realtime');
    } catch (e) {
      debugPrint('Sync: Error updating Globals.subscriptionDetails: $e');
    }
  }

  static Future<void> _clearSubscriptionGlobals() async {
    Globals.subscriptionDetails = null;
    debugPrint(
      'Sync: Cleared Globals.subscriptionDetails from realtime (delete)',
    );
  }

  // ──────────────────────────────────────────────────────────────
  //  NOTIFICATION READ STATE
  // ──────────────────────────────────────────────────────────────

  static Future<void> _syncLastNotificationReadAt() async {
    final authId = _supa.auth.currentUser?.id;
    if (authId == null) return;

    try {
      final res = await _supa
          .from('last_notification_updated_at')
          .select()
          .eq('id', authId)
          .maybeSingle();
      if (res != null) {
        await _recordDownloadedBytes(res);
        final lastReadStr = res['last_updated_at'] as String?;
        if (lastReadStr != null) {
          lastNotificationReadAt.value = DateTime.tryParse(lastReadStr);
          debugPrint(
            'Sync: ✓ Fetched last_notification_updated_at: $lastReadStr',
          );
        }
      }
    } catch (e) {
      debugPrint('Sync: ✗ Error syncing last_notification_updated_at: $e');
    }
  }

  // ──────────────────────────────────────────────────────────────
  //  2. DESIGNATIONS (has show_to_all)
  // ──────────────────────────────────────────────────────────────

  static Future<void> _syncDesignation(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    // Pull rows where show_to_all is true OR firm_id matches.
    var globalQuery = _supa
        .from('designation')
        .select()
        .eq('show_to_all', true);
    var firmQuery = _supa.from('designation').select().eq('firm_id', firmId);

    if (minUpdatedAt != null) {
      globalQuery = globalQuery.gte(
        'updated_at',
        minUpdatedAt.toIso8601String(),
      );
      firmQuery = firmQuery.gte('updated_at', minUpdatedAt.toIso8601String());
    }

    // Fetch both halves concurrently (each half already pages in parallel
    // batches via [_pagedBatches]), then merge with first-wins dedup.
    final results = await Future.wait([
      _fetchAllRowsParallel(globalQuery),
      _fetchAllRowsParallel(firmQuery),
    ]);

    final seen = <String>{};
    for (final rows in results) {
      for (final row in rows) {
        final id = row['id'] as String;
        if (seen.add(id)) {
          if (row['row_deleted'] == true) {
            await _deleteDesignation(id);
          } else {
            await _upsertDesignation(row);
          }
        }
      }
    }
  }

  static Future<void> _upsertDesignation(Map<String, dynamic> row) async {
    await _db
        .into(_db.designation)
        .insertOnConflictUpdate(
          DesignationCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            designationName: Value(row['designation_name'] as String?),
            firmId: Value(row['firm_id'] as String?),
            reportsToIds: Value(idListToDrift(row['reports_to'])),
            showToAll: Value(_parseBool(row['show_to_all'])),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
          ),
        );
  }

  static Future<void> _deleteDesignation(String id) async {
    await (_db.delete(_db.designation)..where((t) => t.id.equals(id))).go();
  }

  // ──────────────────────────────────────────────────────────────
  //  3. APP USERS (mapped to 'users' table in Supabase)
  // ──────────────────────────────────────────────────────────────

  static Future<void> _syncAppUsers(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    var query = _supa.from('users').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    }
    await for (final row in _pagedRows(query.eq('firm_id', firmId))) {
      if (row['row_deleted'] == true) {
        await _deleteAppUser(row['id'] as String);
      } else {
        await _upsertAppUser(row);
      }
    }
  }

  static Future<void> _upsertAppUser(Map<String, dynamic> row) async {
    // A changed photo arrives as a new URL; cache it right away.
    unawaited(StorageImageCache.prefetch([row['user_image'] as String?]));
    // 1. Update Drift database
    await _db
        .into(_db.appUsers)
        .insertOnConflictUpdate(
          AppUsersCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            email: Value(row['email'] as String?),
            name: Value(row['name'] as String?),
            isUser: Value(row['user'] as bool?),
            admin: Value(row['admin'] as bool?),
            designationId: Value(row['designation_id'] as String?),
            dob: Value(_parseDateTime(row['dob'])),
            landmark: Value(row['landmark'] as String?),
            city: Value(row['city'] as String?),
            state: Value(row['state'] as String?),
            pincode: Value(row['pincode'] as String?),
            enrolementNumber: Value(row['enrolement_number'] as String?),
            enrolementFilePath: Value(row['enrolement_file_path'] as String?),
            enrolementFilePathSize: Value(
              row['enrolement_file_path_size'] != null
                  ? (row['enrolement_file_path_size'] as num).toDouble()
                  : null,
            ),
            adharNumber: Value(row['adhar_number'] as String?),
            adharFilePath: Value(row['adhar_file_path'] as String?),
            adharFilePathSize: Value(
              row['adhar_file_path_size'] != null
                  ? (row['adhar_file_path_size'] as num).toDouble()
                  : null,
            ),
            phoneNumber: Value(row['phone_number'] as String?),
            emargencyPhoneNumber: Value(
              row['emargency_phone_number'] as String?,
            ),
            emargencyRelation: Value(row['emargency_relation'] as String?),
            gender: Value(row['gender'] as String?),
            employeeId: Value(row['employee_id'] as String?),
            hasEnrolementNo: Value(_parseBool(row['has_enrolement_no'])),
            firmId: Value(row['firm_id'] as String?),
            terminated: Value(_parseBool(row['terminated'])),
            managerIds: Value(idListToDrift(row['assigned_to'])),
            adminAdvocate: Value(_parseBool(row['admin_advocate'])),
            userImage: Value(row['user_image'] as String?),
            userImageSize: Value(
              row['user_image_size'] != null
                  ? (row['user_image_size'] as num).toDouble()
                  : null,
            ),
            joiningDate: Value(_parseDateTime(row['joining_date'])),
            terminatedAt: Value(_parseDateTime(row['terminated_at'])),
            lastWorkingDate: Value(_parseDateTime(row['last_working_date'])),
            userId: Value(row['user_id'] as String?),
            firmCreated: Value(_parseBool(row['firm_created'])),
            userDetailsCreated: Value(_parseBool(row['user_details_created'])),
            emailVerifiedForEmp: Value(
              _parseBool(row['email_verified_for_emp']),
            ),
            employeeFirstLogin: Value(_parseBool(row['employee_first_login'])),
            pin: Value(row['pin'] as int?),
            screenTimeout: Value(row['screen_timeout'] as int?),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
          ),
        );

    // 2. Update Globals.userDetails if this is the authenticated user
    final authUserId = _supa.auth.currentUser?.id;
    if (authUserId != null && row['user_id'] == authUserId) {
      try {
        var user = UserModel.fromJson(row);
        // Never let a stale realtime payload flip onboarding flags back to
        // false. These only ever go false -> true, so a `false` arriving after
        // we already know they're true means the payload predates our write
        // (replication lag) and would wrongly re-trigger the onboarding
        // dialogs via userDetailsListenable.
        final prev = Globals.userDetails;
        if (prev != null) {
          user = user.copyWith(
            firmCreated: user.firmCreated || prev.firmCreated,
            userDetailsCreated:
                user.userDetailsCreated || prev.userDetailsCreated,
          );
        }
        Globals.userDetails = user;
        debugPrint('Sync: Updated Globals.userDetails from realtime');
      } catch (e) {
        debugPrint('Sync: Error updating Globals.userDetails: $e');
      }
    }
  }

  static Future<void> _deleteAppUser(String id) async {
    // Check if we're deleting the current user's record
    final currentUserId = Globals.userDetails?.id;
    if (currentUserId != null && id == currentUserId) {
      Globals.userDetails = null;
      debugPrint('Sync: Cleared Globals.userDetails from realtime (delete)');
    }
    await (_db.delete(_db.appUsers)..where((t) => t.id.equals(id))).go();
  }

  // ──────────────────────────────────────────────────────────────
  //  4. DISTRICTS
  // ──────────────────────────────────────────────────────────────

  /// Districts are global data — the `firm_id` column no longer exists on the
  /// `district` table (Supabase or Drift), so every user fetches all rows.
  static Future<void> _syncDistricts({DateTime? minUpdatedAt}) async {
    var query = _supa.from('district').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    }
    await for (final rows in _pagedBatches(query)) {
      final deletes = <String>[];
      final upserts = <DistrictsCompanion>[];
      for (final row in rows) {
        if (row['row_deleted'] == true) {
          deletes.add(row['id'] as String);
        } else {
          upserts.add(
            DistrictsCompanion(
              id: Value(row['id'] as String),
              createdAt: Value(
                _parseDateTime(row['created_at']) ?? DateTime.now(),
              ),
              districtName: Value(row['district_name'] as String?),
              state: Value(row['state'] as String?),
              updatedAt: Value(_parseDateTime(row['updated_at'])),
              rowDeleted: row.containsKey('row_deleted')
                  ? Value(row['row_deleted'] as bool? ?? false)
                  : const Value.absent(),
            ),
          );
        }
      }
      if (deletes.isNotEmpty) {
        await (_db.delete(
          _db.districts,
        )..where((t) => t.id.isIn(deletes))).go();
      }
      if (upserts.isNotEmpty) {
        await _db.batch((b) {
          b.insertAllOnConflictUpdate(_db.districts, upserts);
        });
      }
    }
  }

  static Future<void> _upsertDistrict(Map<String, dynamic> row) async {
    await _db
        .into(_db.districts)
        .insertOnConflictUpdate(
          DistrictsCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            districtName: Value(row['district_name'] as String?),
            state: Value(row['state'] as String?),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
          ),
        );
  }

  static Future<void> _deleteDistrict(String id) async {
    await (_db.delete(_db.districts)..where((t) => t.id.equals(id))).go();
  }

  // ──────────────────────────────────────────────────────────────
  //  11. CASES
  // ──────────────────────────────────────────────────────────────

  static Future<void> _syncCases(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    var query = _supa.from('cases').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    }
    await _applyTableRows(
      'cases',
      query.eq('firm_id', firmId),
      full: minUpdatedAt == null,
      (row) async {
        if (row['row_deleted'] == true) {
          await _deleteCase(row['id'] as String);
        } else {
          await _upsertCase(row);
        }
      },
    );
  }

  static Future<void> _upsertCase(Map<String, dynamic> row) async {
    final decrypted = await E2eeSync.decrypt('cases', row);
    if (decrypted == null) return;
    row = decrypted;
    await _db
        .into(_db.cases)
        .insertOnConflictUpdate(
          CasesCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            state: Value(row['state'] as String?),
            district: Value(row['district'] as String?),
            districtId: Value(row['district_id'] as String?),
            court: Value(row['court'] as String?),
            highCourt: Value(row['high_court'] as String?),
            bench: Value(row['bench'] as String?),
            tribunal: Value(row['tribunal'] as String?),
            subBench: Value(row['sub_bench'] as String?),
            tribunalLocation: Value(row['tribunal_location'] as String?),
            courtComplex: Value(row['court_complex'] as String?),
            courtComplexId: Value(row['court_complex_id'] as String?),
            caseFillingDate: Value(_parseDateTime(row['case_filling_date'])),
            caseNumber: Value(row['case_number'] as String?),
            caseType: Value(row['case_type'] as String?),
            cnrNumber: Value(row['cnr_number'] as String?),
            courtProceeding: Value(row['court_proceeding'] as String?),
            caseStatus: Value(row['case_status'] as String?),
            decisionDate: Value(_parseDateTime(row['decision_date'])),
            verdict: Value(row['verdict'] as String?),
            firmId: Value(row['firm_id'] as String?),
            applicantAdvocateId: Value(row['applicant_advocate_id'] as String?),
            applicantAdvocateName: Value(
              row['applicant_advocate_name'] as String?,
            ),
            respondentAdvocateId: Value(
              row['respondent_advocate_id'] as String?,
            ),
            respondentAdvocateName: Value(
              row['respondent_advocate_name'] as String?,
            ),
            courtNumber: Value(row['court_number'] as String?),
            judge: Value(row['judge'] as String?),
            caseFillingType: Value(row['case_filling_type'] as String?),
            finalOrderJudgementFile: Value(
              row['final_order_judgement_file'] as String?,
            ),
            finalOrderJudgementFileSize: Value(
              row['final_order_judgement_file_size'] != null
                  ? (row['final_order_judgement_file_size'] as num).toDouble()
                  : null,
            ),
            diaryNo: Value(row['diary_no'] as String?),
            applicantClientId: Value(row['applicant_client_id'] as String?),
            respondentClientId: Value(row['respondent_client_id'] as String?),
            applicantName: Value(row['applicant_name'] as String?),
            respondentName: Value(row['respondent_name'] as String?),
            applicantAddress: Value(row['applicant_address'] as String?),
            respondentAddress: Value(row['respondent_address'] as String?),
            applicantContactNumber: Value(
              row['applicant_contact_number'] as String?,
            ),
            respondentContactNumber: Value(
              row['respondent_contact_number'] as String?,
            ),
            // jsonb: text from a plain row, a decoded list from an
            // encrypted one (see E2eeRows.cloudValue).
            applicantAdvocateLogs: Value(
              _parseJsonField(row['applicant_advocate_logs']),
            ),
            respondentAdvocateLogs: Value(
              _parseJsonField(row['respondent_advocate_logs']),
            ),
            policeStation: Value(row['police_station'] as String?),
            investigationOfficer: Value(
              row['investigation_officer'] as String?,
            ),
            underSection: Value(row['under_section'] as String?),
            firNumber: Value(row['fir_number'] as String?),
            investigationOfficerContactNumber: Value(
              row['investigation_officer_contact_number'] as String?,
            ),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
          ),
        );
  }

  static Future<void> _deleteCase(String id) async {
    await (_db.delete(_db.cases)..where((t) => t.id.equals(id))).go();
  }

  // ──────────────────────────────────────────────────────────────
  //  12. HEARING DATES
  // ──────────────────────────────────────────────────────────────

  static Future<void> _syncHearingDates(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    var query = _supa.from('hearing_date').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    }
    await _applyTableRows(
      'hearing_date',
      query.eq('firm_id', firmId),
      full: minUpdatedAt == null,
      (row) async {
        if (row['row_deleted'] == true) {
          await _deleteHearingDate(row['id'] as String);
        } else {
          await _upsertHearingDate(row);
        }
      },
    );
  }

  static Future<void> _upsertHearingDate(Map<String, dynamic> row) async {
    final decrypted = await E2eeSync.decrypt('hearing_date', row);
    if (decrypted == null) return;
    row = decrypted;
    await _db
        .into(_db.hearingDates)
        .insertOnConflictUpdate(
          HearingDatesCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            date: Value(_parseDateTime(row['date'])),
            caseId: Value(row['case_id'] as String?),
            firmId: Value(row['firm_id'] as String?),
            summary: Value(row['summary'] as String?),
            assignedTo: Value(row['assigned_to'] as String?),
            hearingMode: Value(row['hearing_mode'] as String?),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
          ),
        );
  }

  static Future<void> _deleteHearingDate(String id) async {
    await (_db.delete(_db.hearingDates)..where((t) => t.id.equals(id))).go();
  }

  // ──────────────────────────────────────────────────────────────
  //  13. APP TASKS
  // ──────────────────────────────────────────────────────────────

  static Future<void> _syncAppTasks(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    var query = _supa.from('tasks').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    }
    await _applyTableRows(
      'tasks',
      query.eq('firm_id', firmId),
      full: minUpdatedAt == null,
      (row) async {
        if (row['row_deleted'] == true) {
          await _deleteAppTask(row['id'] as String);
        } else {
          await _upsertAppTask(row);
        }
      },
    );
  }

  /// Re-reads [ids] of [table] ('tasks' or 'assigned_task') from the cloud
  /// and writes them to Drift, bypassing the in-flight guard. Rows missing or
  /// soft-deleted in the cloud are removed locally. Used by LocalToCloud after
  /// a write so the local copy always ends up equal to the server's.
  static Future<void> refreshRowsFromCloud(
    String table,
    List<String> ids,
  ) async {
    if (ids.isEmpty) return;
    final rows = await _supa.from(table).select().inFilter('id', ids);
    final found = <String>{};
    for (final row in rows) {
      final id = row['id'] as String;
      found.add(id);
      final deleted = row['row_deleted'] == true;
      if (table == 'tasks') {
        deleted
            ? await _deleteAppTask(id)
            : await _upsertAppTask(row, force: true);
      } else if (table == 'assigned_task') {
        deleted
            ? await _deleteAssignedTask(id)
            : await _upsertAssignedTask(row, force: true);
      }
    }
  }

  static Future<void> _upsertAppTask(
    Map<String, dynamic> row, {
    bool force = false,
  }) async {
    final decrypted = await E2eeSync.decrypt('tasks', row);
    if (decrypted == null) return;
    row = decrypted;
    // A local write to this row is still being saved: this (older) copy must
    // not overwrite it. LocalToCloud re-reads the row when the save is done.
    if (!force && LocalToCloud.isRowSyncing('tasks', row['id'] as String)) {
      return;
    }
    await _db
        .into(_db.appTasks)
        .insertOnConflictUpdate(
          AppTasksCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            caseId: Value(row['case_id'] as String?),
            firmId: Value(row['firm_id'] as String?),
            taskType: Value(row['task_type'] as String?),
            pending: Value(_parseBool(row['pending'])),
            taskDetails: Value(row['task_details'] as String?),
            taskCreatedBy: Value(row['task_created_by'] as String?),
            taskPriority: Value(row['task_priority'] as String?),
            dueDate: Value(_parseDateTime(row['due_date'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
          ),
        );
  }

  static Future<void> _deleteAppTask(String id) async {
    await (_db.delete(_db.appTasks)..where((t) => t.id.equals(id))).go();
  }

  // ──────────────────────────────────────────────────────────────
  //  15. ASSIGNED TASKS
  // ──────────────────────────────────────────────────────────────

  static Future<void> _syncAssignedTasks(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    var query = _supa.from('assigned_task').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    }
    await _applyTableRows(
      'assigned_task',
      query.eq('firm_id', firmId),
      full: minUpdatedAt == null,
      (row) async {
        if (row['row_deleted'] == true) {
          await _deleteAssignedTask(row['id'] as String);
        } else {
          await _upsertAssignedTask(row);
        }
      },
    );
  }

  static Future<void> _upsertAssignedTask(
    Map<String, dynamic> row, {
    bool force = false,
  }) async {
    final decrypted = await E2eeSync.decrypt('assigned_task', row);
    if (decrypted == null) return;
    row = decrypted;
    if (!force &&
        LocalToCloud.isRowSyncing('assigned_task', row['id'] as String)) {
      return;
    }
    await _db
        .into(_db.assignedTasks)
        .insertOnConflictUpdate(
          AssignedTasksCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            actualSubmittedDate: Value(
              _parseDateTime(row['actual_submitted_date']),
            ),
            firmId: Value(row['firm_id'] as String?),
            expectedSubmissionDate: Value(
              _parseDateTime(row['expected_submission_date']),
            ),
            redoReason: Value(row['redo_reason'] as String?),
            pending: Value(_parseBool(row['pending'])),
            redo: Value(_parseBool(row['redo'])),
            submitted: Value(_parseBool(row['submitted'])),
            assignedTo: Value(row['assigned_to'] as String?),
            taskId: Value(row['task_id'] as String?),
            submissionMessage: Value(row['submission_message'] as String?),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
            logs: Value(_parseJsonField(row['logs'])),
          ),
        );
  }

  static Future<void> _deleteAssignedTask(String id) async {
    await (_db.delete(_db.assignedTasks)..where((t) => t.id.equals(id))).go();
  }

  // ──────────────────────────────────────────────────────────────
  //  16. APPOINTMENTS
  // ──────────────────────────────────────────────────────────────

  static Future<void> _syncAppointments(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    // Use the app-internal user UUID (users.id), NOT the Supabase auth UUID,
    // because appointment_for and access_given_to store the app row UUID.
    final userId = Globals.userDetails?.id;

    // 1. Fetch own appointments (or all if admin — RLS handles this)
    var query = _supa.from('appointments').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    }
    final syncedIds = <String>{};
    if (minUpdatedAt == null && _scopedSyncAvailable) {
      // Full download: only the in-scope appointments. Appointments are
      // readable firm-wide (RLS), so this already includes every appointment
      // shared with this user; the access-granted pass below is not needed.
      var unavailable = false;
      await for (final rows in _scopedBatches(
        'appointments',
        () => unavailable = true,
      )) {
        await _applyAppointmentRows(rows);
      }
      if (!unavailable) return;
      _scopedSyncAvailable = false;
    }
    await for (final ownRows in _pagedBatches(query.eq('firm_id', firmId))) {
      await _applyAppointmentRows(ownRows);
      syncedIds.addAll(ownRows.map((row) => row['id'] as String));
    }

    // 2. Also fetch appointments for users who have granted access to the current user.
    //    This covers the case where RLS prevents the firm-wide query from returning
    //    other users' appointments.
    if (userId != null) {
      try {
        // Get all appointment_access rows where access_given_to == currentUser
        // Collect only distinct owner IDs; the access table itself may exceed
        // the server's row limit even when few owners have granted access.
        final ownerIds = <String>{};
        await for (final row in _pagedRows(
          _supa
              .from('appointment_access')
              .select('owner_id')
              .eq('access_given_to', userId)
              .eq('row_deleted', false),
        )) {
          final ownerId = row['owner_id'] as String?;
          if (ownerId != null) ownerIds.add(ownerId);
        }

        var accessedCount = 0;
        final owners = ownerIds.toList();
        // Bound IN-filter URLs as well as the result pages. Owner chunks are
        // fetched in small parallel batches (each chunk already pages its own
        // rows in parallel via [_pagedBatches]).
        const ownerChunkSize = 100;
        const ownerChunkConcurrency = 3;
        for (
          var start = 0;
          start < owners.length;
          start += ownerChunkSize * ownerChunkConcurrency
        ) {
          final chunkEnds = <int>[];
          for (var c = 0; c < ownerChunkConcurrency; c++) {
            final s = start + c * ownerChunkSize;
            if (s >= owners.length) break;
            chunkEnds.add(s);
          }
          final counts = await Future.wait(
            chunkEnds.map((s) async {
              final end = (s + ownerChunkSize).clamp(0, owners.length);
              var accessQuery = _supa
                  .from('appointments')
                  .select()
                  .eq('firm_id', firmId)
                  .inFilter('appointment_for', owners.sublist(s, end));
              if (minUpdatedAt != null) {
                accessQuery = accessQuery.gte(
                  'updated_at',
                  minUpdatedAt.toIso8601String(),
                );
              }
              var count = 0;
              await for (final accessedRows in _pagedBatches(accessQuery)) {
                count += accessedRows.length;
                await _applyAppointmentRows(
                  accessedRows
                      .where((row) => syncedIds.add(row['id'] as String))
                      .toList(),
                );
              }
              return count;
            }),
          );
          accessedCount += counts.fold(0, (a, b) => a + b);
        }
        if (owners.isNotEmpty) {
          debugPrint(
            'Sync: ✓ Fetched $accessedCount access-granted appointments for $userId',
          );
        }
      } catch (e) {
        debugPrint('Sync: ✗ Error fetching access-granted appointments: $e');
        if (_measureSyncBytes) rethrow;
      }
    }
  }

  /// Commit appointments in small transactions so Drift's watchers receive
  /// one update per batch, not one update for every downloaded row.
  static Future<void> _applyAppointmentRows(
    List<Map<String, dynamic>> rows,
  ) async {
    const batchSize = 100;
    for (var start = 0; start < rows.length; start += batchSize) {
      final end = (start + batchSize).clamp(0, rows.length);
      await _db.transaction(() async {
        for (var i = start; i < end; i++) {
          final row = rows[i];
          if (row['row_deleted'] == true) {
            await _deleteAppointment(row['id'] as String);
          } else {
            await _upsertAppointment(row);
          }
        }
      });
    }
  }

  static Future<void> _upsertAppointment(Map<String, dynamic> row) async {
    await _db
        .into(_db.appointments)
        .insertOnConflictUpdate(
          AppointmentsCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            firmId: Value(row['firm_id'] as String?),
            customerName: Value(row['customer_name'] as String?),
            appointmentDate: Value(_parseDateTime(row['appointment_date'])),
            customerPhoneNumber: Value(row['customer_phone_number'] as String?),
            customerEmail: Value(row['customer_email'] as String?),
            customerType: Value(row['customer_type'] as String?),
            message: Value(row['message'] as String?),
            createdBy: Value(row['created_by'] as String?),
            clientId: Value(row['client_id'] as String?),
            fromTime: Value(_parseDateTime(row['from_time'])),
            toTime: Value(_parseDateTime(row['to_time'])),
            resheduled: Value(_parseBool(row['resheduled'])),
            appointmentFor: Value(row['appointment_for'] as String?),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
          ),
        );
  }

  static Future<void> _deleteAppointment(String id) async {
    await (_db.delete(_db.appointments)..where((t) => t.id.equals(id))).go();
  }

  // ──────────────────────────────────────────────────────────────
  //  17. APPOINTMENT ACCESS
  // ──────────────────────────────────────────────────────────────

  static Future<void> _syncAppointmentAccess(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    // Use the app-internal user UUID (users.id), NOT the Supabase auth UUID,
    // because owner_id and access_given_to store the app row UUID.
    final userId = Globals.userDetails?.id;
    if (userId == null) return;

    var query = _supa.from('appointment_access').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    }
    var fetched = 0;
    await for (final row in _pagedRows(
      query.or('owner_id.eq.$userId,access_given_to.eq.$userId'),
    )) {
      fetched++;

      if (row['row_deleted'] == true) {
        await _deleteAppointmentAccess(row['id'] as String);
      } else {
        await _upsertAppointmentAccess(row);
      }
    }
    debugPrint(
      'Sync: appointment_access fetched $fetched rows for userId=$userId',
    );
  }

  static Future<void> _upsertAppointmentAccess(Map<String, dynamic> row) async {
    await _db
        .into(_db.appointmentAccess)
        .insertOnConflictUpdate(
          AppointmentAccessCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            ownerId: Value(row['owner_id'] as String?),
            accessGivenTo: Value(row['access_given_to'] as String?),
            create: Value(_parseBool(row['create'])),
            update: Value(_parseBool(row['update'])),
            delete: Value(_parseBool(row['delete'])),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
          ),
        );
  }

  static Future<void> _deleteAppointmentAccess(String id) async {
    await (_db.delete(
      _db.appointmentAccess,
    )..where((t) => t.id.equals(id))).go();
  }

  /// Compares an incoming realtime [row] with what is already stored locally.
  /// If any permission field changed — or the record was soft-deleted — shows
  /// the non-dismissable [PermissionRevokedDialog].
  static Future<void> _checkAndNotifyAppointmentAccessChange(
    Map<String, dynamic> row,
  ) async {
    try {
      final id = row['id'] as String?;
      if (id == null) return;

      // Find the existing local record (if any)
      final existing = await (_db.select(
        _db.appointmentAccess,
      )..where((t) => t.id.equals(id))).getSingleOrNull();

      // No existing record → this is a brand-new grant, not a change
      if (existing == null) return;

      final incomingRowDeleted = row['row_deleted'] as bool? ?? false;
      final incomingCreate = _parseBool(row['create']);
      final incomingUpdate = _parseBool(row['update']);
      final incomingDelete = _parseBool(row['delete']);

      final changed =
          existing.rowDeleted != incomingRowDeleted ||
          existing.create != incomingCreate ||
          existing.update != incomingUpdate ||
          existing.delete != incomingDelete;

      if (changed) {
        debugPrint(
          'AppointmentAccess changed for record $id — showing permission dialog',
        );
        _showAppointmentAccessChangedDialog();
      }
    } catch (e) {
      debugPrint('Error checking appointment access change: $e');
    }
  }

  /// Shows the non-dismissable [PermissionRevokedDialog] using the global
  /// navigator key so it can be called from static/non-widget code.
  static void _showAppointmentAccessChangedDialog() {
    if (Globals.userDetails == null) return;
    if (_appointmentAccessDialogShown) return;

    final context = ToastService.navigatorKey.currentContext;
    if (context == null) return;

    _appointmentAccessDialogShown = true;

    PermissionRevokedDialog.show(
      context,
      onReload: () {
        _appointmentAccessDialogShown = false;
      },
    );
  }

  // ──────────────────────────────────────────────────────────────
  //  19. CLIENTS
  // ──────────────────────────────────────────────────────────────

  static Future<void> _syncClients(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    var query = _supa.from('clients').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    }
    await for (final row in _pagedRows(query.eq('firm_id', firmId))) {
      if (row['row_deleted'] == true) {
        await _deleteClients(row['id'] as String);
      } else {
        await _upsertClients(row);
      }
    }
  }

  static Future<void> _upsertClients(Map<String, dynamic> row) async {
    await _db
        .into(_db.clients)
        .insertOnConflictUpdate(
          ClientsCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            name: Value(row['name'] as String?),
            contactNumber1: Value(row['contact_number_1'] as String?),
            contactNumber2: Value(row['contact_number_2'] as String?),
            email: Value(row['email'] as String?),
            address: Value(row['address'] as String?),
            state: Value(row['state'] as String?),
            pincode: Value(row['pincode'] as String?),
            firmId: Value(row['firm_id'] as String?),
            fathersName: Value(row['fathers_name'] as String?),
            spouseName: Value(row['spouse_name'] as String?),
            org: Value(row['org'] as bool? ?? false),
            contactPersonNameForOrg: Value(
              row['contact_person_name_for_org'] as String?,
            ),
            contactPersonDesignationForOrg: Value(
              row['contact_person_designation_for_org'] as String?,
            ),
            clientSource: Value(row['client_source'] as String?),
            refFirmName: Value(row['ref_firm_name'] as String?),
            firmContactNumber: Value(row['firm_contact_number'] as String?),
            refFirmContactPersonName: Value(
              row['ref_firm_contact_person_name'] as String?,
            ),
            refFirmAddress: Value(row['ref_firm_address'] as String?),
            balance: Value(row['balance'] as String?),
            refFirmEmail: Value(row['ref_firm_email'] as String?),
            gstNumber: Value(row['gst_number'] as String?),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
          ),
        );
  }

  static Future<void> _deleteClients(String id) async {
    await (_db.delete(_db.clients)..where((t) => t.id.equals(id))).go();
  }

  // ──────────────────────────────────────────────────────────────
  // ──────────────────────────────────────────────────────────────
  //  22. PERMISSIONS
  // ──────────────────────────────────────────────────────────────

  /// Converts a Supabase jsonb field (arrives as `List`, `Map`, or already a
  /// `String`) into a nullable JSON-encoded string for Drift `text` storage.
  /// Returns null when the value is null or an empty list.
  @visibleForTesting
  static String? parseJsonField(dynamic v) => _parseJsonField(v);

  static String? _parseJsonField(dynamic v) {
    if (v == null) return null;
    if (v is String) return v;
    // jsonb column returned as a Dart List or Map — encode it
    return jsonEncode(v);
  }

  /// Converts a Supabase text[] field (arrives as `List<dynamic>` or null)
  /// into a JSON-encoded string for Drift storage, e.g. '["cases","tasks"]'.
  static String _parsePermArray(dynamic v) {
    if (v == null) return '[]';
    if (v is List) {
      final items = v.whereType<String>().toList();
      if (items.isEmpty) return '[]';
      final encoded = items.map((s) => '"$s"').join(',');
      return '[$encoded]';
    }
    // Already a JSON string (shouldn't happen normally).
    if (v is String) return v;
    return '[]';
  }

  static Future<void> _syncPermissions(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    var query = _supa.from('permissions').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    }
    await for (final row in _pagedRows(query.eq('firm_id', firmId))) {
      if (row['row_deleted'] == true) {
        await _deletePermission(row['id'] as String);
      } else {
        await _upsertPermission(row);
      }
    }
  }

  static Future<void> _upsertPermission(Map<String, dynamic> row) async {
    await _db
        .into(_db.permissions)
        .insertOnConflictUpdate(
          PermissionsCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            firmId: Value(row['firm_id'] as String?),
            dsgId: Value(row['dsg_id'] as String?),
            empId: Value(row['emp_id'] as String?),
            // tab_id removed — arrays now carry the tab IDs.
            managesApproval: Value(_parsePermArray(row['manages_approval'])),
            canView: Value(_parsePermArray(row['can_view'])),
            canViewAll: Value(_parsePermArray(row['can_view_all'])),
            canCreate: Value(_parsePermArray(row['can_create'])),
            createNeedsApproval: Value(
              _parsePermArray(row['create_needs_approval']),
            ),
            canUpdate: Value(_parsePermArray(row['can_update'])),
            updateNeedsApproval: Value(
              _parsePermArray(row['update_needs_approval']),
            ),
            canDelete: Value(_parsePermArray(row['can_delete'])),
            deleteNeedsApproval: Value(
              _parsePermArray(row['delete_needs_approval']),
            ),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
          ),
        );
  }

  static Future<void> _deletePermission(String id) async {
    await (_db.delete(_db.permissions)..where((t) => t.id.equals(id))).go();
  }

  // ──────────────────────────────────────────────────────────────
  //  23. GLOBAL APPROVALS
  // ──────────────────────────────────────────────────────────────

  static Future<void> _syncGlobalApproval(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    var query = _supa.from('global_approval').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    } else {
      query = query.ilike('status', 'pending');
    }
    await for (final row in _pagedRows(query.eq('firm_id', firmId))) {
      if (row['row_deleted'] == true ||
          row['status']?.toString().toLowerCase() != 'pending') {
        await _deleteGlobalApproval(row['id'] as String);
      } else {
        await _upsertGlobalApproval(row);
      }
    }
  }

  static Future<void> _upsertGlobalApproval(Map<String, dynamic> row) async {
    final decrypted = await E2eeSync.decrypt('global_approval', row);
    if (decrypted == null) return;
    row = decrypted;
    await _db
        .into(_db.globalApprovals)
        .insertOnConflictUpdate(
          GlobalApprovalsCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
            description: Value(row['description'] as String?),
            approvalType: Value(row['approval_type'] as String?),
            status: Value(row['status'] as String?),
            approvedBy: Value(row['approved_by'] as String?),
            approvedDate: Value(_parseDateTime(row['approved_date'])),
            actionBy: Value(row['action_by'] as String?),
            deniedBy: Value(row['denied_by'] as String?),
            deniedDate: Value(_parseDateTime(row['denied_date'])),
            deniedReason: Value(row['denied_reason'] as String?),
            firmId: Value(row['firm_id'] as String?),
            relatedTableName: Value(row['table_name'] as String?),
            newData: Value(
              row['new_data'] is! String
                  ? jsonEncode(row['new_data'])
                  : row['new_data'] as String?,
            ),
            oldData: Value(
              row['old_data'] is! String
                  ? jsonEncode(row['old_data'])
                  : row['old_data'] as String?,
            ),
            updateOrDeleteRowId: Value(
              row['update_or_delete_row_id'] as String?,
            ),
            totalFileUploadedSize: Value(
              row['total_file_uploaded_size'] != null
                  ? (row['total_file_uploaded_size'] as num).toDouble()
                  : null,
            ),
          ),
        );
  }

  static Future<void> _deleteGlobalApproval(String id) async {
    await (_db.delete(_db.globalApprovals)..where((t) => t.id.equals(id))).go();
  }

  // ──────────────────────────────────────────────────────────────
  //  23. SERVICES
  // ──────────────────────────────────────────────────────────────

  static Future<void> _syncServices(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    var query = _supa.from('services').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    }
    await for (final row in _pagedRows(query.eq('firm_id', firmId))) {
      if (row['row_deleted'] == true) {
        await _deleteServices(row['id'] as String);
      } else {
        await _upsertServices(row);
      }
    }
  }

  static Future<void> _upsertServices(Map<String, dynamic> row) async {
    await _db
        .into(_db.services)
        .insertOnConflictUpdate(
          ServicesCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
            firmId: Value(row['firm_id'] as String?),
            serviceName: Value(row['service_name'] as String?),
            amount: Value(
              row['amount'] != null ? (row['amount'] as num).toDouble() : null,
            ),
            gst: Value(row['gst'] != null ? (row['gst'] as num).toInt() : 0),
          ),
        );
  }

  static Future<void> _deleteServices(String id) async {
    await (_db.delete(_db.services)..where((t) => t.id.equals(id))).go();
  }

  static Future<void> _syncExpenses(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    var query = _supa.from('expenses').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    }
    await _applyTableRows(
      'expenses',
      query.eq('firm_id', firmId),
      full: minUpdatedAt == null,
      (row) async {
        if (row['row_deleted'] == true) {
          await _deleteExpenses(row['id'] as String);
        } else {
          await _upsertExpenses(row);
        }
      },
    );
  }

  static Future<void> _upsertExpenses(Map<String, dynamic> row) async {
    final decrypted = await E2eeSync.decrypt('expenses', row);
    if (decrypted == null) return;
    row = decrypted;
    await _db
        .into(_db.expenses)
        .insertOnConflictUpdate(
          ExpensesCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
            firmId: Value(row['firm_id'] as String?),
            expenceDetails: Value(row['expence_details'] as String?),
            expenceAmount: Value(
              row['expence_amount'] != null
                  ? (row['expence_amount'] as num).toDouble()
                  : null,
            ),
            expenceNumber: Value(row['expence_number'] as String?),
            date: Value(_parseDateTime(row['date'])),
            purchaseType: Value(row['purchase_type'] as String?),
            recurringExpenseHeaderId: Value(
              row['recurring_expense_header_id'] as String?,
            ),
            paymentAmount: Value(
              row['payment_amount'] != null
                  ? (row['payment_amount'] as num).toDouble()
                  : null,
            ),
            transactionType: Value(row['transaction_type'] as String?),
            transactionId: Value(row['transaction_id'] as String?),
            upiApp: Value(row['upi_app'] as String?),
            expenceFileUrl: Value(row['expence_file_url'] as String?),
            expenceFileUrlSize: Value(
              row['expence_file_url_size'] != null
                  ? (row['expence_file_url_size'] as num).toDouble()
                  : null,
            ),
            creditPaymentHistory: Value(
              _parseJsonField(row['credit_payment_history']),
            ),
          ),
        );
  }

  static Future<void> _deleteExpenses(String id) async {
    await (_db.delete(_db.expenses)..where((t) => t.id.equals(id))).go();
  }

  static Future<void> _syncRecurringExpenseHeaders(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    var query = _supa.from('recurring_expense_header').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    }
    await for (final row in _pagedRows(query.eq('firm_id', firmId))) {
      if (row['row_deleted'] == true) {
        await _deleteRecurringExpenseHeaders(row['id'] as String);
      } else {
        await _upsertRecurringExpenseHeaders(row);
      }
    }
  }

  static Future<void> _upsertRecurringExpenseHeaders(
    Map<String, dynamic> row,
  ) async {
    final decrypted = await E2eeSync.decrypt('recurring_expense_header', row);
    if (decrypted == null) return;
    row = decrypted;
    await _db
        .into(_db.recurringExpenseHeaders)
        .insertOnConflictUpdate(
          RecurringExpenseHeadersCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
            firmId: Value(row['firm_id'] as String?),
            recuringName: Value(row['recuring_name'] as String?),
            recuringExpenceRenewDayOfMonth: Value(
              row['recuring_expence_renew_day_of_month'] as int?,
            ),
            recuringExpenceStopDate: Value(
              _parseDateTime(row['recuring_expence_stop_date']),
            ),
            recuringExpenceDetails: Value(
              row['recuring_expence_details'] as String?,
            ),
            recuringAmount: Value(
              row['recuring_amount'] != null
                  ? (row['recuring_amount'] as num).toDouble()
                  : null,
            ),
            fileUploadUrl: Value(row['file_upload_url'] as String?),
            fileUploadUrlSize: Value(
              row['file_upload_url_size'] != null
                  ? (row['file_upload_url_size'] as num).toDouble()
                  : null,
            ),
            recurringType: Value(row['recurring_type'] as String?),
            recuringExpenceRenewDayOfWeek: Value(
              _parsePermArray(row['recuring_expence_renew_day_of_week']),
            ),
            transactionType: Value(row['transaction_type'] as String?),
            upiApp: Value(row['upi_app'] as String?),
          ),
        );
  }

  static Future<void> _deleteRecurringExpenseHeaders(String id) async {
    await (_db.delete(
      _db.recurringExpenseHeaders,
    )..where((t) => t.id.equals(id))).go();
  }

  // ──────────────────────────────────────────────────────────────
  //  24. INVOICES
  // ──────────────────────────────────────────────────────────────

  static Future<void> _syncInvoices(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    var query = _supa.from('invoice').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    }
    await _applyTableRows(
      'invoice',
      query.eq('firm_id', firmId),
      full: minUpdatedAt == null,
      (row) async {
        if (row['row_deleted'] == true) {
          await _deleteInvoices(row['id'] as String);
        } else {
          await _upsertInvoices(row);
        }
      },
    );
  }

  static Future<void> _upsertInvoices(Map<String, dynamic> row) async {
    final decrypted = await E2eeSync.decrypt('invoice', row);
    if (decrypted == null) return;
    row = decrypted;
    await _db
        .into(_db.invoices)
        .insertOnConflictUpdate(
          InvoicesCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
            invoiceNumber: Value(row['invoice_number'] as String?),
            invoiceDate: Value(_parseDateOnly(row['invoice_date'])),
            clientId: Value(row['client_id'] as String?),
            items: Value(_parseJsonField(row['items'])),
            grandTotal: Value(
              row['grand_total'] != null
                  ? (row['grand_total'] as num).toDouble()
                  : null,
            ),
            // num: a value restored from an encrypted row may be 10.0.
            tdsPercentage: Value((row['tds_percentage'] as num?)?.toInt()),
            receiptAmount: Value(
              row['receipt_amount'] != null
                  ? (row['receipt_amount'] as num).toDouble()
                  : null,
            ),
            firmId: Value(row['firm_id'] as String?),
            saleType: row.containsKey('sale_type')
                ? Value(row['sale_type'] as String?)
                : const Value.absent(),
            bankDetails: Value(row['bank_details'] as String?),
            showPanNumber: Value(row['show_pan_number'] as bool?),
            fileNumber: Value(row['file_number'] as String?),
            sourcingPersonName: Value(row['sourcing_person_name'] as String?),
            loanAccountNumber: Value(row['loan_account_number'] as String?),
            customerPhoneNumber: Value(row['customer_phone_number'] as String?),
            sourcingPersonPhoneNumber: Value(
              row['sourcing_person_phone_number'] as String?,
            ),
            subject: Value(row['subject'] as String?),
            caseId: Value(row['case_id'] as String?),
            referenceDetails: Value(row['reference_details'] as String?),
          ),
        );
  }

  static Future<void> _deleteInvoices(String id) async {
    await (_db.delete(_db.invoices)..where((t) => t.id.equals(id))).go();
  }

  static Future<void> _syncInvoiceSettings(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    var query = _supa.from('invoice_settings').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    }
    await for (final row in _pagedRows(query.eq('firm_id', firmId))) {
      if (row['row_deleted'] == true) {
        await _deleteInvoiceSettings(row['id'] as String);
      } else {
        await _upsertInvoiceSettings(row);
      }
    }
  }

  static Future<void> _upsertInvoiceSettings(Map<String, dynamic> row) async {
    await _db
        .into(_db.invoiceSettings)
        .insertOnConflictUpdate(
          InvoiceSettingsCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
            firmId: Value(row['firm_id'] as String?),
            templateType: Value(row['template_type'] as String?),
            color: Value(row['color'] as String?),
            font: Value(row['font'] as String?),
            showFirmLogo: Value(row['show_firm_logo'] as bool?),
            logoSource: Value(row['logo_source'] as String?),
            customLogoUrl: Value(row['custom_logo_url'] as String?),
            firmNameSource: Value(row['firm_name_source'] as String?),
            customFirmName: Value(row['custom_firm_name'] as String?),
            firmAddressSource: Value(row['firm_address_source'] as String?),
            customFirmAddress: Value(row['custom_firm_address'] as String?),
            firmEmailSource: Value(row['firm_email_source'] as String?),
            customFirmEmail: Value(row['custom_firm_email'] as String?),
            firmPhoneNumberSource: Value(
              row['firm_phone_number_source'] as String?,
            ),
            customFirmPhoneNumber: Value(
              row['custom_firm_phone_number'] as String?,
            ),
            showTermsAndCondition: Value(
              row['show_terms_and_condition'] as bool?,
            ),
            termsAndConditionData: Value(
              row['terms_and_condition_data'] as String?,
            ),
            showBankDetails: Value(row['show_bank_details'] as bool?),
            bankName: Value(row['bank_name'] as String?),
            accountHolderName: Value(row['account_holder_name'] as String?),
            accountNumber: Value(row['account_number'] as String?),
            ifscCode: Value(row['ifsc_code'] as String?),
            upiId: Value(row['upi_id'] as String?),
            showSignatureArea: Value(row['show_signature_area'] as bool?),
            signatoryTitel: Value(row['signatory_titel'] as String?),
            showImageSignature: Value(row['show_image_signature'] as bool?),
            signatureUrl: Value(row['signature_url'] as String?),
            showAdvokAdd: Value(row['show_advok_add'] as bool?),
            gstNumber: Value(row['gst_number'] as String?),
            panNumber: Value(row['pan_number'] as String?),
            showPanNumber: Value(row['show_pan_number'] as bool?),
            gstNumberSource: Value(row['gst_number_source'] as String?),
            panNoSource: Value(row['pan_no_source'] as String?),
            showQtyColumn: Value(row['show_qty_column'] as bool?),
            showDiscountColumn: Value(row['show_discount_column'] as bool?),
            showPaymentQr: Value(row['show_payment_qr'] as bool?),
            paymentQrUrl: Value(row['payment_qr_url'] as String?),
            showPaymentUpi: Value(row['show_payment_upi'] as bool?),
            logoSizePercent: Value((row['logo_size_percent'] as num?)?.toInt()),
            signatureSizePercent: Value(
              (row['signature_size_percent'] as num?)?.toInt(),
            ),
            paymentQrSizePercent: Value(
              (row['payment_qr_size_percent'] as num?)?.toInt(),
            ),
            askPanOnInvoice: Value(row['ask_pan_on_invoice'] as bool?),
            bankAccounts: Value(row['bank_accounts'] as String?),
            selectBankOnInvoice: Value(row['select_bank_on_invoice'] as bool?),
            invoiceNumberPrefix: Value(row['invoice_number_prefix'] as String?),
            invoiceNumberSeparator: Value(
              row['invoice_number_separator'] as String?,
            ),
            invoiceNumberShowFy: Value(row['invoice_number_show_fy'] as bool?),
            invoiceNumberFyFormat: Value(
              row['invoice_number_fy_format'] as String?,
            ),
            showReferenceDetails: Value(row['show_reference_details'] as bool?),
            referenceDetailFields: Value(
              row['reference_detail_fields'] as String?,
            ),
          ),
        );
  }

  static Future<void> _deleteInvoiceSettings(String id) async {
    await (_db.delete(_db.invoiceSettings)..where((t) => t.id.equals(id))).go();
  }

  // ──────────────────────────────────────────────────────────────
  //  32. RECEIPT PAYMENT
  // ──────────────────────────────────────────────────────────────

  static Future<void> _syncReceiptPayment(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    var query = _supa.from('receipt_payment').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    }
    await _applyTableRows(
      'receipt_payment',
      query.eq('firm_id', firmId),
      full: minUpdatedAt == null,
      (row) async {
        if (row['row_deleted'] == true) {
          await _deleteReceiptPayment(row['id'] as String);
        } else {
          await _upsertReceiptPayment(row);
        }
      },
    );
  }

  static Future<void> _upsertReceiptPayment(Map<String, dynamic> row) async {
    final decrypted = await E2eeSync.decrypt('receipt_payment', row);
    if (decrypted == null) return;
    row = decrypted;
    await _db
        .into(_db.receiptPayment)
        .insertOnConflictUpdate(
          ReceiptPaymentCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
            firmId: Value(row['firm_id'] as String?),
            paymentDate: Value(_parseDateTime(row['payment_date'])),
            transactionType: Value(row['transaction_type'] as String?),
            summary: Value(row['summary'] as String?),
            paymentAmount: Value((row['payment_amount'] as num?)?.toDouble()),
            paymentNumber: Value(row['payment_number'] as String?),
            clientId: Value(row['client_id'] as String?),
            perInvoicePayment: Value(
              row['per_invoice_payment'] is! String
                  ? jsonEncode(row['per_invoice_payment'])
                  : row['per_invoice_payment'] as String?,
            ),
          ),
        );
  }

  static Future<void> _deleteReceiptPayment(String id) async {
    await (_db.delete(_db.receiptPayment)..where((t) => t.id.equals(id))).go();
  }

  // ──────────────────────────────────────────────────────────────
  //  33. FILE MANAGER
  // ──────────────────────────────────────────────────────────────

  static Future<void> _syncFileManager(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    var query = _supa.from('file_manager').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    }
    await for (final row in _pagedRows(query.eq('firm_id', firmId))) {
      if (row['row_deleted'] == true) {
        await _deleteFileManager(row['id'] as String);
      } else {
        await _upsertFileManager(row);
      }
    }
  }

  static Future<void> _upsertFileManager(Map<String, dynamic> row) async {
    await _db
        .into(_db.fileManager)
        .insertOnConflictUpdate(
          FileManagerCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
            folderOrFile: Value(row['folder_or_file'] as String?),
            folderName: Value(row['folder_name'] as String?),
            fileName: Value(row['file_name'] as String?),
            fileType: Value(row['file_type'] as String?),
            folderId: Value(row['folder_id'] as String?),
            fileSize: Value((row['file_size'] as num?)?.toDouble()),
            fileUrl: Value(row['file_url'] as String?),
            trash: row.containsKey('trash')
                ? Value(row['trash'] as bool? ?? false)
                : const Value.absent(),
            firmId: Value(row['firm_id'] as String?),
            permission: Value(
              row['permission'] != null
                  ? (row['permission'] is String
                        ? row['permission'] as String
                        : jsonEncode(row['permission']))
                  : null,
            ),
          ),
        );
  }

  static Future<void> _deleteFileManager(String id) async {
    await (_db.delete(_db.fileManager)..where((t) => t.id.equals(id))).go();
  }

  // ──────────────────────────────────────────────────────────────
  //  34. ATTENDANCE
  // ──────────────────────────────────────────────────────────────

  static Future<void> _syncAttendance(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    var query = _supa.from('attendance').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    }
    await _applyTableRows(
      'attendance',
      query.eq('firm_id', firmId),
      full: minUpdatedAt == null,
      (row) async {
        if (row['row_deleted'] == true) {
          await _deleteAttendance(row['id'] as String);
        } else {
          await _upsertAttendance(row);
        }
      },
    );
  }

  static Future<void> _upsertAttendance(Map<String, dynamic> row) async {
    await _db
        .into(_db.attendance)
        .insertOnConflictUpdate(
          AttendanceCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
            employeeId: Value(row['employee_id'] as String?),
            firmId: Value(row['firm_id'] as String?),
            date: Value(_parseDateOnly(row['date'])),
            checkInLongitude: Value(
              row['check_in_longitude'] != null
                  ? (row['check_in_longitude'] as num).toDouble()
                  : null,
            ),
            checkInLatitude: Value(
              row['check_in_latitude'] != null
                  ? (row['check_in_latitude'] as num).toDouble()
                  : null,
            ),
            checkInLocationAddress: Value(
              row['check_in_location_address'] as String?,
            ),
            message: Value(row['message'] as String?),
            startsAt: Value(_parseDateTime(row['starts_at'])),
            endsAt: Value(_parseDateTime(row['ends_at'])),
            checkInQrOrCodeOrNone: Value(
              row['check_in_qr_or_code_or_none'] as String? ?? 'none',
            ),
            officeOrField: Value(row['office_or_field'] as String?),
            checkinDistanceFromOffice: Value(
              row['checkin_distance_from_office'] != null
                  ? (row['checkin_distance_from_office'] as num).toDouble()
                  : null,
            ),
            checkoutDistanceFromOffice: Value(
              row['checkout_distance_from_office'] != null
                  ? (row['checkout_distance_from_office'] as num).toDouble()
                  : null,
            ),
            checkOutLongitude: Value(
              row['check_out_longitude'] != null
                  ? (row['check_out_longitude'] as num).toDouble()
                  : null,
            ),
            checkOutLatitude: Value(
              row['check_out_latitude'] != null
                  ? (row['check_out_latitude'] as num).toDouble()
                  : null,
            ),
            checkOutLocationAddress: Value(
              row['check_out_location_address'] as String?,
            ),
            checkOutQrOrCodeOrNone: Value(
              row['check_out_qr_or_code_or_none'] as String?,
            ),
            markedById: Value(row['marked_by_id'] as String?),
          ),
        );
  }

  static Future<void> _deleteAttendance(String id) async {
    await (_db.delete(_db.attendance)..where((t) => t.id.equals(id))).go();
  }

  // ──────────────────────────────────────────────────────────────
  //  35. ATTENDANCE_CONFIGURATION
  // ──────────────────────────────────────────────────────────────

  static Future<void> _syncAttendanceConfiguration(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    // Always fetch all rows — this is a single-row config per firm and the
    // updated_at filter would exclude rows where updated_at is NULL.
    var fetched = 0;
    await for (final row in _pagedRows(
      _supa.from('attendance_configuration').select().eq('firm_id', firmId),
    )) {
      fetched++;
      if (row['row_deleted'] == true) {
        await _deleteAttendanceConfiguration(row['id'] as String);
      } else {
        await _upsertAttendanceConfiguration(row);
      }
    }
    debugPrint(
      '_syncAttendanceConfiguration: $fetched rows for firmId=$firmId',
    );
  }

  static String _encodeArray(dynamic v) {
    if (v == null) return '[]';
    if (v is String) return v;
    if (v is List) return jsonEncode(v);
    return '[]';
  }

  static Future<void> _upsertAttendanceConfiguration(
    Map<String, dynamic> row,
  ) async {
    final firmId = Globals.firmDetails?.id;
    if (firmId != null && row['firm_id'] != firmId) return;
    DashboardCache.attendanceConfig = AttendanceConfiguration(
      id: row['id'] as String,
      createdAt: _parseDateTime(row['created_at']) ?? DateTime.now(),
      updatedAt: _parseDateTime(row['updated_at']),
      rowDeleted: row['row_deleted'] as bool? ?? false,
      firmId: row['firm_id'] as String?,
      selfServiceAttendance: row['self_service_attendance'] as bool? ?? false,
      setCheckinTimeGlobal: row['set_checkin_time_global'] as bool? ?? false,
      setCheckoutTimeGlobal: row['set_checkout_time_global'] as bool? ?? false,
      checkinGraceMinutes: (row['checkin_grace_minutes'] as int?) ?? 0,
      needLocation: row['need_location'] as bool? ?? false,
      firmLocationLatLon: row['firm_location_lat_lon'] != null
          ? (row['firm_location_lat_lon'] is String
                ? row['firm_location_lat_lon'] as String?
                : jsonEncode(row['firm_location_lat_lon']))
          : null,
      maxDistanceAllowed: row['max_distance_allowed'] as int?,
      useQr: row['use_qr'] as bool? ?? false,
      otpAttendance: row['otp_attendance'] as bool? ?? false,
      otpRecepentType: row['otp_recepent_type'] as String?,
      customUsersForOtp: _encodeArray(row['custom_users_for_otp']),
      otpValidityDuration: row['otp_validity_duration'] as int?,
      fieldAttendance: row['field_attendance'] as bool? ?? false,
      eligableUserForField: _encodeArray(row['eligable_user_for_field']),
      selectedFirmAddress: row['selected_firm_address'] as String?,
      allowOutsideMaxDistance:
          row['allow_outside_max_distance'] as bool? ?? false,
      allowCheckin: row['allow_checkin'] as bool? ?? true,
      deductOnAbsent: row['deduct_on_absent'] as bool? ?? false,
      absentDeductionType:
          row['absent_deduction_type'] as String? ?? 'per_day_salary',
      absentCustomDeductionAmount:
          (row['absent_custom_deduction_amount'] as num?)?.toDouble(),
      absentDeductionCustomAssignedTo: _encodeArray(
        row['absent_deduction_custom_assigned_to'],
      ),
      absentDeductionAssignmentType:
          row['absent_deduction_assignment_type'] as String? ?? 'all',
      workingDays: _encodeArray(row['working_days']),
    );
  }

  static Future<void> _deleteAttendanceConfiguration(String id) async {
    if (DashboardCache.attendanceConfig?.id == id) {
      DashboardCache.attendanceConfig = null;
    }
  }

  // ──────────────────────────────────────────────────────────────
  //  35b. LOAN_CONFIGURATION
  // ──────────────────────────────────────────────────────────────

  static Future<void> _syncLoanConfiguration(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    // Always fetch all rows — this is a single-row config per firm and the
    // updated_at filter would exclude rows where updated_at is NULL.
    var fetched = 0;
    await for (final row in _pagedRows(
      _supa.from('loan_configuration').select().eq('firm_id', firmId),
    )) {
      fetched++;
      if (row['row_deleted'] == true) {
        await _deleteLoanConfiguration(row['id'] as String);
      } else {
        await _upsertLoanConfiguration(row);
      }
    }
    debugPrint('_syncLoanConfiguration: $fetched rows for firmId=$firmId');
  }

  static Future<void> _upsertLoanConfiguration(Map<String, dynamic> row) async {
    final firmId = Globals.firmDetails?.id;
    if (firmId != null && row['firm_id'] != firmId) return;
    final config = LoanConfiguration(
      id: row['id'] as String,
      createdAt: _parseDateTime(row['created_at']) ?? DateTime.now(),
      updatedAt: _parseDateTime(row['updated_at']),
      rowDeleted: row['row_deleted'] as bool? ?? false,
      firmId: row['firm_id'] as String?,
      eligibilityValue: row['eligibility_value'] as int? ?? 1,
      eligibilityUnit: row['eligibility_unit'] as String? ?? 'months',
      minLoanAmount: row['min_loan_amount'] as int?,
      maxLoanAmount: row['max_loan_amount'] as int?,
      minTenureMonths: row['min_tenure_months'] as int?,
      maxTenureMonths: row['max_tenure_months'] as int?,
      multipleLoansAllowed: row['multiple_loans_allowed'] as bool? ?? false,
      autoDenyEnabled: row['auto_deny_enabled'] as bool? ?? false,
      autoDenyDays: row['auto_deny_days'] as int?,
    );
    DashboardCache.loanConfig = config;

    try {
      await _db
          .into(_db.loanConfigurations)
          .insertOnConflictUpdate(
            LoanConfigurationsCompanion(
              id: Value(config.id),
              createdAt: Value(config.createdAt),
              updatedAt: Value(config.updatedAt),
              rowDeleted: Value(config.rowDeleted),
              firmId: Value(config.firmId),
              eligibilityValue: Value(config.eligibilityValue),
              eligibilityUnit: Value(config.eligibilityUnit),
              minLoanAmount: Value(config.minLoanAmount),
              maxLoanAmount: Value(config.maxLoanAmount),
              minTenureMonths: Value(config.minTenureMonths),
              maxTenureMonths: Value(config.maxTenureMonths),
              multipleLoansAllowed: Value(config.multipleLoansAllowed),
              autoDenyEnabled: Value(config.autoDenyEnabled),
              autoDenyDays: Value(config.autoDenyDays),
            ),
          );
    } catch (e) {
      debugPrint('_upsertLoanConfiguration drift error: $e');
    }
  }

  static Future<void> _deleteLoanConfiguration(String id) async {
    if (DashboardCache.loanConfig?.id == id) {
      DashboardCache.loanConfig = null;
    }
    try {
      await (_db.delete(
        _db.loanConfigurations,
      )..where((t) => t.id.equals(id))).go();
    } catch (e) {
      debugPrint('_deleteLoanConfiguration drift error: $e');
    }
  }

  // ──────────────────────────────────────────────────────────────
  //  35b-2. PAYROLL_CONFIGURATION
  // ──────────────────────────────────────────────────────────────

  static Future<void> _syncPayrollConfiguration(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    // Always fetch all rows — this is a single-row config per firm and the
    // updated_at filter would exclude rows where updated_at is NULL.
    var fetched = 0;
    await for (final row in _pagedRows(
      _supa.from('payroll_configuration').select().eq('firm_id', firmId),
    )) {
      fetched++;
      if (row['row_deleted'] == true) {
        await _deletePayrollConfiguration(row['id'] as String);
      } else {
        await _upsertPayrollConfiguration(row);
      }
    }
    debugPrint('_syncPayrollConfiguration: $fetched rows for firmId=$firmId');
  }

  static Future<void> _upsertPayrollConfiguration(
    Map<String, dynamic> row,
  ) async {
    final firmId = Globals.firmDetails?.id;
    if (firmId != null && row['firm_id'] != firmId) return;
    final config = PayrollConfiguration(
      id: row['id'] as String,
      createdAt: _parseDateTime(row['created_at']) ?? DateTime.now(),
      updatedAt: _parseDateTime(row['updated_at']),
      rowDeleted: row['row_deleted'] as bool? ?? false,
      firmId: row['firm_id'] as String?,
      pfEnabled: row['pf_enabled'] as bool? ?? false,
      epfoEstablishmentId: row['epfo_establishment_id'] as String?,
    );
    DashboardCache.payrollConfig = config;

    try {
      await _db
          .into(_db.payrollConfigurations)
          .insertOnConflictUpdate(
            PayrollConfigurationsCompanion(
              id: Value(config.id),
              createdAt: Value(config.createdAt),
              updatedAt: Value(config.updatedAt),
              rowDeleted: Value(config.rowDeleted),
              firmId: Value(config.firmId),
              pfEnabled: Value(config.pfEnabled),
              epfoEstablishmentId: Value(config.epfoEstablishmentId),
            ),
          );
    } catch (e) {
      debugPrint('_upsertPayrollConfiguration drift error: $e');
    }
  }

  static Future<void> _deletePayrollConfiguration(String id) async {
    if (DashboardCache.payrollConfig?.id == id) {
      DashboardCache.payrollConfig = null;
    }
    try {
      await (_db.delete(
        _db.payrollConfigurations,
      )..where((t) => t.id.equals(id))).go();
    } catch (e) {
      debugPrint('_deletePayrollConfiguration drift error: $e');
    }
  }

  // 35c. LOAN

  static Future<void> _syncLoans(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    var query = _supa.from('loan').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    }
    var fetched = 0;
    await for (final row in _pagedRows(query.eq('firm_id', firmId))) {
      fetched++;
      if (row['row_deleted'] == true) {
        await _deleteLoan(row['id'] as String);
      } else {
        await _upsertLoan(row);
      }
    }
    debugPrint('_syncLoans: $fetched rows for firmId=$firmId');
  }

  static Future<void> _upsertLoan(Map<String, dynamic> row) async {
    await _db
        .into(_db.loans)
        .insertOnConflictUpdate(
          LoansCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
            firmId: Value(row['firm_id'] as String?),
            employeeId: Value(row['employee_id'] as String?),
            loanTitle: Value(row['loan_title'] as String?),
            loanAmount: Value(
              row['loan_amount'] != null
                  ? (row['loan_amount'] as num).toDouble()
                  : null,
            ),
            balanceAmount: Value(
              row['balance_amount'] != null
                  ? (row['balance_amount'] as num).toDouble()
                  : null,
            ),
            emiAmount: Value(
              row['emi_amount'] != null
                  ? (row['emi_amount'] as num).toDouble()
                  : null,
            ),
            tenureMonths: Value(row['tenure_months'] as int?),
            status: Value(row['status'] as String? ?? 'Pending'),
            reason: Value(row['reason'] as String?),
            emiStartMonthYear: Value(
              _parseMonthYearStringOrNull(row['emi_start_month_year']),
            ),
            emiEndMonthYear: Value(
              _parseMonthYearStringOrNull(row['emi_end_month_year']),
            ),
            settledOn: Value(_parseMonthYearStringOrNull(row['settled_on'])),
            approvedOrDeniedById: Value(
              row['approved_or_denied_by_id'] as String?,
            ),
            approvedOrDeniedDate: Value(
              _parseDateTime(row['approved_or_denied_date']),
            ),
            deniedReason: Value(row['denied_reason'] as String?),
            statement: Value(_parseJsonField(row['statement'])),
          ),
        );
  }

  static Future<void> _deleteLoan(String id) async {
    await (_db.delete(_db.loans)..where((t) => t.id.equals(id))).go();
  }

  // ──────────────────────────────────────────────────────────────
  //  36. LEAVES
  // ──────────────────────────────────────────────────────────────

  static Future<void> _syncLeaves(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    var query = _supa.from('leaves').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    }
    await for (final row in _pagedRows(query.eq('firm_id', firmId))) {
      if (row['row_deleted'] == true) {
        await _deleteLeave(row['id'] as String);
      } else {
        await _upsertLeave(row);
      }
    }
  }

  static Future<void> _upsertLeave(Map<String, dynamic> row) async {
    await _db
        .into(_db.leaves)
        .insertOnConflictUpdate(
          LeavesCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
            leaveDetails: Value(row['leave_details'] as String?),
            appliedById: Value(row['applied_by_id'] as String?),
            status: Value(row['status'] as String?),
            leaveTypeId: Value(row['leave_type_id'] as String?),
            leavePackageId: Value(row['leave_package_id'] as String?),
            numberOfDays: Value(
              row['number_of_days'] != null
                  ? (row['number_of_days'] as num).toDouble()
                  : null,
            ),
            fromDate: Value(_parseDateTime(row['from_date'])),
            uptoDate: Value(_parseDateTime(row['upto_date'])),
            approvedOrDeniedById: Value(
              row['approved_or_denied_by_id'] as String?,
            ),
            deniedReason: Value(row['denied_reason'] as String?),
            firmId: Value(row['firm_id'] as String?),
          ),
        );
  }

  static Future<void> _deleteLeave(String id) async {
    await (_db.delete(_db.leaves)..where((t) => t.id.equals(id))).go();
  }

  // ──────────────────────────────────────────────────────────────
  //  38. LEAVE TYPE
  // ──────────────────────────────────────────────────────────────

  static Future<void> _syncLeaveType(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    var query = _supa.from('leave_type').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    }
    await for (final row in _pagedRows(query.eq('firm_id', firmId))) {
      if (row['row_deleted'] == true) {
        await _deleteLeaveType(row['id'] as String);
      } else {
        await _upsertLeaveType(row);
      }
    }
  }

  static Future<void> _upsertLeaveType(Map<String, dynamic> row) async {
    await _db
        .into(_db.leaveTypes)
        .insertOnConflictUpdate(
          LeaveTypesCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
            firmId: Value(row['firm_id'] as String?),
            leaveName: Value(row['leave_name'] as String?),
          ),
        );
  }

  static Future<void> _deleteLeaveType(String id) async {
    await (_db.delete(_db.leaveTypes)..where((t) => t.id.equals(id))).go();
  }

  // ──────────────────────────────────────────────────────────────
  //  39. LEAVE PACKAGE
  // ──────────────────────────────────────────────────────────────

  static Future<void> _syncLeavePackage(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    var query = _supa.from('leave_package').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    }
    await for (final row in _pagedRows(query.eq('firm_id', firmId))) {
      if (row['row_deleted'] == true) {
        await _deleteLeavePackage(row['id'] as String);
      } else {
        await _upsertLeavePackage(row);
      }
    }
  }

  static Future<void> _upsertLeavePackage(Map<String, dynamic> row) async {
    await _db
        .into(_db.leavePackages)
        .insertOnConflictUpdate(
          LeavePackagesCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
            firmId: Value(row['firm_id'] as String?),
            leaveTypeId: Value(row['leave_type_id'] as String?),
            fyYear: Value(row['fy_year'] as String?),
            numberOfDays: Value(
              row['number_of_days'] != null
                  ? (row['number_of_days'] as num).toDouble()
                  : null,
            ),
            monthlyCap: Value(row['monthly_cap'] as bool? ?? false),
            maxMonthlyCap: Value(row['max_monthly_cap'] as String?),
            assignedToAll: Value(row['assigned_to_all'] as bool? ?? true),
            customAssignedTo: Value(
              row['custom_assigned_to'] != null
                  ? (row['custom_assigned_to'] is List
                        ? jsonEncode(row['custom_assigned_to'])
                        : row['custom_assigned_to'] as String)
                  : '[]',
            ),
            deductMoney: Value(row['deduct_money'] as bool? ?? false),
            amountDeductionType: Value(row['amount_deduction_type'] as String?),
            customDeductionAmount: Value(
              row['custom_deduction_amount'] != null
                  ? (row['custom_deduction_amount'] as num).toDouble()
                  : null,
            ),
            unusedLeaveType: Value(row['unused_leave_type'] as String?),
            carryForwardYears: Value(
              row['carry_forward_years'] != null
                  ? (row['carry_forward_years'] as num).toInt()
                  : null,
            ),
            allowPastDate: Value(row['allow_past_date'] as bool? ?? false),
          ),
        );
  }

  static Future<void> _deleteLeavePackage(String id) async {
    await (_db.delete(_db.leavePackages)..where((t) => t.id.equals(id))).go();
  }

  // ──────────────────────────────────────────────────────────────
  //  40. HOLIDAY LIST
  // ──────────────────────────────────────────────────────────────

  static Future<void> _syncHolidayList(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    var query = _supa.from('holiday_list').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    }
    await for (final row in _pagedRows(query.eq('firm_id', firmId))) {
      if (row['row_deleted'] == true) {
        await _deleteHolidayList(row['id'] as String);
      } else {
        await _upsertHolidayList(row);
      }
    }
  }

  static Future<void> _upsertHolidayList(Map<String, dynamic> row) async {
    await _db
        .into(_db.holidayLists)
        .insertOnConflictUpdate(
          HolidayListsCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
            firmId: Value(row['firm_id'] as String?),
            holidayDate: Value(_parseDateOnly(row['holiday_date'])),
            holidayDetails: Value(row['holiday_details'] as String?),
          ),
        );
  }

  static Future<void> _deleteHolidayList(String id) async {
    await (_db.delete(_db.holidayLists)..where((t) => t.id.equals(id))).go();
  }

  // ──────────────────────────────────────────────────────────────
  //  41. GST
  // ──────────────────────────────────────────────────────────────

  static Future<void> _syncGst(String firmId, {DateTime? minUpdatedAt}) async {
    var query = _supa.from('gst').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    }
    // GST configs are firm-wide: fetch the firm's rows AND any
    // apply_to_all rows (which have firm_id = null).
    await for (final row in _pagedRows(
      query.or('firm_id.eq.$firmId,apply_to_all.eq.true'),
    )) {
      if (row['row_deleted'] == true) {
        await _deleteGst(row['id'] as String);
      } else {
        await _upsertGst(row);
      }
    }
  }

  static Future<void> _upsertGst(Map<String, dynamic> row) async {
    await _db
        .into(_db.gst)
        .insertOnConflictUpdate(
          GstCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
            firmId: Value(row['firm_id'] as String?),
            applyToAll: Value(row['apply_to_all'] as bool? ?? false),
            gstPercentage: row['gst_percentage'] != null
                ? Value((row['gst_percentage'] as num).toInt())
                : const Value.absent(),
            hsnCode: Value(row['hsn_code'] as String?),
          ),
        );
  }

  static Future<void> _deleteGst(String id) async {
    await (_db.delete(_db.gst)..where((t) => t.id.equals(id))).go();
  }

  // ──────────────────────────────────────────────────────────────
  //  42. PER EMP SALARY
  // ──────────────────────────────────────────────────────────────

  static Future<void> _syncPerEmpSalary(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    var query = _supa.from('per_emp_salary').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    }
    await for (final row in _pagedRows(query.eq('firm_id', firmId))) {
      if (row['row_deleted'] == true) {
        await _deletePerEmpSalary(row['id'] as String);
      } else {
        await _upsertPerEmpSalary(row);
      }
    }
  }

  static Future<void> _upsertPerEmpSalary(Map<String, dynamic> row) async {
    await _db
        .into(_db.perEmpSalary)
        .insertOnConflictUpdate(
          PerEmpSalaryCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
            firmId: Value(row['firm_id'] as String?),
            employeeId: Value(row['employee_id'] as String?),
            activeSalaryBreakup: Value(
              _parseJsonField(
                row['active_salary_breakup'] ?? row['salary_breakup'],
              ),
            ),
            totalSalary: Value((row['total_salary'] as num?)?.toDouble()),
            payoutType: Value(row['payout_type'] as String?),
            salaryBreakupHistory: Value(
              _parseJsonField(row['salary_breakup_history']),
            ),
          ),
        );
  }

  static Future<void> _deletePerEmpSalary(String id) async {
    await (_db.delete(_db.perEmpSalary)..where((t) => t.id.equals(id))).go();
  }

  // ──────────────────────────────────────────────────────────────
  //  43. EMP BANK DETAILS
  // ──────────────────────────────────────────────────────────────

  static Future<void> _syncEmpBankDetails(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    var query = _supa.from('emp_bank_details').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    }
    await for (final row in _pagedRows(query.eq('firm_id', firmId))) {
      if (row['row_deleted'] == true) {
        await _deleteEmpBankDetails(row['id'] as String);
      } else {
        await _upsertEmpBankDetails(row);
      }
    }
  }

  static Future<void> _upsertEmpBankDetails(Map<String, dynamic> row) async {
    await _db
        .into(_db.empBankDetails)
        .insertOnConflictUpdate(
          EmpBankDetailsCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
            firmId: Value(row['firm_id'] as String?),
            employeeId: Value(row['employee_id'] as String?),
            bankName: Value(row['bank_name'] as String?),
            ifscCode: Value(row['ifsc_code'] as String?),
            accountNumber: Value(row['account_number'] as String?),
          ),
        );
  }

  static Future<void> _deleteEmpBankDetails(String id) async {
    await (_db.delete(_db.empBankDetails)..where((t) => t.id.equals(id))).go();
  }

  // ──────────────────────────────────────────────────────────────
  //  44. PER EMPLOYEE PF CONFIG
  // ──────────────────────────────────────────────────────────────

  static Future<void> _syncPerEmployeePfConfig(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    var query = _supa.from('per_employee_pf_config').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    }
    await for (final row in _pagedRows(query.eq('firm_id', firmId))) {
      if (row['row_deleted'] == true) {
        await _deletePerEmployeePfConfig(row['id'] as String);
      } else {
        await _upsertPerEmployeePfConfig(row);
      }
    }
  }

  static Future<void> _upsertPerEmployeePfConfig(
    Map<String, dynamic> row,
  ) async {
    await _db
        .into(_db.perEmployeePfConfigs)
        .insertOnConflictUpdate(
          PerEmployeePfConfigsCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
            firmId: Value(row['firm_id'] as String?),
            employeeId: Value(row['employee_id'] as String?),
            uanNumber: Value(row['uan_number'] as String?),
            pfMemberId: Value(row['pf_member_id'] as String?),
            pfJoiningDate: Value(_parseDateTime(row['pf_joining_date'])),
            activePf: Value(_parseJsonField(row['active_pf'])),
            pfHistory: Value(_parseJsonField(row['pf_history'])),
          ),
        );
  }

  static Future<void> _deletePerEmployeePfConfig(String id) async {
    await (_db.delete(
      _db.perEmployeePfConfigs,
    )..where((t) => t.id.equals(id))).go();
  }

  // ──────────────────────────────────────────────────────────────
  //  45. PAYSLIP LIST
  // ──────────────────────────────────────────────────────────────

  static Future<void> _syncPayslipList(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    var query = _supa.from('payslip_list').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    }
    await for (final row in _pagedRows(query.eq('firm_id', firmId))) {
      if (row['row_deleted'] == true) {
        await _deletePayslipList(row['id'] as String);
      } else {
        await _upsertPayslipList(row);
      }
    }
  }

  static Future<void> _upsertPayslipList(Map<String, dynamic> row) async {
    final firmId = Globals.firmDetails?.id;
    if (firmId != null && row['firm_id'] != firmId) return;
    await _db
        .into(_db.payslipLists)
        .insertOnConflictUpdate(
          PayslipListsCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
            firmId: Value(row['firm_id'] as String?),
            employeeId: Value(row['employee_id'] as String?),
            monthYear: Value(row['month_year'] as String?),
            salaryAddition: Value(_parseJsonField(row['salary_addition'])),
            salaryDeduction: Value(_parseJsonField(row['salary_deduction'])),
            pfJsonId: Value(row['pf_json_id'] as String?),
            payslipGeneratedDate: Value(
              _parseDateTime(row['payslip_generated_date']),
            ),
            salaryPaidDate: Value(_parseDateTime(row['salary_paid_date'])),
          ),
        );
  }

  static Future<void> _deletePayslipList(String id) async {
    try {
      await (_db.delete(_db.payslipLists)..where((t) => t.id.equals(id))).go();
    } catch (e) {
      debugPrint('_deletePayslipList drift error: $e');
    }
  }

  static Future<void> _syncEmpPayrollAddition(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    var query = _supa.from('emp_payroll_addition').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    }
    await for (final row in _pagedRows(query.eq('firm_id', firmId))) {
      if (row['row_deleted'] == true) {
        await _deleteEmpPayrollAddition(row['id'] as String);
      } else {
        await _upsertEmpPayrollAddition(row);
      }
    }
  }

  static Future<void> _upsertEmpPayrollAddition(
    Map<String, dynamic> row,
  ) async {
    final firmId = Globals.firmDetails?.id;
    if (firmId != null && row['firm_id'] != firmId) return;
    await _db
        .into(_db.empPayrollAdditions)
        .insertOnConflictUpdate(
          EmpPayrollAdditionsCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
            firmId: Value(row['firm_id'] as String?),
            employeeId: Value(row['employee_id'] as String?),
            name: Value(row['name'] as String? ?? ''),
            amount: Value((row['amount'] as num?)?.toDouble() ?? 0.0),
            category: Value(row['category'] as String?),
            frequency: Value(row['frequency'] as String? ?? 'Monthly'),
            startMonth: Value(
              _parseMonthYearString(row['start_month'], fallback: '2026-01'),
            ),
            endMonth: Value(
              row['end_month'] == null
                  ? null
                  : _parseMonthYearString(row['end_month']),
            ),
            isOngoing: Value(row['is_ongoing'] as bool? ?? false),
            status: Value(row['status'] as String? ?? 'Active'),
            pausedDate: Value(_parseDateOnly(row['paused_date'])),
            description: Value(row['description'] as String?),
          ),
        );
  }

  static Future<void> _deleteEmpPayrollAddition(String id) async {
    try {
      await (_db.delete(
        _db.empPayrollAdditions,
      )..where((t) => t.id.equals(id))).go();
    } catch (e) {
      debugPrint('_deleteEmpPayrollAddition drift error: $e');
    }
  }

  static Future<void> _syncEmpPayrollDeduction(
    String firmId, {
    DateTime? minUpdatedAt,
  }) async {
    var query = _supa.from('emp_payroll_deduction').select();
    if (minUpdatedAt != null) {
      query = query.gte('updated_at', minUpdatedAt.toIso8601String());
    }
    await for (final row in _pagedRows(query.eq('firm_id', firmId))) {
      if (row['row_deleted'] == true) {
        await _deleteEmpPayrollDeduction(row['id'] as String);
      } else {
        await _upsertEmpPayrollDeduction(row);
      }
    }
  }

  static Future<void> _upsertEmpPayrollDeduction(
    Map<String, dynamic> row,
  ) async {
    final firmId = Globals.firmDetails?.id;
    if (firmId != null && row['firm_id'] != firmId) return;
    await _db
        .into(_db.empPayrollDeductions)
        .insertOnConflictUpdate(
          EmpPayrollDeductionsCompanion(
            id: Value(row['id'] as String),
            createdAt: Value(
              _parseDateTime(row['created_at']) ?? DateTime.now(),
            ),
            updatedAt: Value(_parseDateTime(row['updated_at'])),
            rowDeleted: row.containsKey('row_deleted')
                ? Value(row['row_deleted'] as bool? ?? false)
                : const Value.absent(),
            firmId: Value(row['firm_id'] as String?),
            employeeId: Value(row['employee_id'] as String?),
            name: Value(row['name'] as String? ?? ''),
            amount: Value((row['amount'] as num?)?.toDouble() ?? 0.0),
            category: Value(row['category'] as String?),
            frequency: Value(row['frequency'] as String? ?? 'Monthly'),
            startMonth: Value(
              _parseMonthYearString(row['start_month'], fallback: '2026-01'),
            ),
            endMonth: Value(
              row['end_month'] == null
                  ? null
                  : _parseMonthYearString(row['end_month']),
            ),
            isOngoing: Value(row['is_ongoing'] as bool? ?? false),
            status: Value(row['status'] as String? ?? 'Active'),
            pausedDate: Value(_parseDateOnly(row['paused_date'])),
            description: Value(row['description'] as String?),
          ),
        );
  }

  static Future<void> _deleteEmpPayrollDeduction(String id) async {
    try {
      await (_db.delete(
        _db.empPayrollDeductions,
      )..where((t) => t.id.equals(id))).go();
    } catch (e) {
      debugPrint('_deleteEmpPayrollDeduction drift error: $e');
    }
  }
}
