// Saves a generated file (Excel, JSON, ...) to the user's device.
//
// On the web this starts a browser download; on desktop it writes to the
// Downloads folder; on mobile it opens the system save sheet.
export 'save_file_web.dart' if (dart.library.io) 'save_file_native.dart';

/// Common MIME types for [saveFileBytes].
const String kMimeXlsx =
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
const String kMimeJson = 'application/json';
