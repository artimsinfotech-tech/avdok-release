import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'release_version.dart';

/// Avdok's row in the `projects` table. `downloads` and `changelog` rows are
/// filtered by it (the same tables are shared with the Artim's Infotech
/// Workspace, which writes them).
const kAvdokProjectId = '627ecc2d-ff64-4793-8961-8b4e37282adc';

/// Rows with this `status` are published. `draft` rows are only visible to the
/// developer admin (RLS) and are never offered as an update.
const kReleaseStatusLive = 'live';

/// The newest build published for one platform: a row of `downloads`.
class ReleaseDownload {
  const ReleaseDownload({
    required this.version,
    required this.link,
    required this.platform,
    this.updatedAt,
  });

  final ReleaseVersion version;
  final Uri link;

  /// `macOS` or `Windows`.
  final String platform;
  final DateTime? updatedAt;

  /// Identifies this exact build: editing a row's link without bumping its
  /// version is a different download.
  String get key => '${version.canonical}|$link';
}

/// One entry of the `changelog` table.
class ChangelogEntry {
  const ChangelogEntry({
    required this.id,
    required this.version,
    required this.heading,
    required this.subHeading,
    required this.changes,
    required this.createdAt,
  });

  final String id;
  final String version;
  final String heading;
  final String subHeading;
  final List<ChangelogChange> changes;
  final DateTime? createdAt;

  factory ChangelogEntry.fromRow(Map<String, dynamic> row) {
    final raw = row['change_list'];
    final changes = <ChangelogChange>[];
    if (raw is List) {
      for (final item in raw) {
        if (item is! Map) continue;
        final type = item['type']?.toString() ?? '';
        final text = item['text']?.toString() ?? '';
        if (text.trim().isEmpty) continue;
        if (!const ['new', 'improved', 'fixed'].contains(type)) continue;
        changes.add(ChangelogChange(type: type, text: text.trim()));
      }
    }
    return ChangelogEntry(
      id: row['id']?.toString() ?? '',
      // Version only: a leading `v` and any `+build` suffix are not shown.
      version: (row['version']?.toString() ?? '')
          .trim()
          .replaceFirst(RegExp('^[vV]'), '')
          .replaceFirst(RegExp(r'\+.*$'), ''),
      heading: (row['heading']?.toString() ?? '').trim().isEmpty
          ? 'Release update'
          : row['heading'].toString().trim(),
      subHeading: row['sub_heading']?.toString().trim() ?? '',
      changes: changes,
      createdAt: DateTime.tryParse(row['created_at']?.toString() ?? ''),
    );
  }
}

/// A single change. [text] is `Title` or `Title\nDescription` (the format the
/// workspace saves).
class ChangelogChange {
  const ChangelogChange({required this.type, required this.text});

  /// `new`, `improved` or `fixed`.
  final String type;
  final String text;

  String get title => text.split('\n').first.trim();
  String get description {
    final at = text.indexOf('\n');
    return at < 0 ? '' : text.substring(at + 1).trim();
  }
}

/// Reads the release tables of the Avdok Supabase project. Works signed in or
/// signed out (published rows are readable by everyone).
class ReleaseFeed {
  ReleaseFeed({SupabaseClient? client}) : _clientOverride = client;

  final SupabaseClient? _clientOverride;
  SupabaseClient get _client => _clientOverride ?? Supabase.instance.client;

  static const _windowsColumn = 'windows_download_link';
  static const _macosColumn = 'macos_download_link';

  /// The `downloads` column holding the link for [platform] (`macos`,
  /// `windows`), or null for a platform that has no installer.
  static String? downloadLinkColumn(String platform) =>
      switch (platform.trim().toLowerCase()) {
        'macos' => _macosColumn,
        'windows' => _windowsColumn,
        _ => null,
      };

  /// The highest live version that has a usable link for [platform], or null.
  ///
  /// A row with no parsable version, or whose link is blank / not http(s)
  /// (Windows also accepts `ms-windows-store://`), is skipped rather than
  /// failing the lookup. On a version tie the most recently updated row wins.
  Future<ReleaseDownload?> fetchLatestDownload(String platform) async {
    final column = downloadLinkColumn(platform);
    if (column == null) return null;
    final rows = await _client
        .from('downloads')
        .select('version,$column,updated_at')
        .eq('project_id', kAvdokProjectId)
        .eq('status', kReleaseStatusLive)
        .not('version', 'is', null)
        .not(column, 'is', null)
        .order('updated_at', ascending: false, nullsFirst: false)
        .limit(50)
        .timeout(const Duration(seconds: 15));

    ReleaseDownload? best;
    for (final row in rows) {
      final version = ReleaseVersion.tryParse(row['version']?.toString());
      final link = _parseLink(row[column], storeLink: column == _windowsColumn);
      if (version == null || link == null) continue;
      if (best != null && version.compareTo(best.version) <= 0) continue;
      best = ReleaseDownload(
        version: version,
        link: link,
        platform: column == _windowsColumn ? 'Windows' : 'macOS',
        updatedAt: DateTime.tryParse(row['updated_at']?.toString() ?? ''),
      );
    }
    return best;
  }

  /// The highest live version published at all (any platform). Used on web,
  /// where there is no installer link, only for display.
  Future<ReleaseVersion?> fetchLatestVersion() async {
    final rows = await _client
        .from('downloads')
        .select('version')
        .eq('project_id', kAvdokProjectId)
        .eq('status', kReleaseStatusLive)
        .not('version', 'is', null)
        .limit(50)
        .timeout(const Duration(seconds: 15));
    ReleaseVersion? best;
    for (final row in rows) {
      final v = ReleaseVersion.tryParse(row['version']?.toString());
      if (v != null && (best == null || v.isNewerThan(best))) best = v;
    }
    return best;
  }

  /// Published changelog entries, newest first.
  Future<List<ChangelogEntry>> fetchChangelog({
    int offset = 0,
    int limit = 10,
  }) async {
    final rows = await _client
        .from('changelog')
        .select('id,version,heading,sub_heading,change_list,created_at')
        .eq('project_id', kAvdokProjectId)
        .eq('status', kReleaseStatusLive)
        .order('created_at', ascending: false)
        .order('id', ascending: false)
        .range(offset, offset + limit - 1)
        .timeout(const Duration(seconds: 15));
    return [for (final row in rows) ChangelogEntry.fromRow(row)];
  }

  static Uri? _parseLink(Object? raw, {bool storeLink = false}) {
    if (raw is! String) return null;
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || !uri.hasAuthority || uri.host.isEmpty) return null;
    final ok =
        uri.scheme == 'https' ||
        uri.scheme == 'http' ||
        (storeLink && uri.scheme == 'ms-windows-store');
    return ok ? uri : null;
  }

  /// Ticks whenever a `downloads` or `changelog` row changes (a release
  /// published, a link fixed, a row withdrawn) and once on every
  /// (re)subscribe, so changes missed while offline are caught up. The tick
  /// carries no data: listeners re-read, which keeps deletes (whose old row
  /// carries only the id) correct.
  Stream<void> watchReleases() {
    late final StreamController<void> controller;
    RealtimeChannel? channel;

    void tick() {
      if (!controller.isClosed) controller.add(null);
    }

    void onChange(PostgresChangePayload payload) {
      final project =
          payload.newRecord['project_id'] ?? payload.oldRecord['project_id'];
      if (project != null && project != kAvdokProjectId) return;
      tick();
    }

    controller = StreamController<void>.broadcast(
      onListen: () {
        try {
          channel = _client
              .channel('avdok-release-feed')
              .onPostgresChanges(
                event: PostgresChangeEvent.all,
                schema: 'public',
                table: 'downloads',
                callback: onChange,
              )
              .onPostgresChanges(
                event: PostgresChangeEvent.all,
                schema: 'public',
                table: 'changelog',
                callback: onChange,
              )
              .subscribe((status, error) {
                if (status == RealtimeSubscribeStatus.subscribed) tick();
                if (error != null) {
                  debugPrint('Release feed realtime: $status $error');
                }
              });
        } catch (e) {
          debugPrint('Release feed realtime unavailable: $e');
        }
      },
      onCancel: () async {
        final c = channel;
        channel = null;
        if (c != null) {
          try {
            await _client.removeChannel(c);
          } catch (_) {}
        }
      },
    );
    return controller.stream;
  }
}
