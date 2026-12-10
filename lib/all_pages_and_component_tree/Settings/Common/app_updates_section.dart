import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../services/app_update/app_update_service.dart';
import '../../../services/app_update/release_feed.dart';

/// Settings → App Info: "App updates" (running / latest version, check for
/// updates, the platform's update action) and "What's new" (the published
/// changelog). Styled like the other settings groups.
class AppUpdatesSection extends StatefulWidget {
  const AppUpdatesSection({super.key});

  @override
  State<AppUpdatesSection> createState() => _AppUpdatesSectionState();
}

class _AppUpdatesSectionState extends State<AppUpdatesSection> {
  final _service = AppUpdateService.instance;

  /// Changelog rows fetched from Supabase per request.
  static const _pageSize = 10;

  /// Start the next page when this close (px) to the bottom of the tab.
  static const _loadMoreExtent = 240.0;

  final List<ChangelogEntry> _entries = [];

  /// The one expanded release (null: all collapsed). Opening another closes it.
  String? _openId;
  bool _loading = true;
  bool _hasMore = false;
  String? _error;
  int _seq = 0;
  ScrollPosition? _scroll;

  @override
  void initState() {
    super.initState();
    _service.changelogRevision.addListener(_reloadChangelog);
    _loadChangelog(reset: true);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Lazy loading: follow the tab's own scroll view.
    final position = Scrollable.maybeOf(context)?.position;
    if (position == _scroll) return;
    _scroll?.removeListener(_onScroll);
    _scroll = position?..addListener(_onScroll);
  }

  void _onScroll() {
    final position = _scroll;
    if (position == null || !_hasMore || _loading || _error != null) return;
    if (position.extentAfter < _loadMoreExtent) _loadChangelog(reset: false);
  }

  @override
  void dispose() {
    _scroll?.removeListener(_onScroll);
    _service.changelogRevision.removeListener(_reloadChangelog);
    super.dispose();
  }

  void _reloadChangelog() => _loadChangelog(reset: true);

  Future<void> _loadChangelog({required bool reset}) async {
    final seq = ++_seq;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await _service.fetchChangelog(
        offset: reset ? 0 : _entries.length,
        limit: _pageSize,
      );
      if (!mounted || seq != _seq) return;
      setState(() {
        if (reset) {
          _entries
            ..clear()
            ..addAll(page);
        } else {
          _entries.addAll(page);
        }
        _hasMore = page.length == _pageSize;
        _loading = false;
      });
      // Collapsed rows are short: a tall window may still show the end of the
      // list with no scroll to trigger the next page.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _onScroll();
      });
    } catch (e) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _loading = false;
        _error = 'Could not load the changelog.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (AppUpdateService.isSupported) ...[
          _sectionHeader(context, 'APP UPDATES'),
          _group(context, child: _updateTile(context)),
          const SizedBox(height: 32),
        ],
        _sectionHeader(context, "WHAT'S NEW"),
        _group(context, child: _changelog(context)),
        const SizedBox(height: 32),
      ],
    );
  }

  // ── App updates ──────────────────────────────────────────────────────

  Widget _updateTile(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return AnimatedBuilder(
      animation: Listenable.merge([_service.status, _service.lastChecked]),
      builder: (context, _) {
        final status = _service.status.value;
        final checking = status.phase == AppUpdatePhase.checking;
        final downloading = status.phase == AppUpdatePhase.downloading;
        final busy = status.busy;
        final hasUpdate = status.hasUpdate;
        final running = _service.runningLabel;

        final String line;
        Color? lineColor;
        switch (status.phase) {
          case AppUpdatePhase.checking:
            line = 'Checking for updates…';
          case AppUpdatePhase.upToDate:
            line = "You're on the latest version${_checkedAgo()}";
          case AppUpdatePhase.available:
            line = kIsWeb
                ? 'Version ${status.latest?.name} is live. Refresh to load it.'
                : 'Version ${status.latest?.name} is available.';
            lineColor = colorScheme.primary;
          case AppUpdatePhase.downloading:
            final p = status.progress;
            line = p == null
                ? 'Downloading version ${status.latest?.name}…'
                : 'Downloading version ${status.latest?.name}… ${(p * 100).round()}%';
            lineColor = colorScheme.primary;
          case AppUpdatePhase.installing:
            line = 'Installing version ${status.latest?.name}…';
            lineColor = colorScheme.primary;
          case AppUpdatePhase.ready:
            line =
                'Version ${status.latest?.name} is ready. Restart to finish updating.';
            lineColor = colorScheme.primary;
          case AppUpdatePhase.restarting:
            line = 'Restarting Avdok…';
            lineColor = colorScheme.primary;
          case AppUpdatePhase.downloaded:
            line =
                status.message ??
                'Installer opened. Quit Avdok and drag the new version into Applications.';
            lineColor = colorScheme.primary;
          case AppUpdatePhase.error:
            line = status.message ?? 'Something went wrong.';
            lineColor = colorScheme.error;
          case AppUpdatePhase.idle:
            line = 'Looks for new versions automatically.';
        }

        return Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: hasUpdate
                          ? colorScheme.primary.withValues(alpha: 0.12)
                          : colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      hasUpdate
                          ? Icons.system_update_alt_rounded
                          : Icons.verified_rounded,
                      size: 20,
                      color: hasUpdate
                          ? colorScheme.primary
                          : colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          running.isEmpty ? 'Avdok' : 'Avdok $running',
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          line,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color:
                                lineColor ??
                                colorScheme.onSurface.withValues(alpha: 0.6),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        style: _clickable,
                        onPressed: checking || busy
                            ? null
                            : () => _service.checkNow(manual: true),
                        icon: checking
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.refresh_rounded, size: 18),
                        label: const Text('Check for updates'),
                      ),
                      if (hasUpdate)
                        FilledButton.icon(
                          style: _clickable,
                          onPressed: busy ? null : _service.applyUpdate,
                          icon: Icon(
                            kIsWeb
                                ? Icons.refresh_rounded
                                : defaultTargetPlatform ==
                                      TargetPlatform.windows
                                ? Icons.storefront_rounded
                                : status.phase == AppUpdatePhase.ready
                                ? Icons.restart_alt_rounded
                                : Icons.download_rounded,
                            size: 18,
                          ),
                          label: Text(_service.actionLabel),
                        ),
                    ],
                  ),
                ],
              ),
              if (downloading || status.phase == AppUpdatePhase.installing) ...[
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: downloading ? status.progress : null,
                    minHeight: 5,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  /// Buttons here show the pointing hand while they can be pressed.
  static final ButtonStyle _clickable = ButtonStyle(
    mouseCursor: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.disabled)
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
    ),
  );

  String _checkedAgo() {
    final at = _service.lastChecked.value;
    if (at == null) return '.';
    final diff = DateTime.now().difference(at);
    if (diff.inMinutes < 1) return ' · checked just now';
    if (diff.inMinutes < 60) return ' · checked ${diff.inMinutes} min ago';
    return ' · checked at ${DateFormat('h:mm a').format(at)}';
  }

  // ── What's new ───────────────────────────────────────────────────────

  Widget _changelog(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final muted = colorScheme.onSurface.withValues(alpha: 0.6);

    if (_entries.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(20),
        child: Center(
          child: _loading
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _error ?? 'No release notes yet.',
                      style: theme.textTheme.bodySmall?.copyWith(color: muted),
                    ),
                    if (_error != null)
                      TextButton(
                        onPressed: () => _loadChangelog(reset: true),
                        child: const Text('Try again'),
                      ),
                  ],
                ),
        ),
      );
    }

    final children = <Widget>[];
    for (var i = 0; i < _entries.length; i++) {
      if (i > 0) {
        children.add(
          Divider(height: 1, color: colorScheme.outline.withValues(alpha: 0.2)),
        );
      }
      children.add(_entryTile(context, _entries[i]));
    }
    if (_hasMore || _error != null) {
      children.add(
        Divider(height: 1, color: colorScheme.outline.withValues(alpha: 0.2)),
      );
      children.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Center(
            child: TextButton(
              onPressed: _loading ? null : () => _loadChangelog(reset: false),
              child: Text(
                _loading
                    ? 'Loading…'
                    : _error != null
                    ? 'Try again'
                    : 'Load older releases',
              ),
            ),
          ),
        ),
      );
    }
    return Column(children: children);
  }

  Widget _entryTile(BuildContext context, ChangelogEntry entry) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final muted = colorScheme.onSurface.withValues(alpha: 0.6);
    final isOpen = _openId == entry.id;
    final date = entry.createdAt == null
        ? ''
        : DateFormat('d MMM yyyy').format(entry.createdAt!.toLocal());

    return Material(
      color: Colors.transparent,
      child: InkWell(
        mouseCursor: SystemMouseCursors.click,
        onTap: entry.changes.isEmpty
            ? null
            : () => setState(() => _openId = isOpen ? null : entry.id),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (entry.version.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: colorScheme.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        'v${entry.version}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colorScheme.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      entry.heading,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Text(
                    date,
                    style: theme.textTheme.bodySmall?.copyWith(color: muted),
                  ),
                  if (entry.changes.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Icon(
                      isOpen
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      size: 20,
                      color: muted,
                    ),
                  ],
                ],
              ),
              if (entry.subHeading.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  entry.subHeading,
                  style: theme.textTheme.bodySmall?.copyWith(color: muted),
                ),
              ],
              if (isOpen && entry.changes.isNotEmpty) ...[
                const SizedBox(height: 12),
                for (final change in entry.changes)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _changeTag(context, change.type),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                change.title,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (change.description.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(
                                    change.description,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: muted,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _changeTag(BuildContext context, String type) {
    final (label, color) = switch (type) {
      'new' => ('New', const Color(0xFF2E7D32)),
      'improved' => ('Improved', const Color(0xFF1565C0)),
      _ => ('Fixed', const Color(0xFFEF6C00)),
    };
    return Container(
      width: 72,
      padding: const EdgeInsets.symmetric(vertical: 3),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  // ── Shared look (matches settings_web.dart) ─────────────────────────

  Widget _sectionHeader(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12, left: 4),
      child: Text(
        title,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          fontWeight: FontWeight.bold,
          letterSpacing: 1.2,
          color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6),
        ),
      ),
    );
  }

  Widget _group(BuildContext context, {required Widget child}) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: colorScheme.outline.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: colorScheme.outline, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}
