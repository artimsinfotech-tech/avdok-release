import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:avdok/services/auth_services.dart';
import 'package:avdok/services/globals.dart';
import 'package:avdok/services/drive_browser_auth_common.dart';
import 'drive_browser_auth_web.dart'
    if (dart.library.io) 'drive_browser_auth_io.dart'
    as drive_browser;

import 'package:avdok/services/supabase_storage_service.dart';
import 'package:avdok/services/google_auth_config.dart';

/// Which slice of a connected user's Google Drive is being browsed.
enum DriveView { myDrive, sharedWithMe, bin }

/// How a Drive connection is established on this platform.
///
///  * [native]   – google_sign_in plugin (Android/iOS).
///  * [browser]  – system-browser OAuth round-trip: loopback PKCE on desktop,
///                 popup implicit flow on web ([drive_browser]).
enum _DriveConnectRoute { native, browser }

/// A Google Drive account connected to Avdok.
///
/// Only non-secret metadata and the last-known quota snapshot are shown;
/// access tokens live in memory only. On desktop a Supabase session refresh
/// token is kept firm-level (see [GoogleDriveService._supabaseTable]) so
/// accounts reconnect silently forever after the first consent.
class DriveAccount {
  final String email;
  final String name;
  final String? photoUrl;

  /// Total quota in bytes. `0` means unknown or unlimited storage.
  final double totalBytes;
  final double usedBytes;
  final DateTime updatedAt;

  /// Firm members granted access to this Drive account. Each entry is
  /// `{'user_id': <app user id>, 'type': 'viewer' | 'editor'}`. Persisted in
  /// the `drive_connections.permissions` jsonb column.
  final List<Map<String, String>> permissions;

  const DriveAccount({
    required this.email,
    required this.name,
    this.photoUrl,
    this.totalBytes = 0,
    this.usedBytes = 0,
    required this.updatedAt,
    this.permissions = const [],
  });

  /// Bytes still available. Infinity when the quota is unknown/unlimited.
  double get freeBytes =>
      totalBytes <= 0 ? double.infinity : (totalBytes - usedBytes);

  /// Usage ratio clamped to 0..1, or null when the quota is unlimited.
  double? get usageFraction =>
      totalBytes <= 0 ? null : (usedBytes / totalBytes).clamp(0.0, 1.0);

  /// Permission type (`'viewer'` / `'editor'`) granted to the app user
  /// [userId] on this account, or null when they have no entry at all.
  ///
  /// Older entries may store the Supabase auth user id instead of the
  /// `users` row id — the permissions dialog tolerates both when
  /// pre-selecting, so the read side accepts either form to match.
  String? permissionFor(String? userId) {
    if (userId == null || userId.isEmpty) return null;
    return permissionForAny([userId]);
  }

  /// Same as [permissionFor], but matches against every supplied identity
  /// (e.g. the `users` row id and the Supabase auth user id).
  String? permissionForAny(List<String?> userIds) {
    final ids = userIds.whereType<String>().toSet();
    if (ids.isEmpty) return null;
    for (final p in permissions) {
      final storedId = p['user_id'];
      if (storedId != null && ids.contains(storedId)) {
        return p['type'] == 'editor' ? 'editor' : 'viewer';
      }
    }
    return null;
  }

  /// Whether [userId] may modify files inside this Drive account.
  bool canEditUser(String? userId) => permissionFor(userId) == 'editor';

  DriveAccount copyWith({
    String? name,
    String? photoUrl,
    double? totalBytes,
    double? usedBytes,
    DateTime? updatedAt,
    List<Map<String, String>>? permissions,
  }) {
    return DriveAccount(
      email: email,
      name: name ?? this.name,
      photoUrl: photoUrl ?? this.photoUrl,
      totalBytes: totalBytes ?? this.totalBytes,
      usedBytes: usedBytes ?? this.usedBytes,
      updatedAt: updatedAt ?? this.updatedAt,
      permissions: permissions ?? this.permissions,
    );
  }

  Map<String, dynamic> toJson() => {
    'email': email,
    'name': name,
    'photo_url': photoUrl,
    'total_bytes': totalBytes,
    'used_bytes': usedBytes,
    'updated_at': updatedAt.toIso8601String(),
    'permissions': permissions,
  };

  factory DriveAccount.fromJson(Map<String, dynamic> json) {
    return DriveAccount(
      email: json['email'] as String? ?? '',
      name: json['name'] as String? ?? '',
      photoUrl: json['photo_url'] as String?,
      totalBytes: (json['total_bytes'] as num?)?.toDouble() ?? 0,
      usedBytes: (json['used_bytes'] as num?)?.toDouble() ?? 0,
      updatedAt:
          DateTime.tryParse(json['updated_at'] as String? ?? '') ??
          DateTime.now(),
      permissions: parsePermissions(json['permissions']),
    );
  }

  /// Lenient parse of the `permissions` jsonb value coming from Supabase or
  /// realtime payloads: keeps only entries with a user id and normalizes the
  /// type to `viewer` / `editor` (anything else — including legacy `manager`
  /// — becomes viewer).
  static List<Map<String, String>> parsePermissions(Object? raw) {
    List<dynamic>? list;
    if (raw is List) {
      list = raw;
    } else if (raw is String && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) list = decoded;
      } catch (_) {}
    }
    if (list == null) return const [];
    final parsed = <Map<String, String>>[];
    for (final entry in list) {
      if (entry is! Map) continue;
      final userId = entry['user_id']?.toString() ?? '';
      if (userId.isEmpty) continue;
      parsed.add({
        'user_id': userId,
        'type': entry['type']?.toString() == 'editor' ? 'editor' : 'viewer',
      });
    }
    return List.unmodifiable(parsed);
  }
}

/// A file or folder returned by the Drive API.
class DriveFile {
  final String id;
  final String name;
  final String mimeType;
  final bool isFolder;
  final double sizeBytes;
  final DateTime modifiedTime;
  final bool trashed;

  /// Web view link (opens the file on drive.google.com).
  final String? webViewLink;
  final String? thumbnailLink;
  final String? ownerName;

  const DriveFile({
    required this.id,
    required this.name,
    required this.mimeType,
    required this.isFolder,
    required this.sizeBytes,
    required this.modifiedTime,
    this.trashed = false,
    this.webViewLink,
    this.thumbnailLink,
    this.ownerName,
  });

  static const String folderMime = 'application/vnd.google-apps.folder';

  factory DriveFile.fromJson(Map<String, dynamic> json) {
    final mime = json['mimeType'] as String? ?? '';
    final size =
        double.tryParse('${json['size'] ?? ''}') ??
        double.tryParse('${json['quotaBytesUsed'] ?? ''}') ??
        0;
    return DriveFile(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? 'Untitled',
      mimeType: mime,
      isFolder: mime == folderMime,
      sizeBytes: size,
      modifiedTime:
          DateTime.tryParse(json['modifiedTime'] as String? ?? '')?.toLocal() ??
          DateTime.now(),
      trashed: json['trashed'] as bool? ?? false,
      webViewLink: json['webViewLink'] as String?,
      thumbnailLink: json['thumbnailLink'] as String?,
      ownerName: _firstOwnerName(json['owners'] as List<dynamic>?),
    );
  }

  static String? _firstOwnerName(List<dynamic>? owners) {
    if (owners == null || owners.isEmpty) return null;
    final first = owners.first;
    if (first is Map<String, dynamic>) {
      return first['displayName'] as String?;
    }
    return null;
  }
}

/// Thrown for every recoverable Google Drive failure.
class DriveException implements Exception {
  final String message;

  /// True when the account's OAuth grant/token must be refreshed by running
  /// an interactive flow again ([GoogleDriveService.reconnectAccount]).
  final bool needsReauth;

  /// True when the user dismissed the sign-in — callers should stay silent.
  final bool cancelled;

  /// HTTP status of the failed Drive API call, when applicable. A 403 here
  /// almost always means a project-level configuration problem (Drive API
  /// disabled, or the drive scope was not granted).
  final int? statusCode;

  const DriveException(
    this.message, {
    this.needsReauth = false,
    this.cancelled = false,
    this.statusCode,
  });

  /// Role-aware user-facing copy for this failure.
  ///
  /// When the account needs an interactive reconnect, or Drive access was
  /// denied at project level (403), only firm admins can actually fix it.
  /// Everyone else gets actionable "contact your firm admin" wording instead
  /// of sign-in or configuration instructions they cannot act on.
  String friendlyMessage({required bool isDriveAdmin}) {
    if (isDriveAdmin || (!needsReauth && statusCode != 403)) return message;
    return 'There is a problem connecting to Google Drive. '
        'Please contact your firm admin.';
  }

  @override
  String toString() => message;
}

/// Connects Avdok to one or more Google Drive accounts and browses their
/// files, on every platform the app ships for:
///
///  * **Android / iOS** – native Google Sign-In session + Drive scope grant.
///  * **Windows / macOS / Linux** – the same Supabase browser OAuth round trip
///    as "Sign in with Google" (bridge page + deep link), but requesting the
///    Drive scope. The Google tokens come back as the session's
///    `provider_token`; the session's refresh token is stored firm-level in
///    Supabase ([GoogleDriveService._supabaseTable]) so ANY member of the
///    firm can later mint fresh access tokens silently. No separate Google
///    OAuth client is needed.
///  * **Web** – popup implicit flow through `/oauth_callback.html`
///    ("Web application" client, [GoogleAuthConfig.webClientId]); tokens live
///    about an hour, matching the native mobile behaviour.
class GoogleDriveService {
  GoogleDriveService._();
  static final GoogleDriveService instance = GoogleDriveService._();

  /// Master switch for the whole Google Drive feature. All service code,
  /// models and screens stay in place, but every UI entry point (File
  /// Manager sidebar section, More-page card, sidebar storage tag) hides
  /// itself while this is false. Flip to `true` to bring the feature back
  /// in a later release.
  static const bool featureEnabled = false;

  /// Per-file Drive scope ([drive.file]) — the app can only see and manage
  /// files **it created itself** (uploads and folders made in-app). This is
  /// Google's narrowest file scope and the least privileged option.
  ///
  /// Consequences to keep in mind:
  ///  * `files.list` only ever returns Avdok-created files, so pre-existing
  ///    Drive content and the "Shared with me" / bin views are effectively
  ///    empty. Granting access to files the app did NOT create would require
  ///    the Google Picker API (`drive.file` supports picker-returned files).
  ///  * The `about` quota endpoint is account-level and still works.
  ///  * Tokens minted from an existing `auth/drive` refresh token keep the
  ///    broader scope until the account is reconnected with this one.
  static const String _driveScope =
      'https://www.googleapis.com/auth/drive.file';

  /// Scope bundle for browser flows: Drive plus profile access so the app can
  /// resolve the signed-in account's email/name/avatar itself.
  static const String _browserScope =
      '$_driveScope openid https://www.googleapis.com/auth/userinfo.profile '
      'https://www.googleapis.com/auth/userinfo.email';

  /// Supabase table holding the firm-level Drive connections. Only firm
  /// admins may create/remove rows; every active member of the firm can read
  /// them and update them (token rotation + quota snapshots).
  static const String _supabaseTable = 'drive_connections';

  /// Safety margin subtracted from real token expiry.
  static const Duration _tokenSafetyMargin = Duration(seconds: 60);

  static const int _maxPagesPerRequest = 5;

  /// Connected accounts of this firm (loaded from Supabase).
  final List<DriveAccount> accounts = [];

  /// Email of the last account authorized in this session, if any.
  String? activeEmail;

  /// Bumped whenever the set of firm-connected accounts changes (connect,
  /// disconnect, or a fresh [loadSavedAccounts]) so UI outside the File
  /// Manager — e.g. the sidebar storage card — can react without polling.
  final ValueNotifier<int> accountsRevision = ValueNotifier<int>(0);

  /// Cached access tokens per email — memory only, never persisted.
  final Map<String, ({String token, DateTime expiresAt})> _tokens = {};

  /// Stored Supabase session refresh tokens per email, loaded from the
  /// firm's [drive_connections] rows. These are what let EVERY member of the
  /// firm silently mint fresh Drive access tokens on desktop.
  final Map<String, String> _storedRefreshTokens = {};

  _DriveConnectRoute get _connectRoute {
    // Native sign-in wins where the plugin supports it (Android/iOS); every
    // other platform goes through the browser round-trip.
    if (AuthService.usesNativeGoogleSignIn && GoogleAuthConfig.isConfigured) {
      return _DriveConnectRoute.native;
    }
    return _DriveConnectRoute.browser;
  }

  // ── Account registry ─────────────────────────────────────────────────────

  /// The active firm id, resolved the same way every other service in the app
  /// does: prefer the loaded firm row, fall back to the signed-in user's
  /// membership.
  String? get _firmId => Globals.firmDetails?.id ?? Globals.userDetails?.firmId;

  /// Whether the app currently holds any Supabase session.
  ///
  /// The rest of the UI renders from Drift/Globals caches, so a dead auth
  /// session goes unnoticed until something WRITES to Supabase — which is
  /// exactly what persisting a firm-wide Drive connection does. Without a
  /// live session such writes travel with the anon key and RLS rejects them
  /// with a confusing "row-level security" error.
  bool get hasLiveSession =>
      Supabase.instance.client.auth.currentSession != null;

  /// The fetch currently running, if any. Overlapping callers (page init +
  /// panel init + app resume) JOIN it instead of racing — but it is cleared
  /// the moment it settles, so the very next call starts a fresh read.
  /// Results are never memoized and refresh requests are never dropped.
  Future<void>? _accountsFetch;

  /// Loads the firm's connected Drive accounts from Supabase so every member
  /// of the firm can browse them — not just whoever connected the account.
  ///
  /// ALWAYS re-reads the table. Supabase realtime does not replay events that
  /// were missed while the socket was down (backgrounded app, network blip),
  /// so a stale permissions snapshot can only be healed by an explicit fetch.
  Future<void> loadSavedAccounts() {
    final inFlight = _accountsFetch;
    if (inFlight != null) return inFlight;
    final fetch = _loadSavedAccountsUnchecked().whenComplete(() {
      _accountsFetch = null;
    });
    _accountsFetch = fetch;
    return fetch;
  }

  Future<void> _loadSavedAccountsUnchecked() async {
    final firmId = _firmId;
    if (firmId == null) {
      // Signed out or no firm context — drop any live subscription.
      stopRealtime();
      accounts.clear();
      _storedRefreshTokens.clear();
      accountsRevision.value++;
      return;
    }
    try {
      final rows = await Supabase.instance.client
          .from(_supabaseTable)
          .select()
          .eq('firm_id', firmId)
          .eq('row_deleted', false);
      accounts.clear();
      _storedRefreshTokens.clear();
      for (final row in rows) {
        final email = row['email'] as String? ?? '';
        if (email.isEmpty) continue;
        accounts.add(
          DriveAccount(
            email: email,
            name: row['name'] as String? ?? '',
            photoUrl: row['photo_url'] as String?,
            totalBytes: (row['total_bytes'] as num?)?.toDouble() ?? 0,
            usedBytes: (row['used_bytes'] as num?)?.toDouble() ?? 0,
            updatedAt:
                DateTime.tryParse(row['updated_at'] as String? ?? '') ??
                DateTime.now(),
            permissions: DriveAccount.parsePermissions(row['permissions']),
          ),
        );
        final refreshToken = row['refresh_token'] as String?;
        if (refreshToken != null && refreshToken.isNotEmpty) {
          _storedRefreshTokens[email] = refreshToken;
        }
        final googleRefreshToken = row['google_refresh_token'] as String?;
        if (googleRefreshToken != null && googleRefreshToken.isNotEmpty) {
          _storedGoogleRefreshTokens[email] = googleRefreshToken;
        }
      }
      accountsRevision.value++;
      // Stay in sync with connects / quota changes / removals made by any
      // other firm member.
      startRealtime();
    } catch (e) {
      debugPrint('GoogleDriveService.loadSavedAccounts failed: $e');
    }
  }

  /// Writes this connection back to Supabase so it stays available to the
  /// WHOLE firm.
  ///
  ///  * [insertIfMissing] — admin connect flow: upserts the row (RLS allows
  ///    only firm admins to create rows). A null refresh token never clears
  ///    an existing one (native mobile connects carry no refresh token, and
  ///    they must not wipe the desktop-stored one). Failures here THROW so
  ///    the connect flow can surface them — a silent failure would leave the
  ///    connection device-local only.
  ///  * otherwise — pure update, used by quota refreshes and token rotations.
  ///    Every firm member may do this: Google rotates the refresh token on
  ///    each use, so whoever refreshed MUST write the new one back or the
  ///    next member cannot mint access tokens. Failures are non-fatal — the
  ///    in-memory copy keeps the caller working.
  Future<void> _persistConnectionToSupabase(
    DriveAccount account, {
    bool insertIfMissing = false,
    String? googleRefreshToken,
  }) async {
    final firmId = _firmId;
    if (firmId == null) {
      debugPrint('GoogleDriveService: no firm id — cannot persist connection');
      if (insertIfMissing) {
        throw const DriveException(
          'Connected to Google Drive, but saving it for your firm failed. '
          'Please try again.',
        );
      }
      return;
    }

    // An absent or expired session turns this into an anonymous request,
    // which RLS rejects (42501). Try to restore it once, then fail with a
    // reason the user can actually act on instead of a generic retry hint.
    var session = Supabase.instance.client.auth.currentSession;
    if (session != null && session.isExpired) {
      try {
        await Supabase.instance.client.auth.refreshSession(
          session.refreshToken,
        );
        session = Supabase.instance.client.auth.currentSession;
      } catch (e) {
        debugPrint('GoogleDriveService: session refresh failed: $e');
      }
    }
    if (session == null) {
      debugPrint(
        'GoogleDriveService: no live Supabase session — refusing anonymous '
        'write to $_supabaseTable',
      );
      if (insertIfMissing) {
        throw const DriveException(
          'Your session has expired. Please sign out, sign back in, and '
          'connect Google Drive again.',
        );
      }
      return;
    }

    final userId = Globals.userDetails?.id;
    final payload = <String, dynamic>{
      'name': account.name,
      'photo_url': account.photoUrl,
      'total_bytes': account.totalBytes,
      'used_bytes': account.usedBytes,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
      'connected_by': ?userId,
    };
    final refreshToken = _storedRefreshTokens[account.email];
    if (refreshToken != null) payload['refresh_token'] = refreshToken;
    if (googleRefreshToken != null && googleRefreshToken.isNotEmpty) {
      payload['google_refresh_token'] = googleRefreshToken;
    }
    try {
      final table = Supabase.instance.client.from(_supabaseTable);
      if (insertIfMissing) {
        payload
          ..['firm_id'] = firmId
          ..['email'] = account.email;
        await table.upsert(payload, onConflict: 'firm_id,email');
      } else {
        await table
            .update(payload)
            .eq('firm_id', firmId)
            .eq('email', account.email);
      }
    } on DriveException {
      rethrow;
    } catch (e) {
      debugPrint('GoogleDriveService: persisting connection failed: $e');
      // Row creation is part of the admin connect contract — a failure here
      // means the account would exist only on this device. Surface it.
      if (insertIfMissing) {
        // 42501 with no session left means the write went out anonymously.
        if (!hasLiveSession) {
          throw const DriveException(
            'Your session has expired. Please sign out, sign back in, and '
            'connect Google Drive again.',
          );
        }
        throw const DriveException(
          'Connected to Google Drive, but saving it for your firm failed. '
          'Please try again.',
        );
      }
    }
  }

  void _upsert(DriveAccount account) {
    final index = accounts.indexWhere((a) => a.email == account.email);
    if (index >= 0) {
      accounts[index] = account;
    } else {
      accounts.add(account);
      // A new connection appeared — let listeners (sidebar badge) know.
      // Quota refreshes on existing accounts intentionally do not bump.
      accountsRevision.value++;
    }
  }

  DriveAccount? accountFor(String email) {
    for (final a in accounts) {
      if (a.email.toLowerCase() == email.toLowerCase()) return a;
    }
    return null;
  }

  // ── Per-user Drive permissions ────────────────────────────────────────

  /// Firm admins manage the connections themselves, so they may do everything
  /// in Drive regardless of the per-account permission list.
  bool get isDriveAdmin =>
      Globals.userDetails?.admin == true ||
      Globals.userDetails?.adminAdvocate == true;

  /// Every identity string the signed-in user may be referenced by in a
  /// `permissions` entry: the `users` row id (what the dialog writes) and,
  /// as a legacy fallback, the Supabase auth user id (what older rows may
  /// store). Empty when nobody is signed in.
  static List<String?> get currentUserIdentities => [
    Globals.userDetails?.id,
    Globals.userDetails?.userId,
  ];

  /// The signed-in user's permission type for the Drive account [email]:
  /// `'editor'`, `'viewer'`, or null when they were never granted access.
  String? drivePermissionFor(String? email) {
    if (isDriveAdmin) return 'editor';
    if (email == null || email.isEmpty) return null;
    return accountFor(email)?.permissionForAny(currentUserIdentities);
  }

  /// Whether the signed-in user may modify files in the Drive account [email]
  /// (rename, move to trash, upload, create folder). Admins always can.
  bool canEditDrive(String? email) => drivePermissionFor(email) == 'editor';

  /// Trash is a destructive surface (restore / delete-forever), so it is
  /// visible to editors and admins only — plain viewers never see it.
  bool canManageTrash(String? email) => canEditDrive(email);

  /// Whether the signed-in user should see the Drive section at all. Admins
  /// always can; everyone else needs at least one permission entry (viewer or
  /// editor) on any connected account — a blank permission list grants no
  /// access whatsoever.
  bool get hasDriveAccess =>
      isDriveAdmin ||
      accounts.any((a) => a.permissionForAny(currentUserIdentities) != null);

  // ── Realtime sync ────────────────────────────────────────────────────────

  /// Live subscription to this firm's rows in [_supabaseTable].
  RealtimeChannel? _realtimeChannel;
  String? _realtimeFirmId;

  /// Subscribes to live INSERT/UPDATE/DELETE events on [drive_connections]
  /// for this firm, so connections made, refreshed, or removed by ANY firm
  /// member appear instantly on every device. Idempotent per firm id.
  void startRealtime() {
    final firmId = _firmId;
    if (firmId == null || !hasLiveSession) return;
    if (_realtimeFirmId == firmId && _realtimeChannel != null) return;

    // Firm changed (or stale channel) — tear the old one down first.
    stopRealtime();

    final channel = Supabase.instance.client
        .channel('drive_connections:$firmId')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: _supabaseTable,
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'firm_id',
            value: firmId,
          ),
          callback: _onRealtimeEvent,
        )
        .subscribe();
    _realtimeChannel = channel;
    _realtimeFirmId = firmId;
    debugPrint('GoogleDriveService: realtime subscribed for firm $firmId');
    _startQuotaPoll();
  }

  /// Drops the live subscription (sign-out / firm switch).
  void stopRealtime() {
    _stopQuotaPoll();
    final channel = _realtimeChannel;
    _realtimeChannel = null;
    _realtimeFirmId = null;
    if (channel == null) return;
    Supabase.instance.client.removeChannel(channel);
  }

  void _onRealtimeEvent(PostgresChangePayload payload) {
    switch (payload.eventType) {
      case PostgresChangeEvent.delete:
        final email = payload.oldRecord['email'] as String?;
        if (email == null || email.isEmpty) return;
        accounts.removeWhere((a) => a.email == email);
        _storedRefreshTokens.remove(email);
        if (activeEmail == email) activeEmail = null;
        debugPrint('GoogleDriveService: realtime removed $email');
      case PostgresChangeEvent.insert || PostgresChangeEvent.update:
        final row = payload.newRecord;
        final email = row['email'] as String?;
        if (email == null || email.isEmpty) return;
        _upsert(
          DriveAccount(
            email: email,
            name: row['name'] as String? ?? '',
            photoUrl: row['photo_url'] as String?,
            totalBytes: (row['total_bytes'] as num?)?.toDouble() ?? 0,
            usedBytes: (row['used_bytes'] as num?)?.toDouble() ?? 0,
            updatedAt:
                DateTime.tryParse(row['updated_at'] as String? ?? '') ??
                DateTime.now(),
            permissions: DriveAccount.parsePermissions(row['permissions']),
          ),
        );
        final refreshToken = row['refresh_token'] as String?;
        if (refreshToken != null && refreshToken.isNotEmpty) {
          // Rotations written by other devices keep THIS device able to mint
          // access tokens too.
          _storedRefreshTokens[email] = refreshToken;
        }
        final googleRefreshToken = row['google_refresh_token'] as String?;
        if (googleRefreshToken != null && googleRefreshToken.isNotEmpty) {
          _storedGoogleRefreshTokens[email] = googleRefreshToken;
        }
        debugPrint(
          'GoogleDriveService: realtime ${payload.eventType.name} for '
          '$email',
        );
      case PostgresChangeEvent.all:
        // Only used when REGISTERING listeners — never delivered as an
        // event type.
        return;
    }
    accountsRevision.value++;
  }

  // ── Connection flows ─────────────────────────────────────────────────────

  /// Runs the interactive connect flow for this platform, adding (or
  /// refreshing) a connected account.
  ///
  /// Pass [expectedEmail] to steer the flow at a specific account (e.g. the
  /// Avdok user's own email): the browser flows pre-select it via
  /// `login_hint`, and on every platform the resulting account is verified —
  /// signing in with a different account throws a [DriveException].
  ///
  /// Throws [DriveException] with `cancelled: true` when the user dismissed
  /// the sign-in, so callers can ignore it quietly.
  Future<DriveAccount> connectAccount({String? expectedEmail}) async {
    switch (_connectRoute) {
      case _DriveConnectRoute.native:
        final account = await AuthService.pickGoogleAccount();
        if (account == null) {
          throw const DriveException('Sign-in cancelled', cancelled: true);
        }
        if (expectedEmail != null &&
            account.email.toLowerCase() != expectedEmail.toLowerCase()) {
          throw DriveException(
            _wrongAccountMessage(account.email, expectedEmail),
          );
        }
        return _authorizeAndRegisterNative(account);
      case _DriveConnectRoute.browser:
        return _authorizeAndRegisterViaBrowser(expectedEmail: expectedEmail);
    }
  }

  /// Re-runs the interactive grant for [email] (after a token expiry or a
  /// revoked consent). Throws [DriveException] when the user signs in with a
  /// different account than requested.
  Future<DriveAccount> reconnectAccount(String email) async {
    switch (_connectRoute) {
      case _DriveConnectRoute.native:
        final account = await AuthService.pickGoogleAccount();
        if (account == null) {
          throw const DriveException('Sign-in cancelled', cancelled: true);
        }
        if (account.email.toLowerCase() != email.toLowerCase()) {
          throw DriveException(_wrongAccountMessage(account.email, email));
        }
        return _authorizeAndRegisterNative(account);
      case _DriveConnectRoute.browser:
        return _authorizeAndRegisterViaBrowser(expectedEmail: email);
    }
  }

  String _wrongAccountMessage(String signedInEmail, String expectedEmail) =>
      'Signed in as $signedInEmail instead of $expectedEmail. Please select '
      'the original account to reconnect it.';

  /// Native (Android/iOS) path: request the Drive scope on the picked account.
  Future<DriveAccount> _authorizeAndRegisterNative(
    GoogleSignInAccount account,
  ) async {
    final client = account.authorizationClient;
    final authorization =
        await client.authorizationForScopes([_driveScope]) ??
        await client.authorizeScopes([_driveScope]);

    _tokens[account.email] = (
      token: authorization.accessToken,
      // Native grants don't expose expiry; assume the usual ~1 h lifetime.
      expiresAt: DateTime.now().add(const Duration(minutes: 55)),
    );
    activeEmail = account.email;

    var registered = DriveAccount(
      email: account.email,
      name: account.displayName ?? '',
      photoUrl: account.photoUrl,
      updatedAt: DateTime.now(),
    );

    // Quota refresh is usually best-effort, but a 403 means Google rejects
    // ALL data access (Drive API disabled for the project, or the drive
    // scope was not granted) — surface that immediately instead of showing
    // an account with no storage and no files.
    try {
      registered = await refreshQuota(registered);
    } on DriveException catch (e) {
      if (e.statusCode == 403) rethrow;
      debugPrint('Drive quota fetch skipped: $e');
    } catch (e) {
      debugPrint('Drive quota fetch skipped: $e');
    }

    _upsert(registered);
    await _persistConnectionToSupabase(registered, insertIfMissing: true);
    return registered;
  }

  /// Browser path (desktop loopback PKCE / web popup implicit flow).
  Future<DriveAccount> _authorizeAndRegisterViaBrowser({
    required String? expectedEmail,
  }) async {
    late final BrowserAuthResult result;
    late final DriveUserInfo info;

    try {
      result = await drive_browser.performAuthorization(
        scope: _browserScope,
        loginHint: expectedEmail,
      );
      info = await fetchGoogleUserInfo(result.accessToken);
    } on DriveAuthException catch (e) {
      throw DriveException(e.message, cancelled: e.cancelled);
    }

    if (expectedEmail != null &&
        info.email.toLowerCase() != expectedEmail.toLowerCase()) {
      throw DriveException(_wrongAccountMessage(info.email, expectedEmail));
    }

    _tokens[info.email] = (
      token: result.accessToken,
      expiresAt: DateTime.now()
          .add(Duration(seconds: result.expiresInSeconds))
          .subtract(_tokenSafetyMargin),
    );

    // Keep the refresh tokens so restarts reconnect silently — on web too,
    // where the broker now provides firm-wide cross-device access.
    if (result.refreshToken != null) {
      await _storeRefreshToken(info.email, result.refreshToken!);
    }
    // Keep Google's own long-lived refresh token for the firm-wide broker so
    // every member can mint tokens without interactive sign-in.
    final googleRt = result.providerRefreshToken;
    if (googleRt != null && googleRt.isNotEmpty) {
      _storedGoogleRefreshTokens[info.email] = googleRt;
    }
    activeEmail = info.email;

    var registered = DriveAccount(
      email: info.email,
      name: info.name,
      photoUrl: info.picture,
      updatedAt: DateTime.now(),
    );
    // Quota refresh is usually best-effort, but a 403 means Google rejects
    // ALL data access (Drive API disabled for the project, or the drive
    // scope was not granted) — surface that immediately instead of showing
    // an account with no storage and no files.
    try {
      registered = await refreshQuota(registered);
    } on DriveException catch (e) {
      if (e.statusCode == 403) rethrow;
      debugPrint('Drive quota fetch skipped: $e');
    } catch (e) {
      debugPrint('Drive quota fetch skipped: $e');
    }

    _upsert(registered);
    await _persistConnectionToSupabase(
      registered,
      insertIfMissing: true,
      googleRefreshToken: result.providerRefreshToken,
    );
    return registered;
  }

  /// Forgets a connected account for the whole firm (does not revoke the
  /// OAuth grant itself). RLS restricts deletion to firm admins; the UI
  /// hides the action behind the same check.
  Future<void> removeAccount(String email) async {
    final existed = accounts.any(
      (a) => a.email.toLowerCase() == email.toLowerCase(),
    );
    accounts.removeWhere((a) => a.email == email);
    _tokens.remove(email);
    _storedRefreshTokens.remove(email);
    _storedGoogleRefreshTokens.remove(email);
    if (activeEmail == email) activeEmail = null;
    if (existed) accountsRevision.value++;
    final firmId = _firmId;
    if (firmId == null) return;
    try {
      await Supabase.instance.client
          .from(_supabaseTable)
          .delete()
          .eq('firm_id', firmId)
          .eq('email', email);
    } catch (e) {
      debugPrint('GoogleDriveService.removeAccount failed: $e');
    }
  }

  /// Persists the per-member access list (`viewer` / `editor` only) to the
  /// account's `permissions` column so the whole firm sees the same grant.
  /// RLS restricts writes to firm admins; the UI hides the action behind the
  /// same check. Throws [DriveException] when the write fails — permission
  /// updates must never fail silently. Bumps [accountsRevision] so open views
  /// refresh from the new snapshot immediately.
  Future<void> updateAccountPermissions(
    String email,
    List<Map<String, String>> permissions,
  ) async {
    final firmId = _firmId;
    if (firmId == null) {
      throw const DriveException(
        'No firm found — cannot update Drive permissions.',
      );
    }
    final normalized = <Map<String, String>>[
      for (final p in permissions)
        if ((p['user_id'] ?? '').isNotEmpty)
          {
            'user_id': p['user_id']!,
            'type': p['type'] == 'editor' ? 'editor' : 'viewer',
          },
    ];
    try {
      await Supabase.instance.client
          .from(_supabaseTable)
          .update({
            'permissions': normalized,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('firm_id', firmId)
          .eq('email', email);
    } catch (e) {
      debugPrint('GoogleDriveService.updateAccountPermissions failed: $e');
      throw const DriveException('Could not update Drive permissions.');
    }
    final account = accountFor(email);
    if (account != null) {
      _upsert(
        account.copyWith(permissions: normalized, updatedAt: DateTime.now()),
      );
      accountsRevision.value++;
    }
  }

  /// Refreshes storage quota + profile from the Drive `about` endpoint and
  /// persists the snapshot. Throws [DriveException] (`needsReauth`) when no
  /// valid token can be obtained silently.
  Future<DriveAccount> refreshQuota(DriveAccount account) async {
    final token = await _tokenFor(account.email);
    final uri = Uri.https('www.googleapis.com', '/drive/v3/about', {
      'fields': 'user(displayName,emailAddress,photoLink),storageQuota',
    });
    final body = await _getJson(uri, token);
    final quota = body['storageQuota'] as Map<String, dynamic>? ?? {};
    final user = body['user'] as Map<String, dynamic>? ?? {};

    final updated = account.copyWith(
      name: (user['displayName'] as String?)?.isNotEmpty == true
          ? user['displayName'] as String
          : account.name,
      photoUrl: (user['photoLink'] as String?) ?? account.photoUrl,
      totalBytes: double.tryParse('${quota['limit'] ?? ''}') ?? 0,
      usedBytes: double.tryParse('${quota['usage'] ?? ''}') ?? 0,
      updatedAt: DateTime.now(),
    );
    _upsert(updated);
    // Pure update on purpose: any member may refresh the snapshot, while row
    // creation stayed with the admin who connected the account.
    //
    // Persist ONLY when something actually changed — the periodic poll runs
    // this every minute per account, and unchanged writes would spam every
    // other device with no-op realtime events.
    final changed =
        updated.totalBytes != account.totalBytes ||
        updated.usedBytes != account.usedBytes ||
        updated.name != account.name ||
        updated.photoUrl != account.photoUrl;
    if (changed) {
      await _persistConnectionToSupabase(updated);
    }
    return updated;
  }

  /// How often Google quota numbers are re-fetched so storage bars stay live
  /// even for changes made OUTSIDE the app (e.g. files added directly in
  /// drive.google.com). Google offers no push without webhook infrastructure,
  /// so polling is the pragmatic realtime here.
  ///
  /// Cost profile: Drive API calls are free of charge; this only consumes
  /// rate-limit headroom. Cadence is therefore adaptive — every tick while a
  /// Drive UI is open ([setDriveUiActive]), every [_quotaPollSlowFactor]th
  /// tick (~5 min) in the background. Persistence is additionally gated on
  /// values actually changing, so idle polls never touch Supabase.
  static const Duration _quotaPollInterval = Duration(seconds: 60);
  static const int _quotaPollSlowFactor = 5;
  Timer? _quotaPollTimer;
  bool _quotaPollInFlight = false;
  bool _driveUiActive = false;
  int _quotaPollTick = 0;

  /// Tells the service whether a screen is currently showing Drive files /
  /// storage numbers (File Manager open). While false, background quota
  /// polling backs off to a slower cadence.
  void setDriveUiActive(bool active) => _driveUiActive = active;

  void _startQuotaPoll() {
    _quotaPollTimer?.cancel();
    // Stagger the start across devices: same-firm installs launching together
    // would otherwise poll in lockstep and race each other over the
    // single-use refresh-token family.
    _quotaPollTimer = Timer(
      Duration(milliseconds: 15000 + Random().nextInt(45000)),
      () {
        unawaited(_pollQuotas());
        _quotaPollTimer = Timer.periodic(
          _quotaPollInterval,
          (_) => _pollQuotas(),
        );
      },
    );
  }

  void _stopQuotaPoll() {
    _quotaPollTimer?.cancel();
    _quotaPollTimer = null;
  }

  Future<void> _pollQuotas() async {
    if (_quotaPollInFlight || !hasLiveSession || accounts.isEmpty) return;
    if (!_driveUiActive) {
      // Background cadence — roughly one real poll every 5 minutes.
      _quotaPollTick++;
      if (_quotaPollTick % _quotaPollSlowFactor != 0) return;
    }
    _quotaPollInFlight = true;
    try {
      for (final account in List.of(accounts)) {
        await _refreshQuotaQuietly(account.email);
      }
    } finally {
      _quotaPollInFlight = false;
    }
  }

  /// Best-effort quota refresh used by the poll and post-mutation hooks.
  /// Failures are silent — the next tick or dialog open catches up.
  Future<void> _refreshQuotaQuietly(String email) async {
    try {
      final account = accountFor(email);
      if (account == null) return;
      await refreshQuota(account);
    } catch (e) {
      debugPrint('GoogleDriveService: quota refresh failed for $email: $e');
    }
  }

  // ── In-memory caches ──────────────────────────────────────────────────────
  final Map<String, List<DriveFile>> _fileListCache = {};
  final Map<String, Uint8List> _fileBytesCache = {};

  String _cacheKey(String email, DriveView view, String? parentId) =>
      '${email.toLowerCase()}|${view.name}|${parentId ?? ""}';

  /// Synchronously returns cached files for the specified view and folder, if any.
  List<DriveFile>? getCachedFiles(
    String email, {
    required DriveView view,
    String? parentId,
  }) {
    return _fileListCache[_cacheKey(email, view, parentId)];
  }

  /// Synchronously returns cached downloaded file bytes, if available.
  Uint8List? getCachedFileBytes(String email, String fileId) {
    return _fileBytesCache['${email.toLowerCase()}|$fileId'];
  }

  /// Clears in-memory file list cache for [email] (or all accounts if null).
  void invalidateCache({String? email}) {
    if (email != null) {
      final prefix = '${email.toLowerCase()}|';
      _fileListCache.removeWhere((k, _) => k.startsWith(prefix));
      _fileBytesCache.removeWhere((k, _) => k.startsWith(prefix));
    } else {
      _fileListCache.clear();
      _fileBytesCache.clear();
    }
  }

  // ── File listing ─────────────────────────────────────────────────────────

  /// Lists Drive entries for [view]. For [DriveView.myDrive], pass
  /// `parentId: null` for My Drive root or a folder id to list its children.
  Future<List<DriveFile>> listFiles(
    String email, {
    required DriveView view,
    String? parentId,
  }) async {
    final token = await _tokenFor(email);

    final String query = switch (view) {
      DriveView.myDrive =>
        parentId == null || parentId.isEmpty
            ? "'root' in parents and trashed = false"
            : "'$parentId' in parents and trashed = false",
      DriveView.sharedWithMe => 'sharedWithMe = true',
      DriveView.bin => 'trashed = true',
    };
    final orderBy = view == DriveView.myDrive
        ? 'folder,name'
        : 'modifiedTime desc';

    final files = <DriveFile>[];
    String? pageToken;
    for (var page = 0; page < _maxPagesPerRequest; page++) {
      final params = <String, String>{
        'q': query,
        'orderBy': orderBy,
        'pageSize': '100',
        'fields':
            'nextPageToken, files(id,name,mimeType,size,quotaBytesUsed,'
            'modifiedTime,webViewLink,thumbnailLink,trashed,'
            'owners(displayName))',
        'supportsAllDrives': 'true',
        'includeItemsFromAllDrives': 'true',
        'pageToken': ?pageToken,
      };
      final body = await _getJson(
        Uri.https('www.googleapis.com', '/drive/v3/files', params),
        token,
      );
      for (final item in (body['files'] as List<dynamic>? ?? [])) {
        if (item is Map<String, dynamic>) {
          files.add(DriveFile.fromJson(item));
        }
      }
      pageToken = body['nextPageToken'] as String?;
      if (pageToken == null || pageToken.isEmpty) break;
    }
    _fileListCache[_cacheKey(email, view, parentId)] = List.unmodifiable(files);
    return files;
  }

  // ── File management (write operations) ──────────────────────────────

  /// Creates a folder in the user's Drive — My Drive root when [parentId] is
  /// null, otherwise inside that folder.
  Future<void> createFolder({
    required String email,
    required String name,
    String? parentId,
  }) async {
    invalidateCache(email: email);
    final token = await _tokenFor(email);
    final response = await _send(
      Uri.https('www.googleapis.com', '/drive/v3/files'),
      token,
      body: {
        'name': name,
        'mimeType': DriveFile.folderMime,
        if (parentId != null && parentId.isNotEmpty) 'parents': [parentId],
      },
    );
    await _checkedResponse(response, token);
  }

  /// Uploads a file via multipart upload — My Drive root when [parentId] is
  /// null, otherwise inside that folder.
  Future<void> uploadFile({
    required String email,
    required String fileName,
    required Uint8List bytes,
    String? parentId,
  }) async {
    invalidateCache(email: email);
    final token = await _tokenFor(email);
    final contentType = SupabaseStorageService.inferContentType(fileName);
    final metadata = jsonEncode({
      'name': fileName,
      if (parentId != null && parentId.isNotEmpty) 'parents': [parentId],
    });
    final boundary = '==avdok_drive_${DateTime.now().millisecondsSinceEpoch}==';
    final body = <int>[
      ...utf8.encode(
        '--$boundary\r\n'
        'Content-Type: application/json; charset=UTF-8\r\n\r\n'
        '$metadata\r\n'
        '--$boundary\r\n'
        'Content-Type: $contentType\r\n\r\n',
      ),
      ...bytes,
      ...utf8.encode('\r\n--$boundary--\r\n'),
    ];
    final response = await http
        .post(
          Uri.https('www.googleapis.com', '/upload/drive/v3/files', {
            'uploadType': 'multipart',
            'fields': 'id,name',
          }),
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'multipart/related; boundary=$boundary',
          },
          body: body,
        )
        .timeout(const Duration(seconds: 120));
    await _checkedResponse(response, token);
    // Usage just changed — pull fresh quota numbers and broadcast them to
    // every member's storage bar via the Supabase realtime row update.
    unawaited(_refreshQuotaQuietly(email));
  }

  /// Renames a Drive file or folder.
  Future<void> rename({
    required String email,
    required String fileId,
    required String newName,
  }) async {
    invalidateCache(email: email);
    final token = await _tokenFor(email);
    final response = await _send(
      Uri.https('www.googleapis.com', '/drive/v3/files/$fileId'),
      token,
      method: 'PATCH',
      body: {'name': newName},
    );
    await _checkedResponse(response, token);
  }

  /// Moves a Drive file/folder into or out of the trash.
  Future<void> setTrashed({
    required String email,
    required String fileId,
    required bool trashed,
  }) async {
    invalidateCache(email: email);
    final token = await _tokenFor(email);
    final response = await _send(
      Uri.https('www.googleapis.com', '/drive/v3/files/$fileId'),
      token,
      method: 'PATCH',
      body: {'trashed': trashed},
    );
    await _checkedResponse(response, token);
  }

  /// Permanently deletes a Drive file/folder, bypassing the trash. This
  /// cannot be undone.
  Future<void> deleteForever({
    required String email,
    required String fileId,
  }) async {
    invalidateCache(email: email);
    final token = await _tokenFor(email);
    final response = await _send(
      Uri.https('www.googleapis.com', '/drive/v3/files/$fileId'),
      token,
      method: 'DELETE',
    );
    await _checkedResponse(response, token);
    // Usage just changed — pull fresh quota numbers and broadcast them to
    // every member's storage bar via the Supabase realtime row update.
    unawaited(_refreshQuotaQuietly(email));
  }

  /// Downloads a file's raw bytes (Drive API `alt=media`). Used by the File
  /// Manager's inline PDF preview for Drive files.
  Future<Uint8List> downloadFile({
    required String email,
    required String fileId,
  }) async {
    final cached = getCachedFileBytes(email, fileId);
    if (cached != null && cached.isNotEmpty) return cached;

    final token = await _tokenFor(email);
    final uri = Uri.https('www.googleapis.com', '/drive/v3/files/$fileId', {
      'alt': 'media',
      // Skip Google's "can't scan for viruses" gate that otherwise blocks
      // direct downloads of larger binaries.
      'acknowledgeAbuse': 'true',
    });
    try {
      final response = await http
          .get(uri, headers: {'Authorization': 'Bearer $token'})
          .timeout(const Duration(seconds: 120));
      if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
        _fileBytesCache['${email.toLowerCase()}|$fileId'] = response.bodyBytes;
        return response.bodyBytes;
      }
      if (response.statusCode == 401) {
        // Token rejected — drop it so the next call goes through re-auth.
        _tokens.removeWhere((_, v) => v.token == token);
        throw const DriveException(
          'Google Drive session expired.',
          needsReauth: true,
        );
      }
      throw DriveException(
        _apiErrorMessage(response.body) ??
            'Could not download this file from Google Drive.',
      );
    } on TimeoutException {
      throw const DriveException('Google Drive took too long to respond.');
    }
  }

  /// Sends an authorized JSON request (POST/PATCH/DELETE) to the Drive API.
  Future<http.Response> _send(
    Uri uri,
    String token, {
    String method = 'POST',
    Map<String, dynamic>? body,
  }) async {
    try {
      final request = http.Request(method, uri)
        ..headers['Authorization'] = 'Bearer $token'
        ..headers['Content-Type'] = 'application/json; charset=UTF-8';
      if (body != null) request.body = jsonEncode(body);
      return await request
          .send()
          .timeout(const Duration(seconds: 60))
          .then(http.Response.fromStream);
    } on TimeoutException {
      throw const DriveException('Google Drive took too long to respond.');
    } catch (e) {
      debugPrint('Drive request failed: $e');
      throw const DriveException('Could not reach Google Drive.');
    }
  }

  /// Shared status handling for Drive API responses. Returns the decoded JSON
  /// body, or null for 204 No Content (successful DELETE).
  Future<Map<String, dynamic>?> _checkedResponse(
    http.Response response,
    String token,
  ) async {
    if (response.statusCode == 401) {
      // Token rejected — drop it so the next call goes through re-auth.
      _tokens.removeWhere((_, v) => v.token == token);
      throw const DriveException(
        'Google Drive session expired.',
        needsReauth: true,
      );
    }
    if (response.statusCode == 403) {
      throw DriveException(
        _apiErrorMessage(response.body) ??
            'Google denied access to Drive data. Enable the "Google Drive '
                'API for the app\'s Google Cloud project (APIs & Services → '
                'Library) and make sure the Drive scope is approved on the '
                'OAuth consent screen.',
        statusCode: 403,
      );
    }
    if (response.statusCode >= 400) {
      throw DriveException(
        _apiErrorMessage(response.body) ??
            'Google Drive error (${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }
    if (response.statusCode == 204 || response.body.isEmpty) return null;
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  // ── Token plumbing ───────────────────────────────────────────────────────

  /// In-flight token mints per account email. Concurrent callers awaiting the
  /// same account share ONE attempt instead of racing parallel refreshes
  /// against the single-use refresh-token family.
  final Map<String, Future<String>> _pendingTokenMints = {};

  /// **Google's own** long-lived refresh tokens, captured at connect time and
  /// mirrored from [drive_connections]. These feed the firm-wide broker
  /// (drive-token-mint edge function) so ANY member can mint access tokens
  /// without interactive sign-in.
  final Map<String, String> _storedGoogleRefreshTokens = {};

  /// Returns a usable access token for [email]. Resolution order:
  ///
  ///  1. Fresh cached token.
  ///  2. Desktop: silently refresh via the firm-level refresh token stored in
  ///     Supabase — always re-read from the DB first, so a token another
  ///     device has already rotated out is never used.
  ///  3. Any platform: silent re-grant through the native plugin session.
  ///
  /// Concurrent callers for the same account share a single mint attempt.
  /// Never prompts interactively — throws [DriveException]
  /// (`needsReauth: true`) when only an interactive reconnect would help.
  Future<String> _tokenFor(String email) async {
    final cached = _tokens[email];
    if (cached != null && DateTime.now().isBefore(cached.expiresAt)) {
      return cached.token;
    }

    // Single-flight: coalesce concurrent requests for one account into ONE
    // mint. Parallel attempts would race each other over the single-use
    // refresh-token family below.
    final pending = _pendingTokenMints[email];
    if (pending != null) return pending;

    final future = _mintToken(email);
    _pendingTokenMints[email] = future;
    try {
      return await future;
    } finally {
      _pendingTokenMints.remove(email);
    }
  }

  Future<String> _mintToken(String email) async {
    // Silent mint pipeline, tried in order on EVERY platform (desktop, web,
    // mobile):
    //
    //   1) Firm-wide broker (edge function) — primary everywhere once
    //      GOOGLE_DRIVE_CLIENT_SECRET is configured.
    //   2) Legacy Supabase-session refresh — belt-and-braces fallback.
    //
    // 1) Broker: works for every member on every machine,
    // driven by the Google refresh token captured at connect time.
    final brokered = await _mintViaBroker(email);
    if (brokered != null) {
      _tokens[email] = (
        token: brokered.accessToken,
        expiresAt: DateTime.now()
            .add(Duration(seconds: brokered.expiresInSeconds))
            .subtract(_tokenSafetyMargin),
      );
      activeEmail = email;
      return brokered.accessToken;
    }

    // ALWAYS mint against the freshest persisted token. The in-memory copy
    // may have been rotated out by another member or device moments ago,
    // and GoTrue treats use of a rotated-out refresh token as theft: it
    // revokes the WHOLE family. That revocation is exactly what produced
    // "reconnect Google Drive" prompts whenever a different member logged
    // in. One tiny SELECT per mint (~hourly per account, thanks to
    // access-token caching) removes that failure class and lets every firm
    // member share one admin-connected account silently.
    var usedToken = await _pullStoredRefreshToken(email);
    usedToken ??= _loadStoredRefreshToken(email);

    if (usedToken != null) {
      try {
        BrowserAuthResult refreshed;
        try {
          refreshed = await refreshProviderTokenViaSupabase(
            refreshToken: usedToken,
          );
        } on DriveAuthException {
          // Another member/device may have rotated between our read and
          // this POST. Re-pull once and retry with the successor before
          // giving up.
          final latest = await _pullStoredRefreshToken(email);
          if (latest == null || latest == usedToken) rethrow;
          usedToken = latest;
          refreshed = await refreshProviderTokenViaSupabase(
            refreshToken: usedToken,
          );
        }
        _tokens[email] = (
          token: refreshed.accessToken,
          expiresAt: DateTime.now()
              .add(Duration(seconds: refreshed.expiresInSeconds))
              .subtract(_tokenSafetyMargin),
        );
        final rotated = refreshed.refreshToken;
        if (rotated != null && rotated.isNotEmpty && rotated != usedToken) {
          await _storeRefreshToken(email, rotated);
        }
        activeEmail = email;
        return refreshed.accessToken;
      } on DriveAuthException catch (e) {
        debugPrint('Silent Drive refresh failed for $email: $e');
        // Genuinely revoked/expired grant — forget it locally so we stop
        // retrying; the DB row keeps its (now dead) token until someone
        // reconnects and overwrites it.
        if (!e.cancelled) _deleteStoredRefreshToken(email);
      }
    }

    // 3) Native silent path — plugin platforms only (Android/iOS). Web
    // reaches here only when both mints above failed, and the plugin does
    // not exist on web, so go straight to the reconnect error.
    if (kIsWeb) {
      throw DriveException(
        '"$email" needs to be reconnected to continue.',
        needsReauth: true,
      );
    }
    try {
      final attempt = GoogleSignIn.instance.attemptLightweightAuthentication();
      if (attempt != null) {
        final account = await attempt.timeout(const Duration(seconds: 15));
        if (account != null && account.email == email) {
          final authz = await account.authorizationClient
              .authorizationForScopes([_driveScope]);
          if (authz != null) {
            _tokens[email] = (
              token: authz.accessToken,
              expiresAt: DateTime.now().add(const Duration(minutes: 55)),
            );
            activeEmail = email;
            return authz.accessToken;
          }
        }
      }
    } catch (e) {
      debugPrint('Silent Drive re-auth failed for $email: $e');
    }

    throw DriveException(
      '"$email" needs to be reconnected to continue.',
      needsReauth: true,
    );
  }

  // ── Refresh-token storage (firm-level, in Supabase) ─────────────────────

  String? _loadStoredRefreshToken(String email) => _storedRefreshTokens[email];

  /// Reads the freshest persisted refresh token straight from Supabase and
  /// mirrors it into the in-memory cache. Returns null when unavailable
  /// (offline, signed out, row missing).
  Future<String?> _pullStoredRefreshToken(String email) async {
    try {
      final firmId = _firmId;
      if (firmId == null || !hasLiveSession) return null;
      final rows = await Supabase.instance.client
          .from(_supabaseTable)
          .select('refresh_token')
          .eq('firm_id', firmId)
          .eq('email', email)
          .eq('row_deleted', false)
          .limit(1);
      if (rows.isEmpty) return null;
      final token = rows.first['refresh_token'] as String?;
      if (token == null || token.isEmpty) return null;
      _storedRefreshTokens[email] = token;
      return token;
    } catch (e) {
      debugPrint('GoogleDriveService: could not pull refresh token: $e');
      return null;
    }
  }

  /// Mints an access token through the firm-wide broker edge function.
  /// Works for EVERY member once GOOGLE_DRIVE_CLIENT_SECRET is configured —
  /// no interactive Google sign-in needed on their device. Returns null when
  /// the broker cannot help (unconfigured, no stored Google token, offline),
  /// letting callers fall back to the legacy paths below.
  Future<BrowserAuthResult?> _mintViaBroker(String email) async {
    try {
      final jwt = Supabase.instance.client.auth.currentSession?.accessToken;
      if (jwt == null || jwt.isEmpty) return null;
      final res = await http
          .post(
            Uri.parse('$kSupabaseProjectUrl/functions/v1/drive-token-mint'),
            headers: {
              'Authorization': 'Bearer $jwt',
              'apikey': kSupabaseAnonKey,
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'email': email}),
          )
          .timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) {
        debugPrint(
          'GoogleDriveService: drive-token-mint ${res.statusCode}: ${res.body}',
        );
        return null;
      }
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final accessToken = data['access_token'] as String?;
      if (accessToken == null || accessToken.isEmpty) return null;
      return BrowserAuthResult(
        accessToken: accessToken,
        expiresInSeconds: (data['expires_in'] as num?)?.toInt() ?? 3600,
      );
    } catch (e) {
      debugPrint('GoogleDriveService: drive-token-mint failed: $e');
      return null;
    }
  }

  void _deleteStoredRefreshToken(String email) {
    _storedRefreshTokens.remove(email);
  }

  /// Remembers [refreshToken] for [email] and immediately persists it to the
  /// connection row. A pure update on purpose: every member of the firm may
  /// write the rotated token, while creating/removing rows stays admin-only.
  /// When no row exists yet (mid-connect flow) nothing is written here — the
  /// connect flow's own upsert covers it.
  Future<void> _storeRefreshToken(String email, String refreshToken) async {
    _storedRefreshTokens[email] = refreshToken;
    final account = accountFor(email);
    if (account != null) {
      await _persistConnectionToSupabase(account);
    }
  }

  // ── HTTP helpers ─────────────────────────────────────────────────────────

  Future<Map<String, dynamic>> _getJson(Uri uri, String token) async {
    late final http.Response response;
    try {
      response = await http
          .get(uri, headers: {'Authorization': 'Bearer $token'})
          .timeout(const Duration(seconds: 25));
    } on TimeoutException {
      throw const DriveException('Google Drive took too long to respond.');
    } catch (e) {
      debugPrint('Drive request failed: $e');
      throw const DriveException('Could not reach Google Drive.');
    }

    if (response.statusCode == 401) {
      // Token rejected — drop it so the next call goes through re-auth.
      _tokens.removeWhere((_, v) => v.token == token);
      throw const DriveException(
        'Google Drive session expired.',
        needsReauth: true,
      );
    }
    if (response.statusCode == 403) {
      // Almost always a project-level configuration problem rather than a
      // code bug: the Drive API is disabled for the OAuth client's Google
      // Cloud project, or the drive scope was never granted. Google's own
      // message says exactly which — surface it verbatim when we have it.
      throw DriveException(
        _apiErrorMessage(response.body) ??
            'Google denied access to Drive data. Enable the "Google Drive '
                'API for the app\'s Google Cloud project (APIs & Services → '
                'Library) and make sure the Drive scope is approved on the '
                'OAuth consent screen.',
        statusCode: 403,
      );
    }
    if (response.statusCode != 200) {
      throw DriveException(
        _apiErrorMessage(response.body) ??
            'Google Drive error (${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  /// Extracts Google's human-readable error message from an API response,
  /// e.g. {"error":{"code":403,"message":"Google Drive API has not been "
  /// "used in project ... before or it is disabled."}}.
  String? _apiErrorMessage(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) {
        final error = decoded['error'];
        if (error is Map<String, dynamic>) {
          final message = error['message'] as String?;
          if (message != null && message.isNotEmpty) return message;
        }
        final description = decoded['error_description'] as String?;
        if (description != null && description.isNotEmpty) {
          return description;
        }
      }
    } catch (_) {}
    return null;
  }
}
