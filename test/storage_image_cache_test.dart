import 'dart:io';

import 'package:avdok/services/globals.dart';
import 'package:avdok/services/image_cache/image_disk_store.dart';
import 'package:avdok/services/image_cache/storage_image_cache.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory directory;

  // External URLs keep these tests off the Supabase client.
  const photoA = 'https://photos.example.com/a.png';
  const photoB = 'https://photos.example.com/b.png';
  final bytesA = Uint8List.fromList(List<int>.generate(64, (i) => i));
  final bytesB = Uint8List.fromList(List<int>.generate(64, (i) => 255 - i));

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('avdok_image_cache_');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'getApplicationCacheDirectory') return directory.path;
      return null;
    });
    Globals.internet.value = true;
    await StorageImageCache.clear();
  });

  tearDown(() async {
    await StorageImageCache.clear();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test('disk store round-trips bytes and clears', () async {
    expect(await diskContains(photoA), isFalse);
    expect(await diskRead(photoA), isNull);

    await diskWrite(photoA, bytesA);
    expect(await diskContains(photoA), isTrue);
    expect(await diskRead(photoA), bytesA);
    expect(await diskRead(photoB), isNull);

    await diskClear();
    expect(await diskRead(photoA), isNull);
  });

  test('a downloaded photo is served offline after a restart', () async {
    int requests = 0;
    final client = MockClient((request) async {
      requests++;
      return http.Response.bytes(
        request.url.toString() == photoA ? bytesA : bytesB,
        200,
      );
    });

    final first = await http.runWithClient(
      () => StorageImageCache.load(photoA),
      () => client,
    );
    expect(first, bytesA);
    expect(requests, 1);

    // Same session: memory hit, synchronous, no request.
    expect(StorageImageCache.peek(photoA), bytesA);

    // Simulated restart with no internet: memory gone, disk still there.
    await _dropMemoryOnly();
    Globals.internet.value = false;
    final offline = await http.runWithClient(
      () => StorageImageCache.load(photoA),
      () => MockClient((_) async => throw const SocketException('offline')),
    );
    expect(offline, bytesA);
    expect(requests, 1);
  });

  test('a photo that was never cached is null offline, not an error', () async {
    Globals.internet.value = false;
    final result = await http.runWithClient(
      () => StorageImageCache.load(photoB),
      () => MockClient((_) async => throw const SocketException('offline')),
    );
    expect(result, isNull);
  });

  test('prefetch stores new photos once and skips cached ones', () async {
    final fetched = <String>[];
    final client = MockClient((request) async {
      fetched.add(request.url.toString());
      return http.Response.bytes(
        request.url.toString() == photoA ? bytesA : bytesB,
        200,
      );
    });

    await http.runWithClient(
      () => StorageImageCache.prefetch([photoA, photoB, photoA, null, '  ']),
      () => client,
    );
    expect(fetched..sort(), [photoA, photoB]);
    expect(await diskRead(photoA), bytesA);
    expect(await diskRead(photoB), bytesB);
    // Prefetch fills the disk store, not memory.
    expect(StorageImageCache.peek(photoA), isNull);

    fetched.clear();
    await http.runWithClient(
      () => StorageImageCache.prefetch([photoA, photoB]),
      () => client,
    );
    expect(fetched, isEmpty);
  });

  test(
    'a changed photo (new URL) is fetched; the old one stays cached',
    () async {
      final client = MockClient(
        (request) async => http.Response.bytes(
          request.url.toString() == photoA ? bytesA : bytesB,
          200,
        ),
      );
      await http.runWithClient(
        () => StorageImageCache.load(photoA),
        () => client,
      );
      final updated = await http.runWithClient(
        () => StorageImageCache.load(photoB),
        () => client,
      );
      expect(updated, bytesB);
      expect(StorageImageCache.peek(photoA), bytesA);
    },
  );

  test('clear() removes photos from memory and disk', () async {
    await http.runWithClient(
      () => StorageImageCache.load(photoA),
      () => MockClient((_) async => http.Response.bytes(bytesA, 200)),
    );
    await StorageImageCache.clear();
    expect(StorageImageCache.peek(photoA), isNull);
    expect(await diskRead(photoA), isNull);
  });

  test('a 404 is not cached and not retried', () async {
    int requests = 0;
    final result = await http.runWithClient(
      () => StorageImageCache.load(photoA),
      () => MockClient((_) async {
        requests++;
        return http.Response('gone', 404);
      }),
    );
    expect(result, isNull);
    expect(requests, 1);
    expect(await diskContains(photoA), isFalse);
  });
}

/// Empties the in-memory layer while keeping the disk store, like an app
/// restart: copy the files aside, clear, put them back.
Future<void> _dropMemoryOnly() async {
  final dir = Directory(
    '${(await _cacheRoot()).path}${Platform.pathSeparator}avdok_image_cache',
  );
  final saved = <String, Uint8List>{
    for (final f in dir.listSync().whereType<File>())
      f.uri.pathSegments.last: f.readAsBytesSync(),
  };
  await StorageImageCache.clear();
  dir.createSync(recursive: true);
  saved.forEach(
    (name, bytes) => File(
      '${dir.path}${Platform.pathSeparator}$name',
    ).writeAsBytesSync(bytes),
  );
}

Future<Directory> _cacheRoot() async {
  final path = await const MethodChannel(
    'plugins.flutter.io/path_provider',
  ).invokeMethod<String>('getApplicationCacheDirectory');
  return Directory(path!);
}
