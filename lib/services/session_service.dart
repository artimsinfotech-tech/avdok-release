import 'dart:convert';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

enum SessionDeviceType { mobile, tablet, laptop, desktop, web, unknown }

class UserSession {
  final String id;
  final String? ip;
  final String deviceName;
  final SessionDeviceType deviceType;
  final DateTime createdAt;
  final DateTime lastActiveAt;
  final bool isCurrent;

  /// Every session of this device, [id] included. Signing the device out
  /// revokes all of them so older logins don't resurface as new rows.
  final List<String> sessionIds;

  /// Filled in after the list loads; null while pending or when unknown.
  final String? location;

  const UserSession({
    required this.id,
    required this.ip,
    required this.deviceName,
    required this.deviceType,
    required this.createdAt,
    required this.lastActiveAt,
    required this.isCurrent,
    List<String>? sessionIds,
    this.location,
  }) : sessionIds = sessionIds ?? const [];

  UserSession withSessionIds(List<String> ids) => UserSession(
    id: id,
    ip: ip,
    deviceName: deviceName,
    deviceType: deviceType,
    createdAt: createdAt,
    lastActiveAt: lastActiveAt,
    isCurrent: isCurrent,
    sessionIds: ids,
    location: location,
  );

  UserSession withLocation(String? location) => UserSession(
    id: id,
    ip: ip,
    deviceName: deviceName,
    deviceType: deviceType,
    createdAt: createdAt,
    lastActiveAt: lastActiveAt,
    isCurrent: isCurrent,
    sessionIds: sessionIds,
    location: location,
  );

  factory UserSession.fromRow(Map<String, dynamic> row) {
    final registeredName = row['device_name'] as String?;
    final parsed = registeredName == null
        ? SessionService.describeUserAgent(row['user_agent'] as String?)
        : null;
    return UserSession(
      id: row['session_id'] as String,
      ip: row['ip'] as String?,
      deviceName: registeredName ?? parsed!.name,
      deviceType: registeredName != null
          ? SessionService._typeFromName(row['device_type'] as String?)
          : parsed!.type,
      createdAt: DateTime.parse(row['created_at'] as String).toLocal(),
      lastActiveAt: DateTime.parse(row['last_active_at'] as String).toLocal(),
      isCurrent: row['is_current'] == true,
      sessionIds: [row['session_id'] as String],
    );
  }

  /// Same device = same name and type (unregistered "Avdok app" logins carry no
  /// name, so those also split by IP rather than merging different devices).
  String get deviceKey => deviceType == SessionDeviceType.unknown
      ? '$deviceName|$ip'
      : '$deviceName|${deviceType.name}';
}

class SessionService {
  static final SupabaseClient _client = Supabase.instance.client;

  /// IP → "City, Region, Country" (null = looked up, nothing found).
  static final Map<String, String?> _locationCache = {};

  /// Lists the signed-in user's live sessions, current device first, and
  /// resolves each IP to a place name where it can.
  static Future<List<UserSession>> fetchSessions() async {
    final rows = await _client.rpc('list_my_sessions') as List<dynamic>;
    final all = rows
        .map((r) => UserSession.fromRow(Map<String, dynamic>.from(r as Map)))
        .toList();

    // The RPC returns the current session first, then newest activity first,
    // so the first row seen per device is the one to show.
    final byDevice = <String, UserSession>{};
    final idsByDevice = <String, List<String>>{};
    for (final s in all) {
      byDevice.putIfAbsent(s.deviceKey, () => s);
      (idsByDevice[s.deviceKey] ??= []).add(s.id);
    }
    final sessions = [
      for (final e in byDevice.entries)
        e.value.withSessionIds(idsByDevice[e.key]!),
    ];

    final ips = sessions.map((s) => s.ip).whereType<String>().toSet();
    await Future.wait(ips.map(_resolveLocation));
    return [for (final s in sessions) s.withLocation(_locationCache[s.ip])];
  }

  /// Signs another device out by revoking every session it holds.
  static Future<void> revokeDevice(UserSession device) async {
    for (final id in device.sessionIds) {
      await _client.rpc('revoke_my_session', params: {'p_session_id': id});
    }
  }

  /// Records this device's name/type against the current session. Native
  /// builds only send a generic "Dart/x.y" user agent, so without this the
  /// sessions list could not tell an iPhone from a Windows PC. Best effort.
  static Future<void> registerCurrentDevice() async {
    try {
      if (_client.auth.currentSession == null || kIsWeb) return;
      final info = await _describeThisDevice();
      if (info == null) return;
      await _client.rpc(
        'register_session_device',
        params: {
          'p_device_name': info.name,
          'p_device_type': info.type.name,
          'p_platform': info.platform,
        },
      );
    } catch (e) {
      debugPrint('registerCurrentDevice failed: $e');
    }
  }

  static Future<({String name, SessionDeviceType type, String platform})?>
  _describeThisDevice() async {
    final plugin = DeviceInfoPlugin();
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        final a = await plugin.androidInfo;
        final maker = a.manufacturer.isEmpty
            ? ''
            : '${a.manufacturer[0].toUpperCase()}${a.manufacturer.substring(1)} ';
        return (
          name: '$maker${a.model}'.trim(),
          type: SessionDeviceType.mobile,
          platform: 'Android ${a.version.release}',
        );
      case TargetPlatform.iOS:
        final i = await plugin.iosInfo;
        final isPad = i.model.toLowerCase().contains('ipad');
        return (
          name: i.name.isNotEmpty ? i.name : i.model,
          type: isPad ? SessionDeviceType.tablet : SessionDeviceType.mobile,
          platform: '${i.systemName} ${i.systemVersion}',
        );
      case TargetPlatform.macOS:
        final m = await plugin.macOsInfo;
        final isLaptop = m.model.toLowerCase().contains('book');
        return (
          name: m.computerName.isNotEmpty ? m.computerName : m.model,
          type: isLaptop ? SessionDeviceType.laptop : SessionDeviceType.desktop,
          platform: 'macOS ${m.majorVersion}.${m.minorVersion}',
        );
      case TargetPlatform.windows:
        final w = await plugin.windowsInfo;
        return (
          name: w.computerName,
          type: SessionDeviceType.desktop,
          platform: 'Windows',
        );
      case TargetPlatform.linux:
        final l = await plugin.linuxInfo;
        return (
          name: l.prettyName,
          type: SessionDeviceType.desktop,
          platform: 'Linux',
        );
      case TargetPlatform.fuchsia:
        return null;
    }
  }

  // ─── User-agent parsing (browser sessions) ───

  static ({String name, SessionDeviceType type}) describeUserAgent(String? ua) {
    if (ua == null || ua.isEmpty) {
      return (name: 'Unknown device', type: SessionDeviceType.unknown);
    }
    // Native builds that never registered a device name.
    if (ua.startsWith('Dart/')) {
      return (
        name: 'Avdok app (older sign-in)',
        type: SessionDeviceType.unknown,
      );
    }

    final String os;
    SessionDeviceType type = SessionDeviceType.desktop;
    if (ua.contains('iPhone')) {
      os = 'iPhone';
      type = SessionDeviceType.mobile;
    } else if (ua.contains('iPad')) {
      os = 'iPad';
      type = SessionDeviceType.tablet;
    } else if (ua.contains('Android')) {
      os = 'Android';
      type = ua.contains('Mobile')
          ? SessionDeviceType.mobile
          : SessionDeviceType.tablet;
    } else if (ua.contains('Windows')) {
      os = 'Windows';
    } else if (ua.contains('Mac OS X') || ua.contains('Macintosh')) {
      os = 'macOS';
    } else if (ua.contains('CrOS')) {
      os = 'ChromeOS';
    } else if (ua.contains('Linux')) {
      os = 'Linux';
    } else {
      os = 'Unknown OS';
    }

    // Order matters: Edge/Opera UAs also contain "Chrome" and "Safari".
    final String browser;
    if (ua.contains('Edg/') || ua.contains('EdgA/') || ua.contains('EdgiOS/')) {
      browser = 'Edge';
    } else if (ua.contains('OPR/')) {
      browser = 'Opera';
    } else if (ua.contains('Firefox/') || ua.contains('FxiOS/')) {
      browser = 'Firefox';
    } else if (ua.contains('Chrome/') || ua.contains('CriOS/')) {
      browser = 'Chrome';
    } else if (ua.contains('Safari/')) {
      browser = 'Safari';
    } else {
      browser = 'Browser';
    }

    return (name: '$browser on $os', type: type);
  }

  static SessionDeviceType _typeFromName(String? name) {
    for (final t in SessionDeviceType.values) {
      if (t.name == name) return t;
    }
    return SessionDeviceType.unknown;
  }

  // ─── IP → location ───

  static bool _isPublicIp(String ip) {
    if (ip.contains(':')) {
      final v = ip.toLowerCase();
      return v != '::1' &&
          !v.startsWith('fe80') &&
          !v.startsWith('fc') &&
          !v.startsWith('fd');
    }
    final p = ip.split('.').map(int.tryParse).toList();
    if (p.length != 4 || p.contains(null)) return false;
    final a = p[0]!, b = p[1]!;
    return !(a == 10 ||
        a == 127 ||
        (a == 169 && b == 254) ||
        (a == 172 && b >= 16 && b <= 31) ||
        (a == 192 && b == 168));
  }

  static Future<void> _resolveLocation(String ip) async {
    if (_locationCache.containsKey(ip)) return;
    if (!_isPublicIp(ip)) {
      _locationCache[ip] = null;
      return;
    }
    try {
      final res = await http
          .get(
            Uri.https('ipwho.is', '/$ip', {
              'fields': 'success,city,region,country',
            }),
          )
          .timeout(const Duration(seconds: 5));
      if (res.statusCode != 200) return; // transient — retry on next load
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      if (body['success'] != true) {
        _locationCache[ip] = null;
        return;
      }
      final parts = <String>[];
      for (final key in ['city', 'region', 'country']) {
        final v = (body[key] as String?)?.trim();
        if (v != null && v.isNotEmpty && !parts.contains(v)) parts.add(v);
      }
      _locationCache[ip] = parts.isEmpty ? null : parts.join(', ');
    } catch (e) {
      debugPrint('IP location lookup failed: $e');
    }
  }
}
