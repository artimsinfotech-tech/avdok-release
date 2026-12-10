import 'dart:convert';
import 'dart:io' show HttpDate;

import 'package:http/http.dart' as http;

/// India Standard Time (UTC+05:30, no daylight saving) — the single clock the
/// whole app uses for attendance.
///
/// Avdok is an India-only app, so attendance never depends on the device's
/// timezone or on the employee's location. The real UTC instant is read from
/// Google (the `Date` header of a tiny request, with two fallbacks) and the
/// IST wall clock is derived from it. If the network is unreachable the
/// device clock is used as-is, still converted to IST.
class IstTime {
  IstTime._();

  static const Duration offset = Duration(hours: 5, minutes: 30);

  /// Real UTC instant minus this device's clock. Non-zero when the device
  /// clock is wrong or was changed.
  static Duration _skew = Duration.zero;
  static DateTime? _lastSync;
  static Future<bool>? _inFlight;

  /// Whether a remote clock has been read at least once this session.
  static bool get isSynced => _lastSync != null;

  /// The real current UTC instant, corrected for a wrong device clock.
  static DateTime get utcNow => DateTime.now().toUtc().add(_skew);

  /// The current IST wall clock (unflagged, so `.hour`, `.minute` and
  /// `.weekday` line up with the IST working-day configuration).
  static DateTime get now => toIst(utcNow);

  /// Today's date in IST at 00:00 (unflagged).
  static DateTime get today {
    final n = now;
    return DateTime(n.year, n.month, n.day);
  }

  /// Converts any instant — UTC- or local-flagged — to the IST wall clock.
  static DateTime toIst(DateTime dt) {
    final ist = dt.toUtc().add(offset);
    return DateTime(
      ist.year,
      ist.month,
      ist.day,
      ist.hour,
      ist.minute,
      ist.second,
      ist.millisecond,
    );
  }

  /// Syncs the clock against Google. Safe to call often: concurrent calls
  /// share one request and a recent successful sync is reused unless
  /// [force] is set. Returns whether the clock is now synced.
  static Future<bool> sync({bool force = false}) {
    final last = _lastSync;
    if (!force &&
        last != null &&
        DateTime.now().difference(last) < const Duration(minutes: 10)) {
      return Future.value(true);
    }
    return _inFlight ??= _doSync().whenComplete(() => _inFlight = null);
  }

  static Future<bool> _doSync() async {
    final sentAt = DateTime.now().toUtc();
    final remoteUtc = await _fetchRemoteUtc();
    if (remoteUtc == null) return false;
    // Compare against the midpoint of the request so latency does not skew it.
    final receivedAt = DateTime.now().toUtc();
    final localAtResponse = sentAt.add(receivedAt.difference(sentAt) ~/ 2);
    _skew = remoteUtc.difference(localAtResponse);
    _lastSync = DateTime.now();
    return true;
  }

  static Future<DateTime?> _fetchRemoteUtc() async {
    const sources = <(String, String?)>[
      // Empty 204 response, highly available — read from the `Date` header.
      ('https://www.google.com/generate_204', null),
      ('https://timeapi.io/api/Time/current/zone?timeZone=Etc/UTC', 'dateTime'),
      ('https://worldtimeapi.org/api/timezone/Etc/UTC', 'utc_datetime'),
    ];

    for (final (url, field) in sources) {
      try {
        final response = await http
            .get(Uri.parse(url))
            .timeout(const Duration(seconds: 5));

        if (field != null && response.statusCode == 200) {
          final body = jsonDecode(response.body);
          if (body is Map<String, dynamic>) {
            final parsed = _parseAsUtc(body[field] as String?);
            if (parsed != null) return parsed;
          }
        }

        final headerDate = response.headers['date'];
        if (headerDate != null) {
          try {
            return HttpDate.parse(headerDate).toUtc();
          } catch (_) {
            // Malformed header — fall through to the next source.
          }
        }
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  /// Parses a timestamp that represents UTC. Values without a timezone suffix
  /// are treated as UTC rather than as device-local time.
  static DateTime? _parseAsUtc(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return null;
    if (parsed.isUtc) return parsed;
    return DateTime.utc(
      parsed.year,
      parsed.month,
      parsed.day,
      parsed.hour,
      parsed.minute,
      parsed.second,
      parsed.millisecond,
    );
  }
}
