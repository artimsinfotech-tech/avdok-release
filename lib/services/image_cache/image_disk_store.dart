// Persistent byte store behind StorageImageCache, picked per platform:
//  - Android / iOS / macOS / Windows / Linux: files in the OS cache directory.
//  - Web: the browser's Cache Storage (survives reloads and restarts).
//
// Both expose the same top-level functions:
//   Future<Uint8List?> diskRead(String url)
//   Future<bool> diskContains(String url)
//   Future<void> diskWrite(String url, Uint8List bytes)
//   Future<void> diskClear()
export 'image_disk_store_io.dart'
    if (dart.library.js_interop) 'image_disk_store_web.dart';
