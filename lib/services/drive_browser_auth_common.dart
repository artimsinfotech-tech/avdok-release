import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart' show Supabase;

/// Supabase project endpoints for the raw auth calls below — the same values
/// passed to `Supabase.initialize` in main.dart. Kept as literals so the
/// Drive token plumbing never depends on supabase_flutter internals.
const String kSupabaseProjectUrl = 'https://ivsqcyizadybkkhqzpwp.supabase.co';
const String kSupabaseAnonKey =
    'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Iml2c3FjeWl6YWR5YmtraHF6cHdwIiwicm9sZSI6ImFub24iLCJpYXQiOjE3NDYwMzEzNTMsImV4cCI6MjA2MTYwNzM1M30.cjmIIxNOiOmfcgn7ZHrYoS5Vx5CKCXOI7Y5IRd_U_hc';

/// Result of a completed browser OAuth round-trip.
class BrowserAuthResult {
  /// Short-lived access token for Google API calls.
  final String accessToken;

  /// Seconds until [accessToken] expires (typically ~3600).
  final int expiresInSeconds;

  /// Long-lived refresh token.
  ///
  /// On desktop this is the **Supabase session refresh token** of the
  /// throwaway sign-in that carried the Drive grant — it is what lets later
  /// sessions silently mint fresh Drive access tokens. Browsers never receive
  /// refresh tokens.
  /// Long-lived refresh token.
  ///
  /// On desktop this is the **Supabase session refresh token** of the
  /// throwaway sign-in that carried the Drive grant — it is what lets later
  /// sessions silently mint fresh Drive access tokens. Browsers never receive
  /// refresh tokens.
  final String? refreshToken;

  /// **Google's own** refresh token (`provider_refresh_token`), captured at
  /// connect time. Unlike the Supabase session token above, this one can be
  /// redeemed directly against Google by the firm-wide token broker, letting
  /// EVERY member mint access tokens without interactive sign-in.
  final String? providerRefreshToken;

  const BrowserAuthResult({
    required this.accessToken,
    this.expiresInSeconds = 3600,
    this.refreshToken,
    this.providerRefreshToken,
  });
}

/// Thrown when a browser/desktop OAuth round-trip cannot complete.
class DriveAuthException implements Exception {
  final String message;

  /// True when the user closed the window / aborted the flow.
  final bool cancelled;

  const DriveAuthException(this.message, {this.cancelled = false});

  @override
  String toString() => message;
}

/// Profile info from Google's OpenID userinfo endpoint.
class DriveUserInfo {
  final String email;
  final String name;
  final String? picture;

  const DriveUserInfo({required this.email, required this.name, this.picture});
}

/// Generates a cryptographically random string from the RFC 7636 unreserved
/// alphabet. Used both for PKCE verifiers and anti-CSRF state values.
String randomUrlSafeToken({int length = 64}) {
  const alphabet =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';
  final rng = Random.secure();
  return List.generate(
    length,
    (_) => alphabet[rng.nextInt(alphabet.length)],
  ).join();
}

/// S256 code challenge for a PKCE verifier: BASE64URL(SHA256(verifier)).
String pkceChallenge(String verifier) {
  final digest = sha256.convert(utf8.encode(verifier));
  return base64Url.encode(digest.bytes).replaceAll('=', '');
}

/// Fetches the signed-in user's profile (email, name, avatar).
Future<DriveUserInfo> fetchGoogleUserInfo(String accessToken) async {
  final response = await http
      .get(
        Uri.parse('https://openidconnect.googleapis.com/v1/userinfo'),
        headers: {'Authorization': 'Bearer $accessToken'},
      )
      .timeout(const Duration(seconds: 25));
  if (response.statusCode != 200) {
    throw DriveAuthException(
      'Could not read the Google account profile (${response.statusCode}).',
    );
  }
  final body = jsonDecode(response.body) as Map<String, dynamic>;
  return DriveUserInfo(
    email: body['email'] as String? ?? '',
    name: body['name'] as String? ?? '',
    picture: body['picture'] as String?,
  );
}

// ── Supabase-mediated token plumbing (desktop Drive flow) ──────────────────

/// Exchanges the Supabase PKCE `code` delivered by the desktop deep link for
/// the Google provider tokens of the account that was just authorized.
///
/// This talks raw HTTP to Supabase's token endpoint and deliberately does NOT
/// go through the app's [SupabaseClient.auth]: the session created here is a
/// throwaway whose only job is carrying the Drive tokens. Because the code
/// verifier lives only in the Drive flow, the app's main session can never be
/// swapped out by this round trip.
Future<BrowserAuthResult> exchangeSupabasePkceCode({
  required String code,
  required String codeVerifier,
}) async {
  final body = await _postSupabaseTokenRequest({
    'auth_code': code,
    'code_verifier': codeVerifier,
  }, grantType: 'pkce');
  return _browserAuthResultFromSupabaseSession(body);
}

/// Silently mints a fresh Drive access token by refreshing the throwaway
/// Supabase session persisted at connect time. Supabase rotates the
/// underlying Google provider token while re-issuing the session.
Future<BrowserAuthResult> refreshProviderTokenViaSupabase({
  required String refreshToken,
}) async {
  final body = await _postSupabaseTokenRequest({
    'refresh_token': refreshToken,
  }, grantType: 'refresh_token');
  return _browserAuthResultFromSupabaseSession(body);
}

BrowserAuthResult _browserAuthResultFromSupabaseSession(
  Map<String, dynamic> body,
) {
  final accessToken = body['provider_token'] as String?;
  if (accessToken == null || accessToken.isEmpty) {
    throw const DriveAuthException(
      'Google did not grant Drive access for this account. Please try again.',
    );
  }
  return BrowserAuthResult(
    accessToken: accessToken,
    expiresInSeconds: int.tryParse('${body['expires_in'] ?? ''}') ?? 3600,
    // Supabase session refresh token — the key to silent refreshes later.
    refreshToken: body['refresh_token'] as String?,
    // Google's own long-lived refresh token — feeds the firm-wide broker.
    providerRefreshToken: body['provider_refresh_token'] as String?,
  );
}

Future<Map<String, dynamic>> _postSupabaseTokenRequest(
  Map<String, String> fields, {
  required String grantType,
}) async {
  final supabaseUrl = kSupabaseProjectUrl;
  final anonKey = kSupabaseAnonKey;

  late final http.Response response;
  try {
    response = await http
        .post(
          Uri.parse('$supabaseUrl/auth/v1/token?grant_type=$grantType'),
          headers: {'Content-Type': 'application/json', 'apikey': anonKey},
          body: jsonEncode(fields),
        )
        .timeout(const Duration(seconds: 30));
  } catch (e) {
    debugPrint('Supabase token endpoint failed: $e');
    throw const DriveAuthException(
      'Could not reach the sign-in service. Check your internet connection.',
    );
  }

  final decoded = jsonDecode(response.body) as Map<String, dynamic>;
  if (response.statusCode != 200 || decoded['provider_token'] == null) {
    // Summary only: the raw body carries live access/refresh tokens and must
    // never be dumped into the console.
    debugPrint(
      'Supabase token exchange failed (HTTP ${response.statusCode}, '
      'provider_token present: '
      '${decoded.containsKey('provider_token')}). Hint: '
      '${decoded['error_description'] ?? decoded['msg'] ?? 'none'}',
    );
    throw DriveAuthException(
      decoded['error_description'] as String? ??
          decoded['msg'] as String? ??
          'Google sign-in could not be completed (${response.statusCode}).',
    );
  }
  return decoded;
}

/// Exchanges a Google authorization `code` (PKCE) for Drive tokens through
/// the firm-wide broker edge function, deliberately bypassing Supabase Auth:
/// GoTrue never returns Google's refresh token, so this path is what lets ANY
/// firm member share one admin-connected account. The long-lived refresh
/// token is stored server-side in drive_connections by the function and
/// never leaves it.
Future<BrowserAuthResult> exchangeGoogleDriveCode({
  required String code,
  required String codeVerifier,
  required String redirectUri,
}) async {
  final jwt = Supabase.instance.client.auth.currentSession?.accessToken;
  if (jwt == null || jwt.isEmpty) {
    throw const DriveAuthException('You are signed out.');
  }
  final http.Response res;
  try {
    res = await http
        .post(
          Uri.parse('$kSupabaseProjectUrl/functions/v1/drive-code-exchange'),
          headers: {
            'Authorization': 'Bearer $jwt',
            'apikey': kSupabaseAnonKey,
            'Content-Type': 'application/json',
          },
          body: jsonEncode({
            'code': code,
            'code_verifier': codeVerifier,
            'redirect_uri': redirectUri,
          }),
        )
        .timeout(const Duration(seconds: 30));
  } catch (e) {
    debugPrint('drive-code-exchange failed: $e');
    throw const DriveAuthException(
      'Could not reach the sign-in service. Check your internet connection.',
    );
  }
  if (res.statusCode != 200) {
    String detail = res.body;
    try {
      final decoded = jsonDecode(res.body) as Map<String, dynamic>;
      detail =
          (decoded['detail'] ?? decoded['error'] ?? decoded['hint'] ?? detail)
              .toString();
    } catch (_) {}
    debugPrint('drive-code-exchange ${res.statusCode}: $detail');
    throw DriveAuthException('Could not complete Google sign-in ($detail)');
  }
  final data = jsonDecode(res.body) as Map<String, dynamic>;
  final accessToken = data['access_token'] as String?;
  if (accessToken == null || accessToken.isEmpty) {
    throw const DriveAuthException('Google sign-in returned no token.');
  }
  return BrowserAuthResult(
    accessToken: accessToken,
    expiresInSeconds: (data['expires_in'] as num?)?.toInt() ?? 3600,
    // The Google refresh token intentionally stays server-side: the function
    // stores it in drive_connections where the silent-mint broker uses it.
  );
}
