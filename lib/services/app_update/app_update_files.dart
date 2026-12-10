import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'release_version.dart';

/// An update that is downloaded, verified and waiting for the app to quit so
/// it can be swapped in. Persisted, so it survives the app closing: whichever
/// way the user leaves (Restart, quit, crash), the next launch is the new
/// version. Ported from Qodart (macOS only).
@immutable
class PendingUpdate {
  const PendingUpdate({
    required this.version,
    required this.link,
    required this.artifactPath,
    required this.targetPath,
    required this.readyAt,
    required this.token,
    this.attempts = 0,
  });

  final ReleaseVersion version;

  /// Where it was downloaded from.
  final String link;

  /// The staged `.app` bundle.
  final String artifactPath;

  /// What the swap replaces and the restart reopens: the running `.app`.
  final String targetPath;
  final DateTime readyAt;

  /// Names this staging. A helper only acts when the token it was started with
  /// is still the current one, so a helper left over from a superseded staging
  /// can never apply the wrong files.
  final String token;

  /// How many times a launch has handed this update to the helper. Bounded, so
  /// an update that cannot be applied never turns into a relaunch loop.
  final int attempts;

  /// Matches `ReleaseDownload.key` of the build this was made from.
  String get key => '${version.canonical}|$link';

  PendingUpdate withAttempts(int attempts) => PendingUpdate(
    version: version,
    link: link,
    artifactPath: artifactPath,
    targetPath: targetPath,
    readyAt: readyAt,
    token: token,
    attempts: attempts,
  );

  Map<String, Object?> toJson() => {
    'version': version.canonical,
    'link': link,
    'artifactPath': artifactPath,
    'targetPath': targetPath,
    'readyAt': readyAt.toUtc().toIso8601String(),
    'token': token,
    'attempts': attempts,
  };

  /// Null when [json] is not a complete record (a hand-edited or older file).
  static PendingUpdate? fromJson(Object? json) {
    if (json is! Map) return null;
    final version = ReleaseVersion.tryParse(json['version']?.toString());
    final link = json['link'];
    final artifact = json['artifactPath'];
    final target = json['targetPath'];
    final token = json['token'];
    final readyAt = DateTime.tryParse('${json['readyAt']}');
    if (version == null ||
        link is! String ||
        artifact is! String ||
        target is! String ||
        token is! String ||
        token.isEmpty ||
        readyAt == null) {
      return null;
    }
    return PendingUpdate(
      version: version,
      link: link,
      artifactPath: artifact,
      targetPath: target,
      readyAt: readyAt,
      token: token,
      attempts: json['attempts'] is int ? json['attempts'] as int : 0,
    );
  }
}

/// The updater's folder and the files in it:
/// `~/Library/Application Support/avdok/updates` on macOS.
class AppUpdatePaths {
  const AppUpdatePaths(this.root);

  factory AppUpdatePaths.forCurrentUser() {
    // Never on web (no file system); [AppUpdateService] only asks on macOS.
    String? home;
    try {
      home = Platform.environment['HOME'];
    } catch (_) {}
    final base = home == null || home.isEmpty
        ? Directory.systemTemp.path
        : '$home/Library/Application Support';
    return AppUpdatePaths(Directory('$base/avdok/updates'));
  }

  final Directory root;

  File _file(String name) => File('${root.path}/$name');
  Directory _dir(String name) => Directory('${root.path}/$name');

  /// What the updater has decided (see [UpdateStore]).
  File get stateFile => _file('state.json');

  /// Exists when the helper should reopen the app once it has swapped the
  /// update in: written by Restart, and by a launch that applies an update.
  File get relaunchFlag => _file('relaunch.flag');

  /// Holds the token of the staging the helper may apply.
  File get helperToken => _file('helper.token');

  /// The helper's verdict on its last run: `ok|token`, `skipped|token` or
  /// `failed|token|reason`.
  File get applyResult => _file('apply_result.txt');
  File get applyLog => _file('apply.log');

  /// What the updater itself did and why, for anyone asking "why didn't it
  /// update?".
  File get logFile => _file('update.log');

  /// The helper's lock, so two helpers never swap at once.
  Directory get applyLock => _dir('apply.lock');

  File get macScript => _file('apply_update.sh');

  /// Downloads in progress, one folder per build.
  Directory get downloads => _dir('downloads');

  /// Prepared updates ready for the swap, one folder per staging.
  Directory get staged => _dir('staged');
}

/// Reads and writes the pending update as `state.json`.
class UpdateStore {
  UpdateStore(this.paths);

  final AppUpdatePaths paths;

  /// The saved pending update; null when there is none or it cannot be read.
  PendingUpdate? load() {
    try {
      final file = paths.stateFile;
      if (!file.existsSync()) return null;
      final decoded = jsonDecode(file.readAsStringSync());
      return decoded is Map ? PendingUpdate.fromJson(decoded['pending']) : null;
    } catch (_) {
      return null;
    }
  }

  /// Saves [pending] atomically, so a reader mid-write never sees half a file.
  void save(PendingUpdate? pending) {
    final file = paths.stateFile;
    final temp = File('${file.path}.tmp');
    try {
      file.parent.createSync(recursive: true);
      temp.writeAsStringSync(
        jsonEncode({'pending': pending?.toJson()}),
        flush: true,
      );
      temp.renameSync(file.path);
    } catch (error) {
      debugPrint('Could not save the update state: $error');
      try {
        temp.deleteSync();
      } catch (_) {}
    }
  }
}
