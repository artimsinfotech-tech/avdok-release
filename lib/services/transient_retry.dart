import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// True for a failure that is the network's fault (dropped connection, DNS,
/// timeout, Supabase auth retryable fetch) rather than something the server
/// decided (RLS, constraint, trigger). Those are worth retrying and are shown
/// to the user as a connectivity problem.
bool isTransientNetworkError(Object e) {
  if (e is TimeoutException) return true;
  if (e is PostgrestException || e is StorageException) {
    // A real answer from the server, not a connectivity problem.
    return false;
  }
  final type = e.runtimeType.toString();
  if (type.contains('SocketException') ||
      type.contains('ClientException') ||
      type.contains('HandshakeException') ||
      type.contains('AuthRetryableFetchException') ||
      type.contains('TlsException')) {
    return true;
  }
  final text = e.toString();
  return text.contains('Failed host lookup') ||
      text.contains('Connection reset') ||
      text.contains('Connection closed') ||
      text.contains('Connection refused') ||
      text.contains('Network is unreachable');
}

/// Runs [op], retrying up to [attempts] times in total when it fails for a
/// transient network reason. Only wrap operations that are safe to repeat
/// (updates by id, reads) — never a bare insert.
Future<T> retryTransient<T>(
  Future<T> Function() op, {
  int attempts = 3,
  Duration delay = const Duration(milliseconds: 600),
}) async {
  for (var attempt = 1; ; attempt++) {
    try {
      return await op();
    } catch (e) {
      if (attempt >= attempts || !isTransientNetworkError(e)) rethrow;
      debugPrint('Retrying after transient error (attempt $attempt): $e');
      await Future<void>.delayed(delay * attempt);
    }
  }
}
