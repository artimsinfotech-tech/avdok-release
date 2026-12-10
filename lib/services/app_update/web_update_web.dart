import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// The files that make up a Flutter web build. Re-fetching them with
/// `cache: 'reload'` replaces the browser's HTTP-cached copies, so the reload
/// below runs the new build instead of a cached `main.dart.js`. Files a build
/// does not have (wasm in a JS build, …) just 404 and are ignored.
const _appFiles = [
  'index.html',
  'flutter_bootstrap.js',
  'flutter.js',
  'main.dart.js',
  'main.dart.wasm',
  'main.dart.mjs',
  'version.json',
  'manifest.json',
  'assets/AssetManifest.bin.json',
  'assets/FontManifest.json',
];

/// A hard refresh: drops service workers and Cache Storage, re-downloads the
/// app's own files past the HTTP cache, then reloads the page. Each step is
/// best effort; the reload always happens.
Future<void> hardReload() async {
  try {
    final registrations = await web.window.navigator.serviceWorker
        .getRegistrations()
        .toDart;
    for (final registration in registrations.toDart) {
      await registration.unregister().toDart;
    }
  } catch (_) {}

  try {
    final caches = web.window.caches;
    final keys = await caches.keys().toDart;
    for (final key in keys.toDart) {
      await caches.delete(key.toDart).toDart;
    }
  } catch (_) {}

  try {
    final base = Uri.parse(web.document.baseURI);
    await Future.wait(
      _appFiles.map((file) async {
        try {
          await web.window
              .fetch(
                base.resolve(file).toString().toJS,
                web.RequestInit(cache: 'reload'),
              )
              .toDart;
        } catch (_) {}
      }),
    ).timeout(const Duration(seconds: 20));
  } catch (_) {}

  web.window.location.reload();
}

/// Calls [callback] whenever the tab becomes visible again (the user comes
/// back to it), a good moment to look for a new deploy.
void onPageVisible(void Function() callback) {
  web.document.addEventListener(
    'visibilitychange',
    ((web.Event _) {
      if (web.document.visibilityState == 'visible') callback();
    }).toJS,
  );
}
