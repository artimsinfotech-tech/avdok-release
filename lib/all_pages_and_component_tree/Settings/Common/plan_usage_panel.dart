import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:avdok/models/user_model.dart';
import 'package:avdok/services/globals.dart';
import 'package:avdok/services/subscription_guard.dart';

/// "USAGE" section under the plan card in Settings -> Subscription (desktop
/// and phone): how much of each plan limit the firm has used. Admins only;
/// renders nothing for anyone else.
///
/// Numbers come from `public.firm_usage()`, counted on the server with the
/// same rules as the limit checks, so they include every device's data. The
/// database keeps no stored copy of them (storage is kept current by triggers),
/// so every read is current; this panel re-reads whenever one of the firm's
/// tables changes (realtime), every 60 seconds as a safety net, and when the
/// app returns to the foreground.
class PlanUsagePanel extends StatelessWidget {
  const PlanUsagePanel({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<UserModel?>(
      valueListenable: Globals.userDetailsListenable,
      builder: (context, user, _) {
        final isAdmin = user?.admin == true || user?.adminAdvocate == true;
        if (!isAdmin) return const SizedBox.shrink();
        return const _UsageBody();
      },
    );
  }
}

class _UsageBody extends StatefulWidget {
  const _UsageBody();

  @override
  State<_UsageBody> createState() => _UsageBodyState();
}

class _UsageBodyState extends State<_UsageBody> with WidgetsBindingObserver {
  /// Tables whose changes move a usage number, filtered to this firm.
  /// `firms` carries used_storage, `email_send_log` the email count.
  static const _watched = [
    'cases',
    'invoice',
    'expenses',
    'users',
    'file_manager',
    'email_send_log',
  ];

  Map<String, dynamic>? _usage;
  bool _loading = true;
  bool _failed = false;
  RealtimeChannel? _channel;
  Timer? _debounce;
  Timer? _poll;
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _subscribe();
    _poll = Timer.periodic(
      const Duration(seconds: 60),
      (_) => _load(silent: true),
    );
    // A plan change (upgrade, trial picked) changes every limit.
    Globals.subscriptionDetailsListenable.addListener(_onPlanChanged);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    Globals.subscriptionDetailsListenable.removeListener(_onPlanChanged);
    _debounce?.cancel();
    _poll?.cancel();
    final channel = _channel;
    if (channel != null) Supabase.instance.client.removeChannel(channel);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load(silent: true);
  }

  void _onPlanChanged() => _load(silent: true);

  /// Re-reads shortly after a change; a burst (an import adding hundreds of
  /// cases) becomes one read.
  void _scheduleRefresh() {
    _debounce?.cancel();
    _debounce = Timer(
      const Duration(milliseconds: 700),
      () => _load(silent: true),
    );
  }

  void _subscribe() {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;
    var channel = Supabase.instance.client.channel('plan_usage_$firmId');
    for (final table in _watched) {
      channel = channel.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: table,
        filter: PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: 'firm_id',
          value: firmId,
        ),
        callback: (_) => _scheduleRefresh(),
      );
    }
    channel = channel.onPostgresChanges(
      event: PostgresChangeEvent.update,
      schema: 'public',
      table: 'firms',
      filter: PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'id',
        value: firmId,
      ),
      callback: (_) => _scheduleRefresh(),
    );
    _channel = channel.subscribe();
  }

  /// [silent] keeps what is on screen (no spinner) while re-reading.
  Future<void> _load({bool silent = false}) async {
    if (!mounted) return;
    final id = ++_requestId;
    if (!silent) {
      setState(() {
        _loading = true;
        _failed = false;
      });
    }
    try {
      final data = await Supabase.instance.client.rpc('firm_usage');
      // A newer read has started: its answer is the fresher one.
      if (!mounted || id != _requestId) return;
      setState(() {
        _usage = data is Map ? Map<String, dynamic>.from(data) : null;
        _loading = false;
        _failed = _usage == null;
      });
    } catch (_) {
      if (!mounted || id != _requestId) return;
      // A failed background read keeps the last numbers rather than an error.
      if (silent && _usage != null) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 12, left: 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'USAGE',
                  style: textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.2,
                    color: colorScheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
              ),
              SizedBox(
                height: 24,
                child: TextButton.icon(
                  onPressed: _loading ? null : _load,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: const Icon(Icons.refresh_rounded, size: 14),
                  label: const Text('Refresh'),
                ),
              ),
            ],
          ),
        ),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: colorScheme.onSurface.withValues(alpha: 0.08),
            ),
          ),
          child: _content(colorScheme, textTheme),
        ),
        const SizedBox(height: 32),
      ],
    );
  }

  Widget _content(ColorScheme colorScheme, TextTheme textTheme) {
    if (_loading && _usage == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    if (_failed || _usage == null) {
      return Row(
        children: [
          Icon(Icons.cloud_off_rounded, size: 18, color: colorScheme.error),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              "Couldn't load usage. Check your connection and tap Refresh.",
              style: textTheme.bodySmall?.copyWith(color: colorScheme.error),
            ),
          ),
        ],
      );
    }

    final u = _usage!;
    final dateFmt = DateFormat('d MMM yyyy');
    String? fy;
    final fyStart = DateTime.tryParse('${u['fy_start'] ?? ''}');
    final fyEnd = DateTime.tryParse('${u['fy_end'] ?? ''}');
    if (fyStart != null && fyEnd != null) {
      fy =
          'This financial year (${dateFmt.format(fyStart)} – ${dateFmt.format(fyEnd)})';
    }
    final resets = DateTime.tryParse('${u['emails_reset_at'] ?? ''}');
    final emailNote = resets != null
        ? 'This month · resets on ${dateFmt.format(resets.toLocal())} · only emails to people outside your firm count'
        : 'This month · only emails to people outside your firm count';

    final rows = <Widget>[
      _row(
        colorScheme,
        textTheme,
        Icons.people_outline_rounded,
        'Active employees',
        u['employees'],
      ),
      _row(colorScheme, textTheme, Icons.gavel_rounded, 'Cases', u['cases']),
      _row(
        colorScheme,
        textTheme,
        Icons.receipt_long_rounded,
        'Invoices',
        u['invoices'],
        note: fy,
      ),
      _row(
        colorScheme,
        textTheme,
        Icons.money_off_csred_outlined,
        'Expenses',
        u['expenses'],
        note: fy,
      ),
      _row(
        colorScheme,
        textTheme,
        Icons.cloud_outlined,
        'Storage',
        u['storage'],
        bytes: true,
      ),
      _row(
        colorScheme,
        textTheme,
        Icons.mail_outline_rounded,
        'Emails',
        u['emails'],
        note: emailNote,
      ),
    ];
    return Column(
      children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) const SizedBox(height: 16),
          rows[i],
        ],
      ],
    );
  }

  Widget _row(
    ColorScheme colorScheme,
    TextTheme textTheme,
    IconData icon,
    String label,
    Object? metric, {
    String? note,
    bool bytes = false,
  }) {
    final m = metric is Map ? metric : const {};
    final used = (m['used'] as num?) ?? 0;
    final limit = (m['limit'] as num?) ?? 0;
    final unlimited = limit <= 0;
    final ratio = unlimited ? 0.0 : (used / limit).clamp(0.0, 1.0).toDouble();
    final color = unlimited || ratio < 0.75
        ? Colors.green.shade600
        : (ratio < 1 ? Colors.orange.shade700 : colorScheme.error);

    String fmt(num v) => bytes
        ? SubscriptionGuard.formatBytes(v)
        : NumberFormat.decimalPattern('en_IN').format(v);
    final value = unlimited
        ? '${fmt(used)} used · Unlimited'
        : '${fmt(used)} / ${fmt(limit)}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 16, color: colorScheme.tertiary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                style: textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Text(
              value,
              style: textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: ratio >= 1 && !unlimited
                    ? colorScheme.error
                    : colorScheme.onSurface.withValues(alpha: 0.8),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: LinearProgressIndicator(
            value: unlimited ? 0 : ratio,
            minHeight: 6,
            color: color,
            backgroundColor: colorScheme.onSurface.withValues(alpha: 0.08),
          ),
        ),
        if (note != null || (!unlimited && ratio >= 1)) ...[
          const SizedBox(height: 4),
          Text(
            !unlimited && ratio >= 1
                ? 'Limit reached${note != null ? ' · $note' : ''}'
                : note!,
            style: textTheme.labelSmall?.copyWith(
              color: !unlimited && ratio >= 1
                  ? colorScheme.error
                  : colorScheme.onSurface.withValues(alpha: 0.5),
            ),
          ),
        ],
      ],
    );
  }
}
