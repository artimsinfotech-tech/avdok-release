import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Native (Android, iOS, macOS, Windows, Linux) image store: one file per URL
/// in the app's cache directory, named by the SHA-1 of the URL.
///
/// The OS cache directory is not backed up and the OS may clear it under
/// storage pressure; a missing file just means one more download.

/// Keep at most this many photos / this many bytes. The least recently used
/// files go first when the store is pruned (once per app start).
const int _maxFiles = 1500;
const int _maxBytes = 200 * 1024 * 1024;

Future<Directory?>? _dirFuture;

Future<Directory?> _dir() => _dirFuture ??= _openDir();

Future<Directory?> _openDir() async {
  try {
    final Directory base = await getApplicationCacheDirectory();
    final Directory dir = Directory(p.join(base.path, 'avdok_image_cache'));
    await dir.create(recursive: true);
    unawaited(_prune(dir));
    return dir;
  } catch (e) {
    debugPrint('ImageDiskStore: cache directory unavailable: $e');
    return null;
  }
}

String _fileName(String url) => sha1.convert(utf8.encode(url)).toString();

Future<File?> _fileFor(String url) async {
  final Directory? dir = await _dir();
  return dir == null ? null : File(p.join(dir.path, _fileName(url)));
}

Future<Uint8List?> diskRead(String url) async {
  final File? file = await _fileFor(url);
  if (file == null) return null;
  try {
    final Uint8List bytes = await file.readAsBytes();
    if (bytes.isEmpty) return null;
    // Mark as recently used so pruning keeps it.
    unawaited(
      file.setLastModified(DateTime.now()).then((_) {}, onError: (_) {}),
    );
    return bytes;
  } on FileSystemException {
    return null; // not cached
  }
}

Future<bool> diskContains(String url) async {
  final File? file = await _fileFor(url);
  if (file == null) return false;
  try {
    return await file.exists();
  } catch (_) {
    return false;
  }
}

Future<void> diskWrite(String url, Uint8List bytes) async {
  final File? target = await _fileFor(url);
  if (target == null || bytes.isEmpty) return;
  // Write to a temp file and rename, so a crash mid-write never leaves a
  // truncated photo behind under the real name.
  final File tmp = File(
    '${target.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
  );
  try {
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(target.path);
  } catch (e) {
    debugPrint('ImageDiskStore: could not write $url: $e');
    try {
      await tmp.delete();
    } catch (_) {}
  }
}

Future<void> diskClear() async {
  final Directory? dir = await _dir();
  _dirFuture = null;
  if (dir == null) return;
  try {
    if (await dir.exists()) await dir.delete(recursive: true);
  } catch (e) {
    debugPrint('ImageDiskStore: could not clear: $e');
  }
}

Future<void> _prune(Directory dir) async {
  try {
    final DateTime staleTmp = DateTime.now().subtract(
      const Duration(minutes: 5),
    );
    final List<(File, FileStat)> files = <(File, FileStat)>[];
    await for (final FileSystemEntity entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      final FileStat stat = await entity.stat();
      if (entity.path.endsWith('.tmp')) {
        // Left over from a write that never finished.
        if (stat.modified.isBefore(staleTmp)) {
          await entity.delete().then((_) {}, onError: (_) {});
        }
        continue;
      }
      files.add((entity, stat));
    }
    // Most recently used first; drop whatever falls past either limit.
    files.sort((a, b) => b.$2.modified.compareTo(a.$2.modified));
    int total = 0;
    for (int i = 0; i < files.length; i++) {
      total += files[i].$2.size;
      if (i >= _maxFiles || total > _maxBytes) {
        await files[i].$1.delete().then((_) {}, onError: (_) {});
      }
    }
  } catch (e) {
    debugPrint('ImageDiskStore: prune failed: $e');
  }
}
