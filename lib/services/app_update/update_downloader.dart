import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

class UpdateDownloadException implements Exception {
  const UpdateDownloadException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Thrown when [UpdateDownloader.download]'s `isCancelled` turns true. The
/// partial file is kept: if the same build is wanted again the download resumes.
class UpdateDownloadCancelled implements Exception {
  const UpdateDownloadCancelled();
  @override
  String toString() => 'The download was cancelled.';
}

class DownloadedUpdate {
  const DownloadedUpdate(this.file, this.fileName);

  final File file;

  /// The name the server (or the URL) gave the file; its extension says what
  /// kind of update it is.
  final String fileName;
}

/// Downloads an update to disk without holding it in memory.
///
/// An interrupted download — the app quit, the laptop slept, the network
/// dropped — resumes from where it stopped with a `Range` request, but only
/// when the server named a validator (`ETag` / `Last-Modified`) to send back in
/// `If-Range`: if the file changed in between, the server answers with the
/// whole new file instead of the tail of a different one.
class UpdateDownloader {
  UpdateDownloader(
    this._client, {
    this.connectTimeout = const Duration(seconds: 30),
    this.idleTimeout = const Duration(seconds: 60),
  });

  final http.Client _client;

  /// How long to wait for the server to start answering.
  final Duration connectTimeout;

  /// How long the transfer may go without receiving a byte.
  final Duration idleTimeout;

  /// Downloads [url] into [directory] and returns the finished file.
  ///
  /// [onProgress] gets the bytes received so far and the total, when known.
  /// [isCancelled] is polled between chunks.
  Future<DownloadedUpdate> download(
    Uri url, {
    required Directory directory,
    void Function(int received, int? total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    try {
      return await _download(
        url,
        directory: directory,
        onProgress: onProgress,
        isCancelled: isCancelled,
      );
    } on TimeoutException {
      throw const UpdateDownloadException(
        'The download server did not answer in time.',
      );
    } on http.ClientException catch (error) {
      throw UpdateDownloadException('The download failed: ${error.message}');
    } on IOException catch (error) {
      // Refused or reset connections, TLS failures, a full disk.
      throw UpdateDownloadException('The download failed: $error');
    }
  }

  Future<DownloadedUpdate> _download(
    Uri url, {
    required Directory directory,
    void Function(int received, int? total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    await directory.create(recursive: true);
    final separator = Platform.pathSeparator;
    final part = File('${directory.path}${separator}payload.part');
    final meta = File('${directory.path}${separator}payload.part.json');

    final resume = await _resumePoint(part, meta, url);
    final request = http.Request('GET', url)
      ..followRedirects = true
      ..maxRedirects = 8
      // A compressed body would not match the byte counts used below.
      ..headers['Accept-Encoding'] = 'identity';
    if (resume != null) {
      request.headers['Range'] = 'bytes=${resume.offset}-';
      request.headers['If-Range'] = resume.validator;
    }

    final response = await _client.send(request).timeout(connectTimeout);
    var offset = 0;
    int? total;
    switch (response.statusCode) {
      case 200:
        total = response.contentLength;
      case 206:
        final range = _parseContentRange(response.headers['content-range']);
        if (resume == null || range == null || range.start != resume.offset) {
          throw const UpdateDownloadException(
            'The server answered a resume request with the wrong range.',
          );
        }
        offset = resume.offset;
        total = range.total;
      case 416 when resume != null:
        // Nothing left to send from that offset: the saved part is either
        // complete or longer than the file, which only a fresh start tells.
        await response.stream.drain<void>();
        await _discardPart(part, meta);
        return _download(
          url,
          directory: directory,
          onProgress: onProgress,
          isCancelled: isCancelled,
        );
      default:
        await response.stream.drain<void>();
        throw UpdateDownloadException(
          'The download server answered ${response.statusCode}.',
        );
    }

    final validator =
        response.headers['etag'] ?? response.headers['last-modified'];
    await meta.writeAsString(
      jsonEncode({'url': url.toString(), 'validator': validator}),
    );

    final sink = part.openWrite(
      mode: offset > 0 ? FileMode.writeOnlyAppend : FileMode.writeOnly,
    );
    var received = offset;
    // Cancellation is also polled on a timer: on a slow or stalled connection
    // no chunk arrives to be checked between, and Cancel must still be prompt.
    final finished = Completer<void>();
    late final StreamSubscription<List<int>> subscription;
    Timer? poll;
    void cancelNow() {
      if (!finished.isCompleted) {
        finished.completeError(const UpdateDownloadCancelled());
      }
    }

    subscription = response.stream
        .timeout(idleTimeout)
        .listen(
          (chunk) {
            if (isCancelled?.call() ?? false) return cancelNow();
            sink.add(chunk);
            received += chunk.length;
            onProgress?.call(received, total);
          },
          onError: (Object error, StackTrace stack) {
            if (!finished.isCompleted) finished.completeError(error, stack);
          },
          onDone: () {
            if (!finished.isCompleted) finished.complete();
          },
          cancelOnError: true,
        );
    poll = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (isCancelled?.call() ?? false) cancelNow();
    });
    try {
      await finished.future;
    } on TimeoutException {
      throw const UpdateDownloadException(
        'The download stalled and was abandoned.',
      );
    } finally {
      poll.cancel();
      await subscription.cancel();
      await sink.close();
    }
    if (isCancelled?.call() ?? false) throw const UpdateDownloadCancelled();
    if (total != null && received != total) {
      throw UpdateDownloadException(
        'The download ended early ($received of $total bytes).',
      );
    }
    if (received == 0) {
      await _discardPart(part, meta);
      throw const UpdateDownloadException('The download was empty.');
    }

    final name =
        _fileNameFromDisposition(response.headers['content-disposition']) ??
        _fileNameFromUrl(url) ??
        'update';
    final target = File('${directory.path}$separator$name');
    if (await target.exists()) await target.delete();
    await part.rename(target.path);
    await _deleteQuietly(meta);
    return DownloadedUpdate(target, name);
  }

  /// Where a previous attempt at this exact URL stopped, if it can be resumed.
  Future<({int offset, String validator})?> _resumePoint(
    File part,
    File meta,
    Uri url,
  ) async {
    try {
      if (!await part.exists() || !await meta.exists()) return null;
      final saved = jsonDecode(await meta.readAsString());
      final validator = saved is Map ? saved['validator'] : null;
      if (saved is! Map ||
          saved['url'] != url.toString() ||
          validator is! String ||
          validator.isEmpty) {
        await _discardPart(part, meta);
        return null;
      }
      final length = await part.length();
      if (length == 0) return null;
      return (offset: length, validator: validator);
    } catch (_) {
      await _discardPart(part, meta);
      return null;
    }
  }

  static Future<void> _discardPart(File part, File meta) async {
    await _deleteQuietly(part);
    await _deleteQuietly(meta);
  }

  static Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  static final _contentRange = RegExp(r'^bytes\s+(\d+)-(\d+)/(\d+|\*)$');

  static ({int start, int? total})? _parseContentRange(String? header) {
    final match = _contentRange.firstMatch(header?.trim() ?? '');
    if (match == null) return null;
    return (
      start: int.parse(match.group(1)!),
      total: int.tryParse(match.group(3)!),
    );
  }

  static final _dispositionStar = RegExp(
    r"filename\*\s*=\s*(?:UTF-8|utf-8)''([^;]+)",
  );
  static final _dispositionPlain = RegExp(
    r'filename\s*=\s*(?:"([^"]+)"|([^;]+))',
  );

  static String? _fileNameFromDisposition(String? header) {
    if (header == null) return null;
    final star = _dispositionStar.firstMatch(header);
    if (star != null) {
      try {
        return _safeName(Uri.decodeComponent(star.group(1)!.trim()));
      } catch (_) {}
    }
    final plain = _dispositionPlain.firstMatch(header);
    return _safeName((plain?.group(1) ?? plain?.group(2))?.trim());
  }

  static String? _fileNameFromUrl(Uri url) {
    if (url.pathSegments.isEmpty) return null;
    try {
      return _safeName(Uri.decodeComponent(url.pathSegments.last));
    } catch (_) {
      return _safeName(url.pathSegments.last);
    }
  }

  /// A bare file name: never a path, and never one that could escape the
  /// download folder.
  static String? _safeName(String? raw) {
    if (raw == null) return null;
    final base = raw.split(RegExp(r'[\\/]')).last.trim();
    if (base.isEmpty || base == '.' || base == '..') return null;
    return base.replaceAll(RegExp(r'[\x00-\x1f<>:"|?*]'), '_');
  }
}
