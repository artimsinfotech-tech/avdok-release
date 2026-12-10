import 'dart:async';
import 'dart:js_interop';

import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

/// Web image store: the browser's Cache Storage, which persists across reloads
/// and browser restarts (unlike flutter_cache_manager, which keeps images in
/// memory only on web).
///
/// Cache Storage exists only on secure origins (https or localhost). Elsewhere
/// every call is a no-op and images are simply fetched from the network.

const String _cacheName = 'avdok-images-v1';

/// Keep at most this many photos; the oldest entries go first when the store
/// is pruned (once per page load).
const int _maxEntries = 800;

Future<web.Cache?>? _cacheFuture;

Future<web.Cache?> _cache() => _cacheFuture ??= _open();

Future<web.Cache?> _open() async {
  try {
    if (!web.window.isSecureContext) return null;
    final web.Cache cache = await web.window.caches.open(_cacheName).toDart;
    unawaited(_prune(cache));
    return cache;
  } catch (e) {
    debugPrint('ImageDiskStore: Cache Storage unavailable: $e');
    return null;
  }
}

Future<Uint8List?> diskRead(String url) async {
  final web.Cache? cache = await _cache();
  if (cache == null) return null;
  try {
    final web.Response? response = await cache.match(url.toJS).toDart;
    if (response == null) return null;
    final JSArrayBuffer buffer = await response.arrayBuffer().toDart;
    final Uint8List bytes = buffer.toDart.asUint8List();
    return bytes.isEmpty ? null : bytes;
  } catch (_) {
    return null;
  }
}

Future<bool> diskContains(String url) async {
  final web.Cache? cache = await _cache();
  if (cache == null) return false;
  try {
    return await cache.match(url.toJS).toDart != null;
  } catch (_) {
    return false;
  }
}

Future<void> diskWrite(String url, Uint8List bytes) async {
  final web.Cache? cache = await _cache();
  if (cache == null || bytes.isEmpty) return;
  try {
    await cache
        .put(url.toJS, web.Response(bytes.toJS, web.ResponseInit(status: 200)))
        .toDart;
  } catch (e) {
    // Quota exceeded or storage disabled: carry on without persisting.
    debugPrint('ImageDiskStore: could not write $url: $e');
  }
}

Future<void> diskClear() async {
  _cacheFuture = null;
  try {
    if (!web.window.isSecureContext) return;
    await web.window.caches.delete(_cacheName).toDart;
  } catch (e) {
    debugPrint('ImageDiskStore: could not clear: $e');
  }
}

Future<void> _prune(web.Cache cache) async {
  try {
    // keys() is in insertion order, so the oldest entries come first.
    final List<web.Request> keys = (await cache.keys().toDart).toDart;
    final int excess = keys.length - _maxEntries;
    for (int i = 0; i < excess; i++) {
      await cache.delete(keys[i]).toDart;
    }
  } catch (e) {
    debugPrint('ImageDiskStore: prune failed: $e');
  }
}
