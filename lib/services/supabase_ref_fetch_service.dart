import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../database/database.dart';

/// Unified Supabase-side reference data service.
///
/// The court reference tables (court_complex, case_type, establishment_list,
/// high_court_list, tribunal_list, bench_list) are no longer mirrored into the
/// local Drift database (schema v124). Every consumer — dropdowns, dashboards,
/// map/lookups — now reads them live from Supabase through this service.
///
/// Design notes (matches the schema-lift refactor):
///  • All methods are static and stateless: callers keep the returned
///    `List<Map<String, dynamic>>` in their own state and re-fetch when a
///    filter changes. Nothing is cached here so stale reference rows can never
///    survive a firm switch or an offline window.
///  • Queries are parsed in `_parseRows` — a raw PostgREST failure surfaces as
///    a [SupabaseRefFetchException] instead of silently returning an empty
///    list, so UI layers can show a retry path instead of empty dropdowns.
///  • Tables are global (no firm_id, no row_deleted): the app is read-only for
///    these domains, so no tenant filtering or soft-delete handling is needed.
///  • Filter arguments are passed server-side so filtered dropdowns only pull
///    the rows they actually need (e.g. court complexes of one district only
///    → `.eq('district_id', districtId)`).
///
/// Callers that previously used `SyncToDriftAndSubscribe.syncAll`'s batched
/// pulls for these tables should instead await one of the `fetch*` methods —
/// the volume of reference rows is small (< a few thousand) so a single
/// paginated pull per screen is cheap and keeps cold-start downloads tiny.
class SupabaseRefFetchService {
  static SupabaseClient get _client => Supabase.instance.client;

  /// Wraps a Supabase fetch into a parsed `List<Map<String, dynamic>>` and
  /// throws a heat-descriptive [SupabaseRefFetchException] on failure.
  ///
  /// All reference fetches share this wrapper to keep error semantics uniform
  /// across the widget dropdown loaders.
  static Future<List<Map<String, dynamic>>> _fetchTable(
    String tableName, {
    List<String> columns = const ['*'],
    Map<String, dynamic> Function(Map<String, dynamic>)? fixUp,
    required String orderColumn,
    bool ascending = true,
    Map<String, String> fallbackNulls = const {},
    bool paginate = false,
    String? filter,
  }) async {
    try {
      final rows = <Map<String, dynamic>>[];
      var offset = 0;
      while (true) {
        var request = _client.from(tableName).select(columns.join(', '));
        if (filter != null) request = request.or(filter);
        final query = request
            .order(orderColumn, ascending: ascending)
            .order('id');
        final page = await (paginate
            ? query.range(offset, offset + 499)
            : query);
        rows.addAll(page);
        if (!paginate || page.length < 500) break;
        offset += page.length;
      }
      return (rows as List)
          .cast<Map<String, dynamic>>()
          .map(fixUp ?? (r) => r)
          .map((r) => _applyFallbacks(r, fallbackNulls))
          .toList();
    } catch (e, st) {
      debugPrint('SupabaseRefFetchService: fetch $tableName failed: $e');
      throw SupabaseRefFetchException(
        'Failed to fetch $tableName: $e',
        stackTrace: st,
      );
    }
  }

  /// Error marker shared with callers that display friendly-dropdown loaders.
  ///
  /// A successful lookup that returns an empty list is *not* an error — only a
  /// genuine network/permission failure produces `-error-`.
  static const String errorLoadLabel = '-error-';

  // ──────────────────────────────────────────────────────────────
  //  COURT COMPLEX (court_complex)
  // ──────────────────────────────────────────────────────────────

  /// Fetches court complexes from Supabase `court_complex`,
  /// filtered server-side by [stateName] and [districtName] (or resolved from [districtId]).
  static Future<List<Map<String, dynamic>>> fetchCourtComplexes({
    String? districtId,
    String? stateName,
    String? districtName,
  }) async {
    if (districtId != null && (districtName == null || stateName == null)) {
      try {
        final db = AppDatabase.instance;
        final d = await (db.select(
          db.districts,
        )..where((tbl) => tbl.id.equals(districtId))).getSingleOrNull();
        if (d != null) {
          districtName ??= d.districtName;
          stateName ??= d.state;
        }
      } catch (_) {}
    }
    if ((stateName == null || stateName.trim().isEmpty) &&
        (districtName == null || districtName.trim().isEmpty)) {
      return const [];
    }
    var request = _client
        .from('court_complex')
        .select('id, court_complex_name, state_name, district_name');
    if (stateName != null && stateName.trim().isNotEmpty) {
      request = request.ilike('state_name', stateName.trim());
    }
    if (districtName != null && districtName.trim().isNotEmpty) {
      request = request.ilike('district_name', districtName.trim());
    }
    final rows = await request.order('court_complex_name');
    return (rows as List).cast<Map<String, dynamic>>();
  }

  // ──────────────────────────────────────────────────────────────
  //  CASE TYPE (case_type)
  // ──────────────────────────────────────────────────────────────

  // `case_type` is large (~28,500 rows, ~17 MB with `parents_json`). Screens
  // must never pull all of it to show names: the Cases and Calendar screens
  // used to, each in ~58 back-to-back requests at every start, which competed
  // with the first download after sign-in. Case types are global reference
  // data (no firm), so the two lookups below may keep what they fetched for
  // the session.

  static final _uuid = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  /// Names of the case types that cases on this device refer to by id (most
  /// cases store the name itself). Kept current by [watchCaseTypeNames].
  static final ValueNotifier<Map<String, String>> caseTypeNameById =
      ValueNotifier(const {});

  static final Set<String> _caseTypeIdsAsked = {};
  static StreamSubscription<void>? _caseTypeWatch;

  /// Starts (once per run) resolving the names of the case types the local
  /// cases refer to by id, as cases arrive. Fetches only ids not asked yet.
  static void watchCaseTypeNames() {
    if (_caseTypeWatch != null) return;
    final db = AppDatabase.instance;
    _caseTypeWatch = db
        .customSelect(
          'SELECT DISTINCT case_type AS v FROM cases '
          "WHERE case_type IS NOT NULL AND case_type <> ''",
          readsFrom: {db.cases},
        )
        .watch()
        .listen(
          (rows) => unawaited(
            resolveCaseTypeNames([for (final r in rows) r.read<String>('v')]),
          ),
          onError: (Object e) =>
              debugPrint('SupabaseRefFetchService: case type watch: $e'),
        );
  }

  /// Fetches the names of those [values] that are case type ids and were not
  /// fetched yet into [caseTypeNameById]. Values that are not ids (names)
  /// are ignored. A failed fetch is tried again on the next call.
  static Future<void> resolveCaseTypeNames(Iterable<String> values) async {
    final missing = {
      for (final v in values)
        if (_uuid.hasMatch(v) && !_caseTypeIdsAsked.contains(v)) v,
    }.toList();
    if (missing.isEmpty) return;
    _caseTypeIdsAsked.addAll(missing);
    try {
      final found = <String, String>{};
      for (var i = 0; i < missing.length; i += 100) {
        final chunk = missing.sublist(
          i,
          i + 100 < missing.length ? i + 100 : missing.length,
        );
        final rows = await _client
            .from('case_type')
            .select('id, case_type_name')
            .inFilter('id', chunk);
        for (final r in rows) {
          final name = r['case_type_name']?.toString();
          if (name != null && name.isNotEmpty) found[r['id'].toString()] = name;
        }
      }
      if (found.isNotEmpty) {
        caseTypeNameById.value = {...caseTypeNameById.value, ...found};
      }
    } catch (e) {
      _caseTypeIdsAsked.removeAll(missing);
      debugPrint('SupabaseRefFetchService: case type names: $e');
    }
  }

  static Future<List<String>>? _allCaseTypeNames;

  /// Every distinct case type name, sorted (the case edit dropdown). Names
  /// only, pages fetched in parallel, once per run; a failure is retried on
  /// the next call.
  static Future<List<String>> allCaseTypeNames() {
    return _allCaseTypeNames ??= _loadAllCaseTypeNames().catchError((Object e) {
      _allCaseTypeNames = null;
      throw SupabaseRefFetchException('Failed to fetch case_type: $e');
    });
  }

  /// Starts [allCaseTypeNames] in the background (a case editor is open),
  /// so the first edit does not wait for it.
  static void prefetchCaseTypeNames() {
    if (_allCaseTypeNames != null) return;
    allCaseTypeNames().then((_) {}, onError: (Object _) {});
  }

  static Future<List<String>> _loadAllCaseTypeNames() async {
    const page = 1000; // the API's max rows per request
    const parallel = 6;
    final names = <String>{};
    var start = 0;
    while (true) {
      final pages = await Future.wait([
        for (var i = 0; i < parallel; i++)
          _client
              .from('case_type')
              .select('case_type_name')
              .order('id')
              .range(start + i * page, start + (i + 1) * page - 1),
      ]);
      var last = false;
      for (final rows in pages) {
        for (final r in rows) {
          final name = r['case_type_name']?.toString().trim();
          if (name != null && name.isNotEmpty) names.add(name);
        }
        if (rows.length < page) last = true;
      }
      if (last) break;
      start += parallel * page;
    }
    return names.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  /// Fetches all case types (global, shared across every firm).
  ///
  /// The `parents_json` column arrives as a JSON object from PostgREST
  /// (`{court: [...], zone_bench: [...], court_complex: [...]}`) and is
  /// normalised here to the JSON-encoded string the UI matcher expects
  /// ([normalizeParentsJson]) — matching the Pre-schema-lift offline shape.
  static Future<List<Map<String, dynamic>>> fetchCaseTypes({
    List<String>? parentIds,
    List<String> parentKeys = const [
      'tribunal',
      'zone_bench',
      'court',
      'court_complex',
      'establishment',
    ],
  }) {
    if (parentIds != null && parentIds.isEmpty) {
      return Future.value(const []);
    }
    final filter = parentIds == null
        ? null
        : [
            for (final key in parentKeys)
              for (final id in parentIds) 'parents_json->>$key.like.*$id*',
          ].join(',');
    return _fetchTable(
      'case_type',
      columns: const ['id', 'case_type_name', 'parents_json'],
      orderColumn: 'case_type_name',
      paginate: true,
      filter: filter,
      fixUp: (row) {
        if (row['parents_json'] is! String) {
          row['parents_json'] = row['parents_json'] == null
              ? null
              : jsonEncode(row['parents_json']);
        }
        return row;
      },
    );
  }

  /// Converts a `parents_json` value to the canonical JSON-encoded string.
  /// Callers that filter case types jurisdictionally (e.g.
  /// `caseTypeMatchesJurisdiction`) consume the string shape.
  static String? normalizeParentsJson(dynamic parents) {
    if (parents == null) return null;
    if (parents is String) return parents;
    return jsonEncode(parents);
  }

  // ──────────────────────────────────────────────────────────────
  //  HIGH COURT LIST (high_court_list)
  // ──────────────────────────────────────────────────────────────

  /// Fetches all High Court references (global, shared across every firm).
  ///
  /// Columns: id, created_at, high_court_name, updated_at
  static Future<List<Map<String, dynamic>>> fetchHighCourtLists() =>
      _fetchTable(
        'high_court_list',
        orderColumn: 'high_court_name',
        fallbackNulls: {'high_court_name': '(unnamed high court)'},
      );

  // ──────────────────────────────────────────────────────────────
  //  BENCH LIST (bench_list)
  // ──────────────────────────────────────────────────────────────

  /// Fetches benches, optionally narrowed to one High Court when [parentId]
  /// and [parentType] are provided (parent_type = 'high_court_list').
  ///
  /// Columns: id, created_at, bench_name, kind, parent_type, parent_id,
  /// state_name, updated_at
  static Future<List<Map<String, dynamic>>> fetchBenchLists({
    String? parentId,
    String? parentType,
  }) {
    return _fetchWithFilters(
      'bench_list',
      filters: {'parent_id': ?parentId, 'parent_type': ?parentType},
      orderColumns: ['bench_name'],
      fallbackNulls: {'bench_name': '(unnamed bench)'},
    );
  }

  // ──────────────────────────────────────────────────────────────
  //  ESTABLISHMENT LIST (establishment_list)
  // ──────────────────────────────────────────────────────────────

  /// Fetches the establishment list (global), optionally narrowed to one
  /// court complex via its `court_complex_id` FK.
  ///
  /// Columns: id, created_at, establishment_name, court_complex_id,
  /// state_name, district_name, updated_at
  static Future<List<Map<String, dynamic>>> fetchEstablishmentLists({
    String? courtComplexId,
    String? stateName,
    String? districtName,
  }) {
    return _fetchWithFilters(
      'establishment_list',
      filters: {
        'court_complex_id': ?courtComplexId,
        'state_name': ?stateName,
        'district_name': ?districtName,
      },
      orderColumns: ['establishment_name'],
      fallbackNulls: {'establishment_name': '(unnamed establishment)'},
    );
  }

  // ──────────────────────────────────────────────────────────────
  //  TRIBUNAL LIST (tribunal_list)
  // ──────────────────────────────────────────────────────────────

  /// Fetches the tribunal list (global). Note the created column on this
  /// table is literally named `created`, not `created_at`.
  ///
  /// Columns: id, created, tribunal_name, updated_at
  static Future<List<Map<String, dynamic>>> fetchTribunalLists() =>
      _fetchTable('tribunal_list', orderColumn: 'tribunal_name');

  // ──────────────────────────────────────────────────────────────
  //  TRIBUNAL LOCATION LIST (tribunal_location_list)
  // ──────────────────────────────────────────────────────────────

  /// Fetches the DRT / DRAT locations, optionally narrowed to one tribunal
  /// via its `tribunal_list.id` [parentId].
  ///
  /// Columns: id, created_at, location_name, parent_id, updated_at
  static Future<List<Map<String, dynamic>>> fetchTribunalLocationLists({
    String? parentId,
  }) {
    return _fetchWithFilters(
      'tribunal_location_list',
      filters: {'parent_id': ?parentId},
      orderColumns: ['location_name'],
      fallbackNulls: {'location_name': '(unnamed location)'},
    );
  }

  // ──────────────────────────────────────────────────────────────
  //  CONSUMER FORUM STATE / DISTRICT (consumer_forum_state,
  //  consumer_forum_district) — e-Jagriti SCDRC / DCDRC lists
  // ──────────────────────────────────────────────────────────────

  /// Fetches the consumer forum states / commission benches.
  ///
  /// Columns: id, created_at, updated_at, sl, state_name
  static Future<List<Map<String, dynamic>>> fetchConsumerForumStates() =>
      _fetchTable('consumer_forum_state', orderColumn: 'state_name');

  /// Fetches the consumer forum districts, optionally narrowed to one
  /// consumer forum state via its `consumer_forum_state.id` [stateId].
  ///
  /// Columns: id, created_at, updated_at, sl, district_name, state_id,
  /// state_name
  static Future<List<Map<String, dynamic>>> fetchConsumerForumDistricts({
    String? stateId,
  }) {
    return _fetchWithFilters(
      'consumer_forum_district',
      filters: {'state_id': ?stateId},
      orderColumns: ['district_name'],
      fallbackNulls: {'district_name': '(unnamed district)'},
    );
  }

  // ──────────────────────────────────────────────────────────────
  //  Shared filter helper
  // ──────────────────────────────────────────────────────────────

  /// Generalized fetch that appends server-side `.eq()` filters in the order
  /// given, then orders by [orderColumns] (mixed ascending is not needed by
  /// any consumer, so all ascending).
  static Future<List<Map<String, dynamic>>> _fetchWithFilters(
    String tableName, {
    required Map<String, dynamic> filters,
    required List<String> orderColumns,
    required Map<String, String> fallbackNulls,
    List<String> columns = const ['*'],
  }) async {
    try {
      // Chained supabase builders return progressively narrower subtypes
      // (filter → transformer), so rather than reassigning a builder variable
      // the full query is built in one chain: filters first, then a single
      // server-side order. Any additional order keys are applied client-side
      // for stable sorted dropdowns.
      var query = _client.from(tableName).select(columns.join(', '));
      for (final entry in filters.entries) {
        query = query.eq(entry.key, entry.value);
      }
      final rows = await query.order(
        orderColumns.first,
        ascending: true,
        nullsFirst: false,
      );
      final mapped = (rows as List)
          .cast<Map<String, dynamic>>()
          .map((r) => _applyFallbacks(r, fallbackNulls))
          .toList();
      if (orderColumns.length > 1) {
        mapped.sort((a, b) {
          for (final col in orderColumns) {
            final c = (a[col]?.toString() ?? '').compareTo(
              b[col]?.toString() ?? '',
            );
            if (c != 0) return c;
          }
          return 0;
        });
      }
      return mapped;
    } catch (e, st) {
      debugPrint('SupabaseRefFetchService: fetch $tableName failed: $e');
      throw SupabaseRefFetchException(
        'Failed to fetch $tableName: $e',
        stackTrace: st,
      );
    }
  }

  /// Replaces NULL display columns with a friendly fallback so rows sort
  /// predictably and dropdown labels never render 'null'.
  static Map<String, dynamic> _applyFallbacks(
    Map<String, dynamic> row,
    Map<String, String> fallbacks,
  ) {
    for (final entry in fallbacks.entries) {
      if (row[entry.key] == null || row[entry.key] == '') {
        row[entry.key] = entry.value;
      }
    }
    return row;
  }
}

/// Thrown by [SupabaseRefFetchService] whenever a reference fetch fails —
/// callers should surface `errorLoadLabel` and offer a refresh path instead
/// of falling through to an empty list.
class SupabaseRefFetchException implements Exception {
  final String message;
  final StackTrace? stackTrace;

  const SupabaseRefFetchException(this.message, {this.stackTrace});

  @override
  String toString() => 'SupabaseRefFetchException: $message';
}
