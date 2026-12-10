import 'package:http/http.dart' as http;

import 'e2ee/e2ee_files.dart';
import 'e2ee/e2ee_rows.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// File storage on Supabase Storage (private bucket [bucket]).
///
/// Uploads, deletes and reads all run as the signed-in user, so access is
/// governed by the storage policies on `storage.objects` — nothing secret is
/// embedded in the app.
///
/// A stored file reference is the stable URL
/// `<project>/storage/v1/object/authenticated/avdok-files/<key>`. That
/// endpoint needs the user's access token, so widgets that show a stored file
/// pass [headersFor] with the URL; code that cannot send headers (browser PDF
/// frames, download anchors, external launches) asks for [createSignedUrl].
class SupabaseStorageService {
  static const String bucket = 'avdok-files';

  static SupabaseClient get _client => Supabase.instance.client;

  /// `https://<ref>.supabase.co/storage/v1`
  static String get _storageUrl => _client.storage.url;

  static String get _authenticatedPrefix =>
      '$_storageUrl/object/authenticated/$bucket/';

  // ─── Public API ─────────────────────────────────────────────────────────────

  /// Uploads [bytes] to [objectKey] (replacing any existing object) and
  /// returns the URL to store. Throws if the upload fails.
  static Future<String> uploadFile({
    required String objectKey,
    required Uint8List bytes,
    String contentType = 'application/octet-stream',
  }) async {
    final key = sanitizeKey(objectKey);
    // An end-to-end encrypted firm's files are stored encrypted (throws
    // rather than store plaintext when its key is not on this device).
    final stored = await E2eeFiles.forUpload(bytes);
    final encrypted = !identical(stored, bytes);
    await _client.storage
        .from(bucket)
        .uploadBinary(
          key,
          stored,
          fileOptions: FileOptions(
            contentType: encrypted
                ? 'application/octet-stream'
                : _effectiveContentType(contentType, bytes),
            upsert: true,
            // Marks the object done for the securing wizard (the server's
            // firm stamp keeps firm_id next to it).
            metadata: encrypted ? const {'e2ee': '1'} : null,
          ),
        );
    debugPrint('Storage upload success: $key');
    return getObjectUrl(key);
  }

  /// Deletes an object. A key that is already gone counts as success.
  static Future<bool> deleteFile({required String objectKey}) async {
    try {
      await _client.storage.from(bucket).remove([sanitizeKey(objectKey)]);
      debugPrint('Storage delete success: $objectKey');
      return true;
    } catch (e) {
      debugPrint('Storage delete exception for $objectKey: $e');
      return false;
    }
  }

  /// Deletes a file using a previously stored URL or key. References to other
  /// buckets (legacy public files) are left alone and reported as success.
  static Future<bool> deleteFileByUrl({required String fileUrl}) async {
    final objectKey = extractObjectKeyFromUrl(fileUrl);
    if (objectKey == null) {
      debugPrint('Storage: not one of our objects, skipping delete: $fileUrl');
      return true;
    }
    return deleteFile(objectKey: objectKey);
  }

  /// True if the object was written within [within]. Used to tell a file that
  /// was just uploaded for a save that then failed from one that existed
  /// already, so only the former is discarded. False when unknown.
  static Future<bool> wasWrittenRecently(
    String urlOrKey, {
    Duration within = const Duration(minutes: 15),
  }) async {
    final key = extractObjectKeyFromUrl(urlOrKey);
    if (key == null) return false;
    try {
      final info = await _client.storage.from(bucket).info(sanitizeKey(key));
      final written = DateTime.tryParse(info.updatedAt ?? info.createdAt);
      return written != null && DateTime.now().difference(written) < within;
    } catch (e) {
      debugPrint('Storage: could not read object info for $key: $e');
      return false;
    }
  }

  /// Runs [save] (the database write that records a file uploaded moments
  /// ago). If it throws, the uploaded file is deleted so it doesn't linger as
  /// an orphan, and the error is rethrown. Does nothing when [uploadedUrl] is
  /// null (no new file for this save).
  static Future<T> discardUploadIfFails<T>(
    String? uploadedUrl,
    Future<T> Function() save,
  ) async {
    try {
      return await save();
    } catch (_) {
      if (uploadedUrl != null && uploadedUrl.isNotEmpty) {
        await deleteFileByUrl(fileUrl: uploadedUrl);
      }
      rethrow;
    }
  }

  /// The URL to store for [objectKey]. Does not check that the object exists.
  static String getObjectUrl(String objectKey) {
    final encodedKey = sanitizeKey(
      objectKey,
    ).split('/').map(Uri.encodeComponent).join('/');
    return '$_authenticatedPrefix$encodedKey';
  }

  /// Extracts the object key (decoded) from a stored URL, or from a bare key.
  /// Returns null for anything that is not in [bucket], e.g. an external URL
  /// or a file in another bucket.
  static String? extractObjectKeyFromUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return null;

    if (!trimmed.startsWith('http')) {
      return trimmed.startsWith('/') ? trimmed.substring(1) : trimmed;
    }

    final ref = _parseStorageUrl(trimmed);
    return ref != null && ref.bucket == bucket ? ref.key : null;
  }

  /// Resolves a stored file reference (URL or bare object key) to the URL it
  /// is fetched from: the canonical `authenticated` URL for our private
  /// objects (also dropping expired signed-URL tokens), anything else as-is.
  static String resolveUrl(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return trimmed;
    final key = extractObjectKeyFromUrl(trimmed);
    if (key != null) return getObjectUrl(key);
    return trimmed;
  }

  /// True if [url] points at an object in this service's private bucket.
  static bool isOwnObjectUrl(String url) =>
      extractObjectKeyFromUrl(url) != null && url.trim().startsWith('http');

  /// Request headers needed to fetch [url], or null when it needs none. The
  /// access token is only ever attached to our own storage endpoint.
  static Map<String, String>? headersFor(String url) {
    if (!url.startsWith(_authenticatedPrefix)) return null;
    final token = _client.auth.currentSession?.accessToken;
    if (token == null) return null;
    return {'Authorization': 'Bearer $token'};
  }

  /// Downloads the bytes of one of our private objects through the Supabase
  /// client, which attaches (and refreshes) the session token itself. Unlike
  /// [headersFor], this never goes out with a missing or expired token that
  /// was captured earlier. Returns null when [urlOrKey] is not one of ours;
  /// throws when the download fails.
  ///
  /// Encrypted files come back decrypted: every reader of file contents must
  /// go through here (or [readBytes]), never through a URL fetch.
  static Future<Uint8List?> downloadBytes(String urlOrKey) async {
    final key = extractObjectKeyFromUrl(urlOrKey);
    if (key == null) return null;
    final raw = await _client.storage.from(bucket).download(sanitizeKey(key));
    return E2eeFiles.afterDownload(raw);
  }

  /// Securing wizard: makes the stored object [objectKey] encrypted (and
  /// marked) in place, keeping its key, so every reference stays valid.
  /// A file already encrypted is only marked.
  static Future<void> encryptStoredFile(
    String objectKey,
    E2eeFirmKeyring ring,
  ) async {
    final raw = await _client.storage.from(bucket).download(objectKey);
    final stored = E2eeFiles.isEncrypted(raw)
        ? raw
        : await E2eeFiles.encrypt(raw, ring);
    await _client.storage
        .from(bucket)
        .uploadBinary(
          objectKey,
          stored,
          fileOptions: const FileOptions(
            contentType: 'application/octet-stream',
            upsert: true,
            metadata: {'e2ee': '1'},
          ),
        );
  }

  /// The contents of a stored file reference: our private objects through
  /// [downloadBytes] (decrypted), anything else (an external or legacy
  /// public URL) fetched as is. Throws when the download fails.
  static Future<Uint8List> readBytes(String urlOrKey) async {
    final trimmed = urlOrKey.trim();
    final own = await downloadBytes(trimmed);
    if (own != null) return own;
    final response = await http.get(Uri.parse(trimmed));
    if (response.statusCode != 200) {
      throw http.ClientException(
        'HTTP ${response.statusCode}',
        Uri.parse(trimmed),
      );
    }
    return response.bodyBytes;
  }

  /// A time-limited URL that needs no headers. Returns [urlOrKey] unchanged
  /// when it is not one of our private objects. It serves the STORED bytes:
  /// an encrypted file arrives encrypted, so never show or hand out a signed
  /// URL of file contents - use [readBytes] instead.
  static Future<String> createSignedUrl(
    String urlOrKey, {
    int expiresInSeconds = 3600,
  }) async {
    final trimmed = urlOrKey.trim();
    final key = extractObjectKeyFromUrl(trimmed);
    if (key == null) return trimmed;
    return _client.storage
        .from(bucket)
        .createSignedUrl(sanitizeKey(key), expiresInSeconds);
  }

  // ─── Keys ───────────────────────────────────────────────────────────────────

  /// Replaces characters Supabase Storage rejects in object keys (non-ASCII,
  /// `#`, `[`, `]`, `%`, …) with `_`. Idempotent, so already-valid keys pass
  /// through unchanged.
  static String sanitizeKey(String key) {
    final withoutLeadingSlash = key.startsWith('/') ? key.substring(1) : key;
    return withoutLeadingSlash.replaceAll(
      RegExp(r"[^A-Za-z0-9!\-_.*'()&$@=;:+, /]"),
      '_',
    );
  }

  static ({String bucket, String key})? _parseStorageUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    final segments = uri.pathSegments; // already decoded
    // storage / v1 / object / <public|authenticated|sign> / <bucket> / <key…>
    final objectIndex = segments.indexOf('object');
    if (objectIndex == -1 || segments.length < objectIndex + 4) return null;
    final access = segments[objectIndex + 1];
    if (access != 'public' && access != 'authenticated' && access != 'sign') {
      return null;
    }
    return (
      bucket: segments[objectIndex + 2],
      key: segments.sublist(objectIndex + 3).join('/'),
    );
  }

  // ─── MIME Type Helpers ──────────────────────────────────────────────────────

  /// Keys such as `userImage/<id>` have no extension, so callers pass the
  /// generic `application/octet-stream`. Prefer what the bytes really are.
  static String _effectiveContentType(String declared, Uint8List bytes) {
    if (declared != 'application/octet-stream') return declared;
    return sniffContentType(bytes) ?? declared;
  }

  /// Detects common image/PDF types from their leading magic bytes.
  static String? sniffContentType(Uint8List b) {
    bool starts(List<int> sig, [int offset = 0]) {
      if (b.length < offset + sig.length) return false;
      for (var i = 0; i < sig.length; i++) {
        if (b[offset + i] != sig[i]) return false;
      }
      return true;
    }

    if (starts([0xFF, 0xD8, 0xFF])) return 'image/jpeg';
    if (starts([0x89, 0x50, 0x4E, 0x47])) return 'image/png';
    if (starts([0x47, 0x49, 0x46, 0x38])) return 'image/gif';
    if (starts([0x52, 0x49, 0x46, 0x46]) &&
        starts([0x57, 0x45, 0x42, 0x50], 8)) {
      return 'image/webp';
    }
    if (starts([0x25, 0x50, 0x44, 0x46])) return 'application/pdf';
    return null;
  }

  /// Infers MIME type from a file extension.
  static String inferContentType(String fileName) {
    final ext = fileName.toLowerCase().split('.').last;
    switch (ext) {
      case 'pdf':
        return 'application/pdf';
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'png':
        return 'image/png';
      case 'gif':
        return 'image/gif';
      case 'webp':
        return 'image/webp';
      case 'svg':
        return 'image/svg+xml';
      case 'txt':
        return 'text/plain';
      case 'json':
        return 'application/json';
      case 'csv':
        return 'text/csv';
      case 'doc':
        return 'application/msword';
      case 'docx':
        return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
      case 'xls':
        return 'application/vnd.ms-excel';
      case 'xlsx':
        return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
      case 'zip':
        return 'application/zip';
      default:
        return 'application/octet-stream';
    }
  }
}
