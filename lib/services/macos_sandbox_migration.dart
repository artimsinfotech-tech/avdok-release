import 'dart:io';

import 'package:flutter/foundation.dart';

/// One-time move of the user's saved preferences (the login session, the PIN
/// and window settings, sync checkpoints) from the old macOS sandbox container
/// to where the app, no longer sandboxed, reads them.
///
/// Until the in-app updater, Avdok on macOS ran sandboxed, so its
/// `UserDefaults` lived in
/// `~/Library/Containers/<bundle id>/Data/Library/Preferences/<id>.plist`.
/// Without the sandbox the same domain is `~/Library/Preferences/<id>.plist`
/// and would start empty: everyone would be signed out. This imports the old
/// file into the new domain once, before anything reads a preference. The
/// local database is moved separately (see `nativeDatabasePath`).
///
/// Best effort: any failure leaves the app starting normally (signed out).
class MacosSandboxMigration {
  MacosSandboxMigration._();

  static const _bundleId = 'com.avdok.artimsinfotech';

  static Future<void> run() async {
    if (kIsWeb || !Platform.isMacOS) return;
    try {
      final home = Platform.environment['HOME'];
      // Still sandboxed (an older build): nothing moved, nothing to do.
      if (home == null ||
          home.isEmpty ||
          home.contains('/Library/Containers/')) {
        return;
      }
      final marker = File(
        '$home/Library/Application Support/avdok/sandbox_migrated',
      );
      if (marker.existsSync()) return;

      final old = File(
        '$home/Library/Containers/$_bundleId/Data/Library/Preferences/$_bundleId.plist',
      );
      if (old.existsSync()) {
        // Keep what the new domain already holds (a copy opened before the
        // update, say): only an empty domain is filled.
        final current = await Process.run('/usr/bin/defaults', [
          'read',
          _bundleId,
        ]);
        final hasPrefs =
            current.exitCode == 0 && '${current.stdout}'.contains('flutter.');
        if (!hasPrefs) {
          final result = await Process.run('/usr/bin/defaults', [
            'import',
            _bundleId,
            old.path,
          ]);
          debugPrint(
            'Sandbox migration: imported preferences (exit ${result.exitCode})',
          );
        }
      }
      marker.parent.createSync(recursive: true);
      marker.writeAsStringSync(DateTime.now().toIso8601String());
    } catch (e) {
      debugPrint('Sandbox migration skipped: $e');
    }
  }
}
