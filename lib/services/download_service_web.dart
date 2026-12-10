import 'dart:js_interop';
import 'package:web/web.dart' as web;
import 'supabase_storage_service.dart';

Future<String?> downloadFileImpl(String fileUrl, {String? fileName}) async {
  // Our own files: downloaded as the signed-in user and decrypted, then saved
  // from memory (a signed URL would serve the stored, possibly encrypted,
  // bytes).
  if (SupabaseStorageService.extractObjectKeyFromUrl(fileUrl.trim()) != null) {
    try {
      final bytes = await SupabaseStorageService.readBytes(fileUrl);
      final key = SupabaseStorageService.extractObjectKeyFromUrl(
        fileUrl.trim(),
      )!;
      final name = _resolveFileName(
        SupabaseStorageService.getObjectUrl(key),
        fileName,
      );
      final blob = web.Blob(
        [bytes.toJS].toJS,
        web.BlobPropertyBag(type: 'application/octet-stream'),
      );
      final blobUrl = web.URL.createObjectURL(blob);
      final anchor = web.HTMLAnchorElement()
        ..href = blobUrl
        ..style.display = 'none'
        ..download = name;
      final body = web.document.body;
      if (body == null) {
        web.URL.revokeObjectURL(blobUrl);
        return null;
      }
      body.append(anchor);
      anchor.click();
      anchor.remove();
      web.window.setTimeout(
        () {
          web.URL.revokeObjectURL(blobUrl);
        }.toJS,
        1000.toJS,
      );
      return 'web_download';
    } catch (_) {
      return null;
    }
  }
  try {
    final resolvedUrl = await _resolveUrl(fileUrl);
    final resolvedName = _resolveFileName(resolvedUrl, fileName);

    // For cross-origin URLs, we need to fetch the file first
    // to create a blob URL that can be downloaded
    final response = await web.window.fetch(resolvedUrl.toJS).toDart;

    if (response.status != 200) {
      return null;
    }

    final blob = await response.blob().toDart;
    final blobUrl = web.URL.createObjectURL(blob);

    final anchor = web.HTMLAnchorElement()
      ..href = blobUrl
      ..style.display = 'none'
      ..download = resolvedName;

    final body = web.document.body;
    if (body == null) {
      web.URL.revokeObjectURL(blobUrl);
      return null;
    }

    body.append(anchor);
    anchor.click();
    anchor.remove();

    // Clean up the blob URL after a short delay
    web.window.setTimeout(
      () {
        web.URL.revokeObjectURL(blobUrl);
      }.toJS,
      1000.toJS,
    );

    return 'web_download';
  } catch (e) {
    // Fallback to simple anchor method if fetch fails
    try {
      final resolvedUrl = await _resolveUrl(fileUrl);
      final resolvedName = _resolveFileName(resolvedUrl, fileName);

      final anchor = web.HTMLAnchorElement()
        ..href = resolvedUrl
        ..style.display = 'none'
        ..target = '_blank'
        ..download = resolvedName;

      final body = web.document.body;
      if (body == null) {
        return null;
      }

      body.append(anchor);
      anchor.click();
      anchor.remove();
      return 'web_download';
    } catch (_) {
      return null;
    }
  }
}

/// External (non-bucket) URLs are used as is; our own files never reach here
/// (see downloadFileImpl).
Future<String> _resolveUrl(String fileUrl) =>
    SupabaseStorageService.createSignedUrl(fileUrl);

String _resolveFileName(String resolvedUrl, String? fileName) {
  String trimmedName = fileName?.trim() ?? '';
  if (trimmedName.isNotEmpty) {
    if (!trimmedName.contains('.')) {
      final uri = Uri.tryParse(resolvedUrl);
      if (uri != null && uri.pathSegments.isNotEmpty) {
        final lastPart = uri.pathSegments.last;
        if (lastPart.contains('.')) {
          final extension = lastPart.split('.').last;
          trimmedName = '$trimmedName.$extension';
        }
      }
    }
    return _sanitizeFileName(trimmedName);
  }

  final uri = Uri.tryParse(resolvedUrl);
  if (uri != null && uri.pathSegments.isNotEmpty) {
    final fromPath = uri.pathSegments.last.trim();
    if (fromPath.isNotEmpty) {
      return _sanitizeFileName(fromPath);
    }
  }

  return 'download';
}

String _sanitizeFileName(String name) {
  return name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
}
