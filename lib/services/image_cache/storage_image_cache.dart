import 'dart:async';
import 'dart:collection';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:http/http.dart' as http;

import '../globals.dart';
import '../supabase_storage_service.dart';
import 'image_disk_store.dart';

/// Offline-first cache for profile photos, firm logos and other stored images,
/// on every platform (Android, iOS, macOS, Windows, Linux and web).
///
/// Lookup order: memory → persistent store → network. A photo that was seen
/// (or prefetched) once keeps showing with no internet and after a restart.
///
/// **Why there is no revalidation:** every upload goes to a new object key
/// (`userImage/<id>_<timestamp>`, a fresh UUID for new employees, ...), so a
/// URL always names the same picture. A changed photo arrives as a *new* URL
/// (through realtime on the users / firms tables), which is a cache miss and
/// gets downloaded, while the old entry ages out of the store. Keep uploads on
/// unique keys: overwriting an existing key would leave the old picture
/// showing.
class StorageImageCache {
  StorageImageCache._();

  // ── Memory layer (LRU, bounded by count and bytes) ─────────────────────────
  static final LinkedHashMap<String, Uint8List> _memory =
      LinkedHashMap<String, Uint8List>();
  static int _memoryBytes = 0;
  static const int _memoryMaxEntries = 200;
  static const int _memoryMaxBytes = 40 * 1024 * 1024;

  /// Loads already in progress, so avatars of one user that mount together
  /// (sidebar + header + list) share a single disk read / download.
  static final Map<String, Future<Uint8List?>> _inFlight =
      <String, Future<Uint8List?>>{};

  /// Bumped by [clear]; work started before a sign-out must not write the
  /// previous account's photos back into the store.
  static int _generation = 0;

  /// The photo bytes for [url] if they are already in memory, else null.
  /// Synchronous, so a widget can paint a known photo on its first frame.
  static Uint8List? peek(String url) {
    final Uint8List? bytes = _memory.remove(url);
    if (bytes != null) _memory[url] = bytes; // mark as most recently used
    return bytes;
  }

  /// The bytes for [url] (a resolved URL, see
  /// `SupabaseStorageService.resolveUrl`), or null when they are neither
  /// cached nor downloadable right now.
  static Future<Uint8List?> load(String url) {
    final Uint8List? hit = peek(url);
    if (hit != null) return SynchronousFuture<Uint8List?>(hit);
    final Future<Uint8List?>? pending = _inFlight[url];
    if (pending != null) return pending;

    final Future<Uint8List?> future = _loadUncached(url);
    _inFlight[url] = future;
    // _loadUncached never throws. Only drop our own entry: a sign-out in
    // between may already have started a newer load for this URL.
    future.then((_) {
      if (identical(_inFlight[url], future)) _inFlight.remove(url);
    });
    return future;
  }

  static Future<Uint8List?> _loadUncached(String url) async {
    final int generation = _generation;
    try {
      final Uint8List? cached = await diskRead(url);
      if (cached != null) {
        if (generation == _generation) _remember(url, cached);
        return cached;
      }
      final Uint8List? downloaded = await _download(url, retry: true);
      if (downloaded != null && generation == _generation) {
        _remember(url, downloaded);
        await diskWrite(url, downloaded);
      }
      return downloaded;
    } catch (e) {
      debugPrint('StorageImageCache: load of $url failed: $e');
      return null;
    }
  }

  /// Downloads every reference in [refs] (stored URLs or object keys) that is
  /// not cached yet, so those photos are available offline even on screens
  /// that were never opened. Already cached photos cost only a lookup.
  /// Runs a few downloads at a time and never throws.
  static Future<void> prefetch(Iterable<String?> refs) async {
    if (!Globals.internet.value) return;
    final List<String> urls = refs
        .whereType<String>()
        .map(SupabaseStorageService.resolveUrl)
        .where((String url) => url.startsWith('http'))
        .toSet()
        .toList();
    if (urls.isEmpty) return;

    final int generation = _generation;
    int next = 0;
    int downloaded = 0;
    Future<void> worker() async {
      while (next < urls.length && generation == _generation) {
        final String url = urls[next++];
        try {
          if (_memory.containsKey(url)) continue;
          final Future<Uint8List?>? pending = _inFlight[url];
          if (pending != null) {
            await pending;
            continue;
          }
          if (await diskContains(url)) continue;
          if (!Globals.internet.value) return;
          // Straight to the store, not memory: prefetched photos are for
          // later, and memory is kept for what is on screen.
          final Uint8List? bytes = await _download(url, retry: false);
          if (bytes != null && generation == _generation) {
            await diskWrite(url, bytes);
            downloaded++;
          }
        } catch (e) {
          debugPrint('StorageImageCache: prefetch of $url failed: $e');
        }
      }
    }

    await Future.wait(List<Future<void>>.generate(3, (_) => worker()));
    if (downloaded > 0) {
      debugPrint('StorageImageCache: prefetched $downloaded new image(s)');
    }
  }

  /// Forgets every cached photo, in memory and on disk. Called on sign-out:
  /// photos of private files must not outlive the session.
  static Future<void> clear() async {
    _generation++;
    _memory.clear();
    _memoryBytes = 0;
    _inFlight.clear();
    await diskClear();
  }

  static void _remember(String url, Uint8List bytes) {
    final Uint8List? previous = _memory.remove(url);
    if (previous != null) _memoryBytes -= previous.lengthInBytes;
    _memory[url] = bytes;
    _memoryBytes += bytes.lengthInBytes;
    while (_memory.length > 1 &&
        (_memory.length > _memoryMaxEntries ||
            _memoryBytes > _memoryMaxBytes)) {
      final String oldest = _memory.keys.first;
      _memoryBytes -= _memory.remove(oldest)!.lengthInBytes;
    }
  }

  /// Fetches [url]. Our private objects go through the Supabase client, which
  /// attaches (and refreshes) the session token itself; other URLs are plain
  /// GETs. With [retry], a failure is retried a couple of times while online,
  /// because on a fresh start the session can still be restoring when the
  /// first avatar builds. Returns null when the image cannot be had.
  static Future<Uint8List?> _download(String url, {required bool retry}) async {
    const List<Duration> retryDelays = <Duration>[
      Duration(milliseconds: 800),
      Duration(seconds: 2),
      Duration(seconds: 4),
    ];
    for (int attempt = 0; ; attempt++) {
      try {
        final Uint8List? bytes = SupabaseStorageService.isOwnObjectUrl(url)
            ? await SupabaseStorageService.downloadBytes(
                url,
              ).timeout(const Duration(seconds: 20))
            : await _httpGet(url);
        return (bytes == null || bytes.isEmpty) ? null : bytes;
      } catch (e) {
        if (!retry ||
            attempt >= retryDelays.length ||
            !Globals.internet.value) {
          debugPrint('StorageImageCache: could not load $url: $e');
          return null;
        }
        await Future<void>.delayed(retryDelays[attempt]);
      }
    }
  }

  static Future<Uint8List?> _httpGet(String url) async {
    final http.Response response = await http
        .get(Uri.parse(url))
        .timeout(const Duration(seconds: 20));
    final int status = response.statusCode;
    if (status >= 200 && status < 300) return response.bodyBytes;
    if (status >= 400 && status < 500) return null; // gone, not transient
    throw http.ClientException('HTTP $status', Uri.parse(url));
  }
}

/// [ImageProvider] backed by [StorageImageCache]. Takes a resolved URL; use
/// `storageImageProvider(ref)` from file_viewer.dart to pass a stored
/// reference.
@immutable
class StorageImage extends ImageProvider<StorageImage> {
  const StorageImage(this.url, {this.scale = 1.0});

  final String url;
  final double scale;

  @override
  Future<StorageImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<StorageImage>(this);

  @override
  ImageStreamCompleter loadImage(
    StorageImage key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _loadCodec(key, decode),
      scale: key.scale,
      debugLabel: key.url,
      informationCollector: () => <DiagnosticsNode>[
        DiagnosticsProperty<ImageProvider>('Image provider', this),
        DiagnosticsProperty<StorageImage>('Image key', key),
      ],
    );
  }

  static Future<ui.Codec> _loadCodec(
    StorageImage key,
    ImageDecoderCallback decode,
  ) async {
    final Uint8List? bytes = await StorageImageCache.load(key.url);
    if (bytes == null) {
      // Do not keep the failure in Flutter's image cache, so the next build
      // tries again (e.g. once the device is back online).
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));
      throw StateError('StorageImage: image unavailable: ${key.url}');
    }
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  bool operator ==(Object other) =>
      other is StorageImage && other.url == url && other.scale == scale;

  @override
  int get hashCode => Object.hash(url, scale);

  @override
  String toString() =>
      '${objectRuntimeType(this, 'StorageImage')}("$url", scale: $scale)';
}
