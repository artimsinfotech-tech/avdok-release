import 'dart:js_interop';
import 'dart:typed_data';
import 'dart:ui_web' as ui_web;
import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

/// Builds a web-based PDF viewer using the browser's native PDF rendering
/// via an iframe. This bypasses Syncfusion which has compatibility issues
/// with certain PDFs on the web platform.
Widget buildWebPdfViewer(String url) {
  final viewType = 'pdf-iframe-${url.hashCode}';

  // Register the view factory (safe to call multiple times with same key)
  ui_web.platformViewRegistry.registerViewFactory(viewType, (
    int viewId, {
    Object? params,
  }) {
    final iframe =
        web.document.createElement('iframe') as web.HTMLIFrameElement;
    // Append parameters to hide toolbar and navigation panes in native PDF viewers
    iframe.src = '$url#toolbar=0&navpanes=0&view=Fit';
    iframe.style.border = 'none';
    iframe.style.width = '100%';
    iframe.style.height = '100%';
    iframe.setAttribute('allowfullscreen', 'true');
    return iframe;
  });

  return HtmlElementView(viewType: viewType);
}

/// Creates a blob URL from PDF bytes for web platform
String createBlobUrlFromBytes(Uint8List bytes) {
  // Convert Uint8List to JSUint8Array
  final jsUint8Array = bytes.toJS;

  // Create a JSArray<JSAny> containing the JSUint8Array
  final blobParts = <JSAny>[jsUint8Array].toJS;

  // Create a Blob with the PDF bytes
  final blob = web.Blob(
    blobParts,
    web.BlobPropertyBag(type: 'application/pdf'),
  );

  final url = web.URL.createObjectURL(blob);
  return url;
}

/// Opens the browser print dialog for PDF bytes on web
Future<void> printPdfBytes(Uint8List bytes) async {
  final jsUint8Array = bytes.toJS;
  final blobParts = <JSAny>[jsUint8Array].toJS;
  final blob = web.Blob(
    blobParts,
    web.BlobPropertyBag(type: 'application/pdf'),
  );
  final url = web.URL.createObjectURL(blob);

  final win = web.window.open(url, '_blank');
  if (win != null) {
    win.addEventListener(
      'load',
      (web.Event _) {
        win.print();
        web.window.setTimeout(
          () {
            web.URL.revokeObjectURL(url);
          }.toJS,
          60000.toJS,
        );
      }.toJS,
    );
  }
}

Future<String?> downloadPdfBytes(Uint8List bytes, String fileName) async {
  try {
    final jsUint8Array = bytes.toJS;
    final blobParts = <JSAny>[jsUint8Array].toJS;
    final blob = web.Blob(
      blobParts,
      web.BlobPropertyBag(type: 'application/pdf'),
    );
    final url = web.URL.createObjectURL(blob);

    final anchor = web.HTMLAnchorElement()
      ..href = url
      ..style.display = 'none'
      ..download = fileName;

    final body = web.document.body;
    if (body == null) {
      web.URL.revokeObjectURL(url);
      return null;
    }

    body.append(anchor);
    anchor.click();
    anchor.remove();

    // Clean up the blob URL after a short delay
    web.window.setTimeout(
      () {
        web.URL.revokeObjectURL(url);
      }.toJS,
      1000.toJS,
    );

    return 'web_download';
  } catch (e) {
    return null;
  }
}

/// Releases a blob URL previously created by [createBlobUrlFromBytes].
void revokeBlobUrl(String url) {
  web.URL.revokeObjectURL(url);
}
