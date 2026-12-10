import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Starts a browser download of [bytes] named [fileName].
/// Returns a marker string on success; failures are thrown to the caller.
Future<String?> saveFileBytes(
  Uint8List bytes,
  String fileName, {
  String mimeType = 'application/octet-stream',
}) async {
  final parts = <JSAny>[bytes.toJS].toJS;
  final blob = web.Blob(parts, web.BlobPropertyBag(type: mimeType));
  final url = web.URL.createObjectURL(blob);

  final anchor = web.HTMLAnchorElement()
    ..href = url
    ..style.display = 'none'
    ..download = fileName;

  final body = web.document.body;
  if (body == null) {
    web.URL.revokeObjectURL(url);
    throw StateError('The download page is not ready.');
  }
  body.append(anchor);
  anchor.click();
  anchor.remove();
  web.window.setTimeout(
    () {
      web.URL.revokeObjectURL(url);
    }.toJS,
    1000.toJS,
  );
  return 'web_download';
}
