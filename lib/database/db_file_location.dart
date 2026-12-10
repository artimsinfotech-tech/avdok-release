// Where the local SQLite file lives, picked per platform:
//  - Android / iOS / macOS / Windows / Linux: db_file_location_io.dart
//  - Web: never asked (drift uses IndexedDB / OPFS there).
//
// Both expose:
//   Future<String> nativeDatabasePath()
export 'db_file_location_io.dart'
    if (dart.library.js_interop) 'db_file_location_web.dart';
