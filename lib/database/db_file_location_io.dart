import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

const String _fileName = 'advok.sqlite';

/// Files SQLite keeps beside the database; they belong to it and move with it.
const List<String> _sidecars = <String>['-wal', '-shm', '-journal'];

/// The local database file for this device.
///
/// Android, iOS and Linux keep drift's default (the documents directory), so
/// nothing moves for them.
///
/// On Windows the documents directory is `C:\Users\<name>\Documents`, which
/// breaks SQLite on many machines: OneDrive (Known Folder Move) syncs and locks
/// the file mid-write, Windows Security's Controlled Folder Access refuses
/// writes from apps it does not know, and the file outlives an uninstall, so an
/// old build's database is picked up again. Any of these left the database
/// unopenable, and the first download failed at 0 B on every Redownload. So
/// Windows keeps it in the per-user app data folder instead, takes over an
/// existing file from Documents once, and starts a fresh file when the one it
/// finds cannot be used. The local database is a copy of the cloud data; a
/// fresh file is filled again by the full download.
///
/// macOS is no longer sandboxed (in-app updates), which would put the
/// documents directory at the user's own `~/Documents` (iCloud-synced, and
/// not the old sandbox container). It uses the app support folder, the same as
/// Windows, and takes over the file from the old sandbox container (or a
/// `~/Documents` copy) once.
Future<String> nativeDatabasePath() async {
  final Directory documents = await getApplicationDocumentsDirectory();
  final String legacyPath = p.join(documents.path, _fileName);
  if (!Platform.isWindows && !Platform.isMacOS) return legacyPath;

  final Directory support = await getApplicationSupportDirectory();
  await support.create(recursive: true);
  final String path = p.join(support.path, _fileName);

  if (Platform.isMacOS) {
    // The sandbox container's Documents folder, when this build is not
    // sandboxed (so `documents` above is ~/Documents).
    final String? home = Platform.environment['HOME'];
    if (home != null && !home.contains('/Library/Containers/')) {
      await _adoptLegacyFile(
        from: p.join(
          home,
          'Library',
          'Containers',
          'com.avdok.artimsinfotech',
          'Data',
          'Documents',
          _fileName,
        ),
        to: path,
      );
    }
  }
  await _adoptLegacyFile(from: legacyPath, to: path);
  await setAsideIfUnusable(path);
  debugPrint('LocalDatabase: using $path');
  return path;
}

/// Moves the database an earlier build left in Documents, once. When it cannot
/// be moved (locked by OneDrive, blocked folder) the app simply starts with a
/// new file, which the full download fills.
Future<void> _adoptLegacyFile({
  required String from,
  required String to,
}) async {
  if (await File(to).exists()) return;
  final File legacy = File(from);
  if (!await legacy.exists()) return;
  try {
    await _moveFile(legacy, to);
    for (final String suffix in _sidecars) {
      final File side = File('$from$suffix');
      if (await side.exists()) {
        try {
          await _moveFile(side, '$to$suffix');
        } catch (e) {
          debugPrint('LocalDatabase: could not move ${side.path}: $e');
        }
      }
    }
    debugPrint('LocalDatabase: moved database from $from to $to');
  } catch (e) {
    debugPrint('LocalDatabase: could not move $from, starting fresh: $e');
    try {
      final File partial = File(to);
      if (await partial.exists()) await partial.delete();
    } catch (_) {}
  }
}

Future<void> _moveFile(File source, String target) async {
  try {
    await source.rename(target);
  } on FileSystemException {
    // Rename fails across volumes (a redirected Documents folder): copy.
    await source.copy(target);
    try {
      await source.delete();
    } catch (_) {}
  }
}

/// Opens [path] directly and checks that it is a readable, intact database
/// that this process can write to. A file that fails (corrupt, "file is not a
/// database", locked, read-only) is renamed aside, so drift creates a new one
/// instead of failing on every query.
@visibleForTesting
Future<void> setAsideIfUnusable(String path) async {
  if (!await File(path).exists()) return;
  Object? problem;
  Database? db;
  try {
    db = sqlite3.open(path);
    final ResultSet check = db.select('PRAGMA quick_check(1)');
    final Object? result = check.isEmpty ? null : check.first.values.first;
    if (result != 'ok') {
      problem = 'integrity check reported: $result';
    } else {
      // Takes the write lock and gives it back: fails when the file is
      // read-only or another process holds it.
      db.execute('BEGIN IMMEDIATE');
      db.execute('ROLLBACK');
    }
  } catch (e) {
    problem = e;
  } finally {
    try {
      db?.dispose();
    } catch (_) {}
  }
  if (problem == null) return;

  debugPrint('LocalDatabase: $path is unusable ($problem), starting fresh');
  final String stamp = DateTime.now().millisecondsSinceEpoch.toString();
  for (final String suffix in <String>['', ..._sidecars]) {
    final File file = File('$path$suffix');
    if (!await file.exists()) continue;
    try {
      await file.rename('$path.unusable-$stamp$suffix');
    } catch (_) {
      try {
        await file.delete();
      } catch (e) {
        debugPrint('LocalDatabase: could not remove ${file.path}: $e');
      }
    }
  }
}
