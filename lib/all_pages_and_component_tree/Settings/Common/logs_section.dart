import 'package:avdok/services/e2ee/e2ee_sync.dart';
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:avdok/Global/functions/ist_time.dart';
import 'package:avdok/Global/toast/toast_service.dart';
import 'package:avdok/Global/widgets/app_back_button.dart';
import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'package:avdok/models/user_model.dart';
import 'package:avdok/services/globals.dart';

/// Settings -> Logs (admins only): the firm's activity log with dynamic
/// filters, live updates and lazy loading.
///
/// * Rows come from `public.logs`, newest first, [_pageSize] at a time. The
///   cursor is (created_at, id), so rows arriving while you scroll never shift
///   the next page.
/// * New rows arrive over realtime (logs is in the supabase_realtime
///   publication, filtered to the firm). They are added at the top when the
///   list is scrolled to the top and held behind a "N new logs" pill otherwise.
/// * Filters: date (presets and a custom range), section (table), action,
///   user, status, source and a text search. The choices come from the data
///   (`public.log_filter_options`), so a new section shows up on its own.
/// * How far back the date filter reaches is the plan's `max_days_log`; older
///   rows are removed nightly by the cleanup cron. Longer presets are shown
///   locked.
class LogsSection extends StatelessWidget {
  /// Shows the "Activity logs" heading; the phone page has it in its app bar.
  final bool showHeader;
  const LogsSection({super.key, this.showHeader = true});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<UserModel?>(
      valueListenable: Globals.userDetailsListenable,
      builder: (context, user, _) {
        final isAdmin = user?.admin == true || user?.adminAdvocate == true;
        if (!isAdmin) return const SizedBox.shrink();
        return _LogsBody(showHeader: showHeader);
      },
    );
  }
}

/// Phone: the same section on its own page, opened from Settings.
class LogsPage extends StatelessWidget {
  const LogsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return PhoneScaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        leading: const AppBackButton(),
        backgroundColor: colorScheme.surface,
        elevation: 0,
        title: Text(
          'Logs',
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.bold,
            color: colorScheme.onSurface,
          ),
        ),
      ),
      body: const LogsSection(showHeader: false),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Models and helpers
// ─────────────────────────────────────────────────────────────────────────────

const int _pageSize = 20;
const String _cols =
    'id,created_at,user_id,action,table_name,row_id,description,source,status,error_message';

/// The (preset id, label, days) choices of the date filter. `days` is how far
/// back the preset reaches, compared with the plan's log retention.
const _presets = <(String, String, int)>[
  ('today', 'Today', 1),
  ('yesterday', 'Yesterday', 2),
  ('d7', 'Last 7 days', 7),
  ('d30', 'Last 30 days', 30),
  ('d60', 'Last 60 days', 60),
  ('d90', 'Last 90 days', 90),
  ('d180', 'Last 180 days', 180),
];

const _tableLabels = <String, String>{
  'cases': 'Cases',
  'hearing_date': 'Hearings',
  'clients': 'Clients',
  'invoice': 'Invoices',
  'invoice_settings': 'Invoice settings',
  'expenses': 'Expenses',
  'receipt_payment': 'Receipts',
  'attendance': 'Attendance',
  'attendance_configuration': 'Attendance settings',
  'payroll_configuration': 'Payroll settings',
  'payslip_list': 'Payslips',
  'per_emp_salary': 'Employee salary',
  'per_employee_pf_config': 'PF settings',
  'emp_bank_details': 'Employee bank details',
  'loan': 'Loans',
  'leave_package': 'Leave packages',
  'holiday_list': 'Holidays',
  'users': 'Employees',
  'permissions': 'Permissions',
  'designation': 'Designations',
  'assigned_task': 'Tasks',
  'appointments': 'Appointments',
  'appointment_access': 'Appointment access',
  'global_approval': 'Approvals',
  'services': 'Services',
};

String _humanize(String raw) {
  final words = raw.replaceAll(RegExp(r'[_\-]+'), ' ').trim();
  if (words.isEmpty) return raw;
  return words[0].toUpperCase() + words.substring(1);
}

String _tableLabel(String? t) =>
    t == null || t.isEmpty ? 'General' : (_tableLabels[t] ?? _humanize(t));

String _actionLabel(String? a) {
  final v = (a ?? '').trim();
  if (v.isEmpty) return 'Activity';
  switch (v.toLowerCase()) {
    case 'insert':
    case 'create':
      return 'Created';
    case 'update':
      return 'Updated';
    case 'delete':
      return 'Deleted';
  }
  return _humanize(v);
}

String _sourceLabel(String? s) {
  switch ((s ?? '').toLowerCase()) {
    case 'local':
      return 'App (mobile / desktop)';
    case 'web_app':
      return 'Web app';
    case '':
      return 'Unknown';
  }
  return _humanize(s!);
}

String _statusLabel(String? s) {
  final v = (s ?? '').trim();
  return v.isEmpty ? 'Recorded' : _humanize(v);
}

bool _isFailure(String? s) {
  final v = (s ?? '').toLowerCase();
  return v == 'failed' || v == 'error';
}

enum _Kind { create, update, delete, approve, other }

_Kind _kindOf(String? action) {
  final a = (action ?? '').toLowerCase();
  if (a.contains('delete') || a.contains('remove') || a.contains('deny')) {
    return _Kind.delete;
  }
  if (a.contains('approve')) return _Kind.approve;
  if (a.contains('insert') || a.contains('create') || a.contains('add')) {
    return _Kind.create;
  }
  if (a.contains('update') || a.contains('edit') || a.contains('mark')) {
    return _Kind.update;
  }
  return _Kind.other;
}

class _LogEntry {
  final String id;
  final String createdRaw; // as the server sent it; used as the paging cursor
  final DateTime createdUtc;
  final String? userId;
  final String? action;
  final String? table;
  final String? rowId;
  final String? description;
  final String? source;
  final String? status;
  final String? error;

  const _LogEntry({
    required this.id,
    required this.createdRaw,
    required this.createdUtc,
    this.userId,
    this.action,
    this.table,
    this.rowId,
    this.description,
    this.source,
    this.status,
    this.error,
  });

  factory _LogEntry.fromMap(Map<String, dynamic> m) {
    String? s(String k) {
      final v = m[k]?.toString();
      return v == null || v.isEmpty ? null : v;
    }

    final raw = m['created_at'].toString();
    return _LogEntry(
      id: m['id'].toString(),
      createdRaw: raw,
      createdUtc: DateTime.parse(raw).toUtc(),
      userId: s('user_id'),
      action: s('action'),
      table: s('table_name'),
      rowId: s('row_id'),
      description: s('description'),
      source: s('source'),
      status: s('status'),
      error: s('error_message'),
    );
  }
}

class _Filters {
  /// 'today', 'yesterday', 'd7' ... 'all' or 'custom'.
  final String preset;

  /// First and last day of the range, IST dates at 00:00 (unflagged).
  final DateTime from;
  final DateTime to;
  final Set<String> tables;
  final Set<String> actions;
  final Set<String> users;
  final Set<String> statuses;
  final Set<String> sources;
  final String search;

  const _Filters({
    required this.preset,
    required this.from,
    required this.to,
    this.tables = const {},
    this.actions = const {},
    this.users = const {},
    this.statuses = const {},
    this.sources = const {},
    this.search = '',
  });

  _Filters copyWith({
    String? preset,
    DateTime? from,
    DateTime? to,
    Set<String>? tables,
    Set<String>? actions,
    Set<String>? users,
    Set<String>? statuses,
    Set<String>? sources,
    String? search,
  }) => _Filters(
    preset: preset ?? this.preset,
    from: from ?? this.from,
    to: to ?? this.to,
    tables: tables ?? this.tables,
    actions: actions ?? this.actions,
    users: users ?? this.users,
    statuses: statuses ?? this.statuses,
    sources: sources ?? this.sources,
    search: search ?? this.search,
  );

  bool get hasExtra =>
      tables.isNotEmpty ||
      actions.isNotEmpty ||
      users.isNotEmpty ||
      statuses.isNotEmpty ||
      sources.isNotEmpty ||
      search.isNotEmpty;
}

DateTime _day(DateTime d, int minusDays) =>
    DateTime(d.year, d.month, d.day - minusDays);

/// An IST calendar day's start as a real UTC instant.
DateTime _istDayStartUtc(DateTime d) =>
    DateTime.utc(d.year, d.month, d.day).subtract(IstTime.offset);

// ─────────────────────────────────────────────────────────────────────────────
// The section
// ─────────────────────────────────────────────────────────────────────────────

class _LogsBody extends StatefulWidget {
  final bool showHeader;
  const _LogsBody({required this.showHeader});

  @override
  State<_LogsBody> createState() => _LogsBodyState();
}

class _LogsBodyState extends State<_LogsBody> {
  final _db = Supabase.instance.client;
  final _scroll = ScrollController();
  final _searchCtrl = TextEditingController();

  late _Filters _filters;

  List<_LogEntry> _rows = [];

  /// Where the next page starts: the last row the server returned. Not
  /// `_rows.last`, which differs when rows are filtered on the device.
  ({String createdRaw, String id})? _cursor;
  final List<_LogEntry> _pending = []; // matching rows held behind the pill
  final List<_LogEntry> _incoming = []; // realtime buffer, flushed in batches
  final Set<String> _fresh = {};
  final Set<String> _expanded = {};

  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  String? _error;
  int _req = 0;

  // Filter choices and user names.
  final Map<String, String> _userNames = {};
  final Map<String, String> _userEmails = {};
  final Set<String> _tableOpts = {};
  final Set<String> _actionOpts = {};
  final Set<String> _sourceOpts = {};
  final Set<String> _statusOpts = {};

  RealtimeChannel? _channel;
  Timer? _searchDebounce;
  Timer? _flushTimer;
  Timer? _clockTick;

  String? get _firmId => Globals.firmDetails?.id;

  /// Days of history the plan keeps (0 or less on the plan = no limit).
  int get _windowDays {
    final d = Globals.subscriptionDetails?.maxDaysLog ?? 0;
    return d > 0 ? d : 3650;
  }

  bool get _planHasLimit => (Globals.subscriptionDetails?.maxDaysLog ?? 0) > 0;

  DateTime get _today => IstTime.today;
  DateTime get _minDate => _day(_today, _windowDays);

  @override
  void initState() {
    super.initState();
    _filters = _presetFilters(_windowDays >= 7 ? 'd7' : 'all');
    _scroll.addListener(_onScroll);
    Globals.subscriptionDetailsListenable.addListener(_onPlanChanged);
    _clockTick = Timer.periodic(
      const Duration(seconds: 30),
      (_) => mounted ? setState(() {}) : null,
    );
    _loadChoices();
    _reload();
    _subscribe();
  }

  @override
  void dispose() {
    Globals.subscriptionDetailsListenable.removeListener(_onPlanChanged);
    _searchDebounce?.cancel();
    _flushTimer?.cancel();
    _clockTick?.cancel();
    final channel = _channel;
    if (channel != null) _db.removeChannel(channel);
    _scroll.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  // ── Filters ───────────────────────────────────────────────────────────────

  _Filters _presetFilters(String preset, {_Filters? base}) {
    final today = _today;
    var from = today;
    var to = today;
    switch (preset) {
      case 'today':
        break;
      case 'yesterday':
        from = to = _day(today, 1);
      case 'all':
        from = _minDate;
      default:
        final days = _presets.firstWhere((p) => p.$1 == preset).$3;
        from = _day(today, days - 1);
    }
    if (from.isBefore(_minDate)) from = _minDate;
    return (base ?? _Filters(preset: preset, from: from, to: to)).copyWith(
      preset: preset,
      from: from,
      to: to,
    );
  }

  void _onPlanChanged() {
    if (!mounted) return;
    if (_filters.from.isBefore(_minDate)) {
      _apply(_presetFilters(_windowDays >= 7 ? 'd7' : 'all', base: _filters));
    } else {
      setState(() {});
    }
    _loadChoices();
  }

  void _apply(_Filters next) {
    setState(() => _filters = next);
    _reload();
  }

  String get _rangeLabel {
    final f = _filters;
    for (final p in _presets) {
      if (p.$1 == f.preset) return p.$2;
    }
    if (f.preset == 'all') {
      return _planHasLimit ? 'Full plan history' : 'All time';
    }
    final fmt = DateFormat('d MMM');
    final fmtY = DateFormat('d MMM yyyy');
    if (f.from == f.to) return fmtY.format(f.from);
    return '${fmt.format(f.from)} – ${fmtY.format(f.to)}';
  }

  /// Real UTC bounds of the date filter. The upper bound is open when the range
  /// reaches today, so rows logged from now on are included.
  DateTime get _fromUtc => _istDayStartUtc(_filters.from);
  DateTime? get _toUtcExclusive => _filters.to == _today
      ? null
      : _istDayStartUtc(
          DateTime(_filters.to.year, _filters.to.month, _filters.to.day + 1),
        );

  String _cleanSearch(String s) =>
      s.replaceAll(RegExp(r'[,()%*_"\\]'), ' ').trim();

  // ── Data ──────────────────────────────────────────────────────────────────

  Future<void> _loadChoices() async {
    final firmId = _firmId;
    if (firmId == null) return;
    try {
      final users = await _db
          .from('users')
          .select('id,name,email')
          .eq('firm_id', firmId);
      final opts = await _db.rpc(
        'log_filter_options',
        params: {'p_from': _istDayStartUtc(_minDate).toIso8601String()},
      );
      if (!mounted) return;
      setState(() {
        for (final u in (users as List)) {
          final id = u['id'].toString();
          _userNames[id] = (u['name']?.toString().trim().isNotEmpty ?? false)
              ? u['name'].toString()
              : (u['email']?.toString() ?? 'Unnamed user');
          if (u['email'] != null) _userEmails[id] = u['email'].toString();
        }
        if (opts is Map) {
          Set<String> read(String k) =>
              ((opts[k] as List?) ?? const []).map((e) => e.toString()).toSet();
          _tableOpts.addAll(read('tables'));
          _actionOpts.addAll(read('actions'));
          _sourceOpts.addAll(read('sources'));
          _statusOpts.addAll(read('statuses'));
        }
      });
    } catch (_) {
      // The filters just fall back to what has been seen in the list.
    }
  }

  Future<void> _reload() async {
    final req = ++_req;
    setState(() {
      _loading = true;
      _error = null;
      _rows = [];
      _cursor = null;
      _pending.clear();
      _fresh.clear();
      _hasMore = true;
    });
    await _fetchPage(req);
  }

  Future<void> _fetchPage(int req) async {
    final firmId = _firmId;
    if (firmId == null) {
      setState(() {
        _loading = false;
        _hasMore = false;
      });
      return;
    }
    final f = _filters;
    try {
      // Encrypted firm: descriptions are encrypted and searched on the
      // device (the search text never goes to the server).
      final encrypted = E2eeSync.encryptWrites;
      var q = _db
          .from('logs')
          .select(_cols)
          .eq('firm_id', firmId)
          .gte('created_at', _fromUtc.toIso8601String());
      final to = _toUtcExclusive;
      if (to != null) q = q.lt('created_at', to.toIso8601String());
      if (f.tables.isNotEmpty) q = q.inFilter('table_name', f.tables.toList());
      if (f.actions.isNotEmpty) q = q.inFilter('action', f.actions.toList());
      if (f.users.isNotEmpty) q = q.inFilter('user_id', f.users.toList());
      if (f.statuses.isNotEmpty) q = q.inFilter('status', f.statuses.toList());
      if (f.sources.isNotEmpty) q = q.inFilter('source', f.sources.toList());
      final term = _cleanSearch(f.search);
      if (term.isNotEmpty && !encrypted) {
        q = q.ilike('description', '%$term%');
      }
      final c = _cursor;
      if (c != null) {
        q = q.or(
          'created_at.lt.${c.createdRaw},and(created_at.eq.${c.createdRaw},id.lt.${c.id})',
        );
      }
      final res = await q
          .order('created_at', ascending: false)
          .order('id', ascending: false)
          .limit(_pageSize);
      if (!mounted || req != _req) return;

      final raw = (res as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      final cursor = raw.isEmpty
          ? _cursor
          : (
              createdRaw: raw.last['created_at'].toString(),
              id: raw.last['id'].toString(),
            );
      final decrypted = await E2eeSync.decryptAll('logs', raw);
      if (!mounted || req != _req) return;
      final needle = term.toLowerCase();
      final fetched = [
        for (final m in decrypted)
          if (!encrypted ||
              needle.isEmpty ||
              (m['description']?.toString().toLowerCase() ?? '').contains(
                needle,
              ))
            _LogEntry.fromMap(m),
      ];
      final have = _rows.map((r) => r.id).toSet();
      setState(() {
        _rows = [..._rows, ...fetched.where((r) => !have.contains(r.id))];
        _cursor = cursor;
        _hasMore = raw.length == _pageSize;
        _loading = false;
        _loadingMore = false;
        _error = null;
        for (final r in fetched) {
          _learn(r);
        }
      });
      _fillViewport();
    } catch (e) {
      if (!mounted || req != _req) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = 'Could not load logs. Check your connection and try again.';
      });
    }
  }

  void _learn(_LogEntry r) {
    if (r.table != null) _tableOpts.add(r.table!);
    if (r.action != null) _actionOpts.add(r.action!);
    if (r.source != null) _sourceOpts.add(r.source!);
    if (r.status != null) _statusOpts.add(r.status!);
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore || _error != null) return;
    setState(() => _loadingMore = true);
    await _fetchPage(_req);
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 320) {
      _loadMore();
    }
  }

  /// A tall screen can show 20 rows without a scrollbar; keep loading until
  /// the list overflows or there is nothing more.
  void _fillViewport() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      if (_hasMore && _scroll.position.maxScrollExtent <= 0) _loadMore();
    });
  }

  // ── Realtime ──────────────────────────────────────────────────────────────

  void _subscribe() {
    final firmId = _firmId;
    if (firmId == null) return;
    _channel = _db
        .channel('logs_view_$firmId')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'logs',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'firm_id',
            value: firmId,
          ),
          callback: (payload) async {
            try {
              final row = await E2eeSync.decrypt(
                'logs',
                Map<String, dynamic>.from(payload.newRecord),
              );
              if (row == null) return;
              _incoming.add(_LogEntry.fromMap(row));
            } catch (_) {
              return;
            }
            // A burst (an import logs hundreds of rows) becomes one update.
            _flushTimer?.cancel();
            _flushTimer = Timer(
              const Duration(milliseconds: 400),
              _flushIncoming,
            );
          },
        )
        .subscribe();
  }

  bool _matches(_LogEntry r) {
    final f = _filters;
    if (r.createdUtc.isBefore(_fromUtc)) return false;
    final to = _toUtcExclusive;
    if (to != null && !r.createdUtc.isBefore(to)) return false;
    if (f.tables.isNotEmpty && !f.tables.contains(r.table)) return false;
    if (f.actions.isNotEmpty && !f.actions.contains(r.action)) return false;
    if (f.users.isNotEmpty && !f.users.contains(r.userId)) return false;
    if (f.statuses.isNotEmpty && !f.statuses.contains(r.status)) return false;
    if (f.sources.isNotEmpty && !f.sources.contains(r.source)) return false;
    final term = _cleanSearch(f.search).toLowerCase();
    if (term.isNotEmpty &&
        !(r.description ?? '').toLowerCase().contains(term)) {
      return false;
    }
    return true;
  }

  int _newestFirst(_LogEntry a, _LogEntry b) {
    final c = b.createdUtc.compareTo(a.createdUtc);
    return c != 0 ? c : b.id.compareTo(a.id);
  }

  void _flushIncoming() {
    if (!mounted || _incoming.isEmpty) return;
    final batch = List<_LogEntry>.from(_incoming);
    _incoming.clear();
    final known = {..._rows.map((r) => r.id), ..._pending.map((r) => r.id)};
    final mine = batch.where((r) => !known.contains(r.id)).toList();
    for (final r in mine) {
      _learn(r);
    }
    final matching = mine.where(_matches).toList();
    if (matching.isEmpty) {
      setState(() {});
      return;
    }
    final atTop = !_scroll.hasClients || _scroll.offset < 80;
    setState(() {
      if (atTop && _pending.isEmpty) {
        _mergeIntoRows(matching);
      } else {
        _pending.addAll(matching);
      }
    });
  }

  void _mergeIntoRows(List<_LogEntry> add) {
    _rows = [..._rows, ...add]..sort(_newestFirst);
    for (final r in add) {
      _fresh.add(r.id);
      Timer(const Duration(seconds: 8), () {
        if (mounted) setState(() => _fresh.remove(r.id));
      });
    }
  }

  void _showPending() {
    setState(() {
      _mergeIntoRows(List<_LogEntry>.from(_pending));
      _pending.clear();
    });
    if (_scroll.hasClients) {
      _scroll.animateTo(
        0,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
  }

  // ── Pickers ───────────────────────────────────────────────────────────────

  Future<void> _pickDate() async {
    final result = await showDialog<_DateChoice>(
      context: context,
      builder: (_) => _DateDialog(
        current: _filters,
        today: _today,
        minDate: _minDate,
        windowDays: _windowDays,
        planHasLimit: _planHasLimit,
      ),
    );
    if (result == null || !mounted) return;
    if (result.preset == 'custom') {
      _apply(
        _filters.copyWith(preset: 'custom', from: result.from, to: result.to),
      );
    } else {
      _apply(_presetFilters(result.preset, base: _filters));
    }
  }

  Future<void> _pickMulti({
    required String title,
    required List<(String, String)> options,
    required Set<String> selected,
    required _Filters Function(Set<String>) update,
  }) async {
    final result = await showDialog<Set<String>>(
      context: context,
      builder: (_) => _MultiSelectDialog(
        title: title,
        options: options,
        selected: selected,
      ),
    );
    if (result == null || !mounted) return;
    _apply(update(result));
  }

  List<(String, String)> _sorted(
    Iterable<String> values,
    String Function(String) label,
  ) {
    final list = values.map((v) => (v, label(v))).toList()
      ..sort((a, b) => a.$2.toLowerCase().compareTo(b.$2.toLowerCase()));
    return list;
  }

  String _userName(String? id) {
    if (id == null) return 'System';
    return _userNames[id] ?? 'Unknown user';
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final f = _filters;
    final padding = widget.showHeader ? 24.0 : 16.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            padding,
            widget.showHeader ? 20 : 8,
            padding,
            0,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.showHeader) ...[
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Activity logs',
                        style: textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    _liveBadge(colorScheme, textTheme),
                  ],
                ),
                const SizedBox(height: 4),
              ] else
                Align(
                  alignment: Alignment.centerRight,
                  child: _liveBadge(colorScheme, textTheme),
                ),
              Text(
                _planHasLimit
                    ? 'Everything done in your firm. Your plan keeps logs for '
                          '$_windowDays days.'
                    : 'Everything done in your firm.',
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _searchCtrl,
                textInputAction: TextInputAction.search,
                onChanged: (v) {
                  _searchDebounce?.cancel();
                  _searchDebounce = Timer(
                    const Duration(milliseconds: 450),
                    () {
                      if (!mounted || v.trim() == _filters.search) return;
                      _apply(_filters.copyWith(search: v.trim()));
                    },
                  );
                },
                decoration: InputDecoration(
                  hintText: 'Search in log descriptions',
                  isDense: true,
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  suffixIcon: _searchCtrl.text.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: () {
                            _searchCtrl.clear();
                            _apply(_filters.copyWith(search: ''));
                          },
                        ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _FilterButton(
                      icon: Icons.calendar_today_rounded,
                      label: _rangeLabel,
                      active: true,
                      onTap: _pickDate,
                    ),
                    _FilterButton(
                      icon: Icons.apps_rounded,
                      label: 'Section',
                      count: f.tables.length,
                      onTap: () => _pickMulti(
                        title: 'Section',
                        options: _sorted(_tableOpts, _tableLabel),
                        selected: f.tables,
                        update: (s) => _filters.copyWith(tables: s),
                      ),
                    ),
                    _FilterButton(
                      icon: Icons.bolt_rounded,
                      label: 'Action',
                      count: f.actions.length,
                      onTap: () => _pickMulti(
                        title: 'Action',
                        options: _sorted(_actionOpts, _actionLabel),
                        selected: f.actions,
                        update: (s) => _filters.copyWith(actions: s),
                      ),
                    ),
                    _FilterButton(
                      icon: Icons.person_outline_rounded,
                      label: 'User',
                      count: f.users.length,
                      onTap: () => _pickMulti(
                        title: 'User',
                        options: _sorted(_userNames.keys, _userName),
                        selected: f.users,
                        update: (s) => _filters.copyWith(users: s),
                      ),
                    ),
                    _FilterButton(
                      icon: Icons.flag_outlined,
                      label: 'Status',
                      count: f.statuses.length,
                      onTap: () => _pickMulti(
                        title: 'Status',
                        options: _sorted(_statusOpts, _statusLabel),
                        selected: f.statuses,
                        update: (s) => _filters.copyWith(statuses: s),
                      ),
                    ),
                    _FilterButton(
                      icon: Icons.devices_rounded,
                      label: 'Source',
                      count: f.sources.length,
                      onTap: () => _pickMulti(
                        title: 'Source',
                        options: _sorted(_sourceOpts, _sourceLabel),
                        selected: f.sources,
                        update: (s) => _filters.copyWith(sources: s),
                      ),
                    ),
                    if (f.hasExtra)
                      TextButton.icon(
                        onPressed: () {
                          _searchCtrl.clear();
                          _apply(
                            _Filters(preset: f.preset, from: f.from, to: f.to),
                          );
                        },
                        icon: const Icon(
                          Icons.filter_alt_off_rounded,
                          size: 18,
                        ),
                        label: const Text('Clear filters'),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
        Divider(height: 1, color: colorScheme.outline.withValues(alpha: 0.5)),
        Expanded(child: _buildList(colorScheme, textTheme, padding)),
      ],
    );
  }

  Widget _liveBadge(ColorScheme colorScheme, TextTheme textTheme) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: const BoxDecoration(
            color: Color(0xFF2E9E5B),
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          'Live',
          style: textTheme.labelMedium?.copyWith(
            color: colorScheme.onSurfaceVariant,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  Widget _buildList(
    ColorScheme colorScheme,
    TextTheme textTheme,
    double padding,
  ) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _rows.isEmpty) {
      return _message(
        colorScheme,
        textTheme,
        Icons.wifi_off_rounded,
        _error!,
        action: FilledButton.tonal(
          onPressed: _reload,
          child: const Text('Retry'),
        ),
      );
    }
    if (_rows.isEmpty) {
      return _message(
        colorScheme,
        textTheme,
        Icons.history_toggle_off_rounded,
        'No logs for these filters.',
        subtitle: _planHasLimit
            ? 'Logs are kept for $_windowDays days on your plan.'
            : null,
        action: _filters.hasExtra
            ? TextButton(
                onPressed: () {
                  _searchCtrl.clear();
                  _apply(
                    _Filters(
                      preset: _filters.preset,
                      from: _filters.from,
                      to: _filters.to,
                    ),
                  );
                },
                child: const Text('Clear filters'),
              )
            : null,
      );
    }

    final tail = 1; // footer row
    return Stack(
      children: [
        ListView.builder(
          controller: _scroll,
          padding: EdgeInsets.fromLTRB(padding, 12, padding, 24),
          itemCount: _rows.length + tail,
          itemBuilder: (context, i) {
            if (i == _rows.length) return _footer(colorScheme, textTheme);
            return _buildTile(_rows[i], colorScheme, textTheme);
          },
        ),
        if (_pending.isNotEmpty)
          Positioned(
            top: 10,
            left: 0,
            right: 0,
            child: Center(
              child: FilledButton.icon(
                onPressed: _showPending,
                icon: const Icon(Icons.arrow_upward_rounded, size: 18),
                label: Text(
                  '${_pending.length} new ${_pending.length == 1 ? 'log' : 'logs'}',
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _footer(ColorScheme colorScheme, TextTheme textTheme) {
    Widget child;
    if (_loadingMore) {
      child = const SizedBox(
        width: 22,
        height: 22,
        child: CircularProgressIndicator(strokeWidth: 2.5),
      );
    } else if (_error != null) {
      child = TextButton(onPressed: _loadMore, child: Text('$_error  Retry'));
    } else if (_hasMore) {
      child = TextButton(onPressed: _loadMore, child: const Text('Load more'));
    } else {
      child = Text(
        _planHasLimit
            ? 'End of logs · ${_rows.length} shown. Your plan keeps $_windowDays days.'
            : 'End of logs · ${_rows.length} shown.',
        textAlign: TextAlign.center,
        style: textTheme.bodySmall?.copyWith(
          color: colorScheme.onSurfaceVariant,
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Center(child: child),
    );
  }

  Widget _message(
    ColorScheme colorScheme,
    TextTheme textTheme,
    IconData icon,
    String text, {
    String? subtitle,
    Widget? action,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: colorScheme.onSurfaceVariant),
            const SizedBox(height: 12),
            Text(
              text,
              textAlign: TextAlign.center,
              style: textTheme.titleSmall,
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 4),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 12), action],
          ],
        ),
      ),
    );
  }

  // ── One log ───────────────────────────────────────────────────────────────

  String _relative(DateTime utc) {
    final diff = IstTime.utcNow.difference(utc);
    if (diff.inSeconds < 45) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
    if (diff.inHours < 24) return '${diff.inHours} h ago';
    if (diff.inDays < 7) return '${diff.inDays} d ago';
    return '';
  }

  Widget _buildTile(_LogEntry r, ColorScheme colorScheme, TextTheme textTheme) {
    final failed = _isFailure(r.status);
    final kind = _kindOf(r.action);
    final (IconData icon, Color color) = failed
        ? (Icons.error_outline_rounded, colorScheme.error)
        : switch (kind) {
            _Kind.create => (
              Icons.add_circle_outline_rounded,
              const Color(0xFF2E9E5B),
            ),
            _Kind.update => (Icons.edit_outlined, const Color(0xFF3B6FD4)),
            _Kind.delete => (Icons.delete_outline_rounded, colorScheme.error),
            _Kind.approve => (Icons.verified_outlined, const Color(0xFF8E5BD0)),
            _Kind.other => (Icons.bolt_outlined, colorScheme.onSurfaceVariant),
          };
    final open = _expanded.contains(r.id);
    final isFresh = _fresh.contains(r.id);
    final ist = IstTime.toIst(r.createdUtc);
    final rel = _relative(r.createdUtc);
    final title = r.description ?? _actionLabel(r.action);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: isFresh
            ? colorScheme.primaryContainer.withValues(alpha: 0.35)
            : colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => setState(() {
            open ? _expanded.remove(r.id) : _expanded.add(r.id);
          }),
          child: Container(
            decoration: BoxDecoration(
              border: Border.all(
                color: failed
                    ? colorScheme.error.withValues(alpha: 0.5)
                    : colorScheme.outline.withValues(alpha: 0.4),
              ),
              borderRadius: BorderRadius.circular(12),
            ),
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Icon(icon, size: 19, color: color),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: open ? null : 2,
                            overflow: open ? null : TextOverflow.ellipsis,
                            style: textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              _pill(
                                _tableLabel(r.table),
                                colorScheme.primary,
                                colorScheme,
                              ),
                              _pill(_actionLabel(r.action), color, colorScheme),
                              if (failed)
                                _pill('Failed', colorScheme.error, colorScheme),
                              if (isFresh)
                                _pill(
                                  'New',
                                  const Color(0xFF2E9E5B),
                                  colorScheme,
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 14,
                            runSpacing: 2,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              _meta(
                                Icons.person_outline_rounded,
                                _userName(r.userId),
                                colorScheme,
                                textTheme,
                              ),
                              _meta(
                                Icons.schedule_rounded,
                                '${DateFormat('d MMM yyyy, hh:mm a').format(ist)}'
                                '${rel.isEmpty ? '' : ' · $rel'}',
                                colorScheme,
                                textTheme,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      open
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ],
                ),
                if (open) ...[
                  const SizedBox(height: 10),
                  Divider(
                    height: 1,
                    color: colorScheme.outline.withValues(alpha: 0.4),
                  ),
                  const SizedBox(height: 10),
                  _detail(
                    'What happened',
                    r.description ?? _actionLabel(r.action),
                    colorScheme,
                    textTheme,
                  ),
                  _detail(
                    'Section',
                    _tableLabel(r.table),
                    colorScheme,
                    textTheme,
                  ),
                  _detail(
                    'Action',
                    _actionLabel(r.action),
                    colorScheme,
                    textTheme,
                    hint: r.action,
                  ),
                  _detail(
                    'Status',
                    _statusLabel(r.status),
                    colorScheme,
                    textTheme,
                    valueColor: failed ? colorScheme.error : null,
                  ),
                  _detail(
                    'Done by',
                    _userName(r.userId),
                    colorScheme,
                    textTheme,
                    hint: r.userId == null ? null : _userEmails[r.userId],
                  ),
                  _detail(
                    'Time (IST)',
                    DateFormat('EEEE, d MMMM yyyy, hh:mm:ss a').format(ist),
                    colorScheme,
                    textTheme,
                  ),
                  _detail(
                    'Time (UTC)',
                    DateFormat('d MMM yyyy, HH:mm:ss').format(r.createdUtc),
                    colorScheme,
                    textTheme,
                  ),
                  _detail(
                    'Source',
                    _sourceLabel(r.source),
                    colorScheme,
                    textTheme,
                  ),
                  if (r.rowId != null)
                    _detail(
                      'Record ID',
                      r.rowId!,
                      colorScheme,
                      textTheme,
                      copy: true,
                    ),
                  _detail('Log ID', r.id, colorScheme, textTheme, copy: true),
                  if (r.error != null)
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(top: 6),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: colorScheme.error.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: SelectableText(
                        r.error!,
                        style: textTheme.bodySmall?.copyWith(
                          color: colorScheme.error,
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _pill(String text, Color color, ColorScheme colorScheme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }

  Widget _meta(
    IconData icon,
    String text,
    ColorScheme colorScheme,
    TextTheme textTheme,
  ) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: colorScheme.onSurfaceVariant),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            text,
            style: textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }

  Widget _detail(
    String label,
    String value,
    ColorScheme colorScheme,
    TextTheme textTheme, {
    String? hint,
    bool copy = false,
    Color? valueColor,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(
              label,
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(
                  value,
                  style: textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: valueColor,
                  ),
                ),
                if (hint != null && hint != value)
                  Text(
                    hint,
                    style: textTheme.labelSmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          if (copy)
            InkWell(
              onTap: () {
                Clipboard.setData(ClipboardData(text: value));
                ToastService.show('Copied');
              },
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: Icon(
                  Icons.copy_rounded,
                  size: 15,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Filter widgets
// ─────────────────────────────────────────────────────────────────────────────

class _FilterButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final int count;
  final bool active;
  final VoidCallback onTap;

  const _FilterButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.count = 0,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final on = active || count > 0;
    final color = on ? colorScheme.primary : colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Material(
        color: on
            ? colorScheme.primary.withValues(alpha: 0.10)
            : Colors.transparent,
        shape: StadiumBorder(
          side: BorderSide(
            color: on
                ? colorScheme.primary.withValues(alpha: 0.5)
                : colorScheme.outline,
          ),
        ),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 16, color: color),
                const SizedBox(width: 6),
                Text(
                  count > 0 ? '$label · $count' : label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                ),
                const SizedBox(width: 2),
                Icon(Icons.arrow_drop_down_rounded, size: 18, color: color),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MultiSelectDialog extends StatefulWidget {
  final String title;
  final List<(String, String)> options; // (value, label)
  final Set<String> selected;

  const _MultiSelectDialog({
    required this.title,
    required this.options,
    required this.selected,
  });

  @override
  State<_MultiSelectDialog> createState() => _MultiSelectDialogState();
}

class _MultiSelectDialogState extends State<_MultiSelectDialog> {
  late final Set<String> _sel = {...widget.selected};
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final shown = widget.options
        .where((o) => o.$2.toLowerCase().contains(_q.toLowerCase()))
        .toList();
    return AlertDialog(
      title: Text(widget.title),
      contentPadding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
      content: SizedBox(
        width: 360,
        height: 420,
        child: Column(
          children: [
            if (widget.options.length > 8)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: TextField(
                  onChanged: (v) => setState(() => _q = v),
                  decoration: InputDecoration(
                    hintText: 'Search',
                    isDense: true,
                    prefixIcon: const Icon(Icons.search_rounded, size: 18),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ),
            Expanded(
              child: widget.options.isEmpty
                  ? Center(
                      child: Text(
                        'Nothing to filter by yet.',
                        style: TextStyle(color: colorScheme.onSurfaceVariant),
                      ),
                    )
                  : ListView(
                      children: [
                        for (final o in shown)
                          CheckboxListTile(
                            dense: true,
                            value: _sel.contains(o.$1),
                            title: Text(o.$2),
                            controlAffinity: ListTileControlAffinity.leading,
                            onChanged: (v) => setState(() {
                              v == true ? _sel.add(o.$1) : _sel.remove(o.$1);
                            }),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => setState(_sel.clear),
          child: const Text('Clear'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _sel),
          child: const Text('Apply'),
        ),
      ],
    );
  }
}

class _DateChoice {
  final String preset;
  final DateTime from;
  final DateTime to;
  const _DateChoice(this.preset, this.from, this.to);
}

class _DateDialog extends StatelessWidget {
  final _Filters current;
  final DateTime today;
  final DateTime minDate;
  final int windowDays;
  final bool planHasLimit;

  const _DateDialog({
    required this.current,
    required this.today,
    required this.minDate,
    required this.windowDays,
    required this.planHasLimit,
  });

  Future<void> _custom(BuildContext context) async {
    var start = current.from.isBefore(minDate) ? minDate : current.from;
    var end = current.to.isAfter(today) ? today : current.to;
    if (end.isBefore(start)) end = start;
    final picked = await showDateRangePicker(
      context: context,
      firstDate: minDate,
      lastDate: today,
      initialDateRange: DateTimeRange(start: start, end: end),
      helpText: planHasLimit
          ? 'Logs from the last $windowDays days are available'
          : 'Select dates',
    );
    if (picked == null || !context.mounted) return;
    Navigator.pop(
      context,
      _DateChoice(
        'custom',
        DateTime(picked.start.year, picked.start.month, picked.start.day),
        DateTime(picked.end.year, picked.end.month, picked.end.day),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final fmt = DateFormat('d MMM yyyy');

    Widget option({
      required String id,
      required String label,
      String? subtitle,
      bool locked = false,
      VoidCallback? onTap,
    }) {
      final selected = current.preset == id;
      return ListTile(
        dense: true,
        enabled: !locked,
        leading: Icon(
          locked
              ? Icons.lock_outline_rounded
              : selected
              ? Icons.radio_button_checked_rounded
              : Icons.radio_button_unchecked_rounded,
          size: 20,
          color: selected ? colorScheme.primary : null,
        ),
        title: Text(label),
        subtitle: subtitle == null ? null : Text(subtitle),
        onTap: locked
            ? null
            : onTap ??
                  () {
                    Navigator.pop(context, _DateChoice(id, today, today));
                  },
      );
    }

    return AlertDialog(
      title: const Text('Date range'),
      contentPadding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
      content: SizedBox(
        width: 340,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final p in _presets)
                option(
                  id: p.$1,
                  label: p.$2,
                  // "Today" and "Yesterday" always fit; longer ranges are
                  // locked when the plan keeps fewer days.
                  locked: p.$3 > windowDays,
                  subtitle: p.$3 > windowDays
                      ? 'Not on your plan (keeps $windowDays days)'
                      : null,
                ),
              option(
                id: 'all',
                label: planHasLimit ? 'Full plan history' : 'All time',
                subtitle: planHasLimit ? 'From ${fmt.format(minDate)}' : null,
              ),
              option(
                id: 'custom',
                label: 'Custom range…',
                subtitle: current.preset == 'custom'
                    ? '${fmt.format(current.from)} – ${fmt.format(current.to)}'
                    : planHasLimit
                    ? 'Pick any dates in the last $windowDays days'
                    : null,
                onTap: () => _custom(context),
              ),
              if (planHasLimit)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Text(
                    'Upgrade your plan to look further back.',
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
