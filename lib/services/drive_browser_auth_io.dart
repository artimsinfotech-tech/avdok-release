import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:url_launcher/url_launcher.dart';

import 'drive_browser_auth_common.dart';
import 'google_auth_config.dart';

/// Desktop (Windows/macOS/Linux) authorization for Google Drive.
///
/// Reuses the exact same round trip as "Sign in with Google" — Supabase's
/// `/auth/v1/authorize` endpoint, the `app.avdok.com/authsucess` bridge page
/// and the `com.avdok.artimsinfotech://login-callback/` deep link — so no
/// separate "Desktop app" OAuth client is required. The only difference is the
/// requested Google scopes: Drive (plus profile) instead of plain sign-in.
///
/// The PKCE `code` that comes back on the deep link is exchanged against
/// Supabase with a verifier only THIS flow knows. The app's main session is
/// therefore never touched: the exchange is a raw HTTP call, and the app's
/// Supabase client holds no matching verifier, so its built-in deep-link
/// listener cannot consume the code even though it sees it too.
///
/// The exchange response carries Google's `provider_token` (an access token
/// with the granted Drive scopes) plus a Supabase session refresh token,
/// which the caller persists so later sessions reconnect silently.
Future<BrowserAuthResult> performAuthorization({
  required String scope,
  String? loginHint,
}) async {
  // Direct-to-Google PKCE round trip (no Supabase in between): asking with
  // access_type=offline is what makes Google issue a REFRESHABLE grant, whose
  // refresh token the drive-code-exchange edge function permanently stores
  // firm-level. That storage lets every member mint tokens silently later.
  //
  // `login_hint` pre-selects the account on Google's chooser when provided.
  // `state` is our own CSRF marker, validated when the deep link returns.
  final expectedState = randomUrlSafeToken(length: 24);
  final codeVerifier = randomUrlSafeToken(length: 64);

  final authUrl = Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
    'client_id': GoogleAuthConfig.webClientId,
    // Dedicated Drive bridge page (web/drive_connected/index.html): shows a
    // branded confirmation, then forwards code+state to the app's scheme.
    'redirect_uri': GoogleAuthConfig.desktopDriveRedirectUrl,
    'response_type': 'code',
    'scope': scope,
    'access_type': 'offline',
    'prompt': 'consent select_account',
    'include_granted_scopes': 'true',
    'state': expectedState,
    'code_challenge': pkceChallenge(codeVerifier),
    'code_challenge_method': 'S256',
    if (loginHint != null && loginHint.isNotEmpty) 'login_hint': loginHint,
  });

  final launched = await launchUrl(
    authUrl,
    mode: LaunchMode.externalApplication,
  );
  if (!launched) {
    throw const DriveAuthException(
      'Could not open your browser for Google sign-in.',
    );
  }

  // Subscribed before the browser opens so the callback cannot race us.
  final code = await _waitForAuthorizationCode(expectedState);
  return await exchangeGoogleDriveCode(
    code: code,
    codeVerifier: codeVerifier,
    redirectUri: GoogleAuthConfig.desktopDriveRedirectUrl,
  );
}

/// Listens for the OAuth deep link and resolves its authorization `code`,
/// rejecting responses whose `state` does not match [expectedState].
Future<String> _waitForAuthorizationCode(String expectedState) async {
  final completer = Completer<String>();
  final sub = AppLinks().uriLinkStream.listen(
    (uri) {
      if (completer.isCompleted) return;
      // Only react to the app's auth callback scheme; ignore everything else.
      if (uri.scheme != 'com.avdok.artimsinfotech') return;
      final params = uri.queryParameters;
      if (!params.containsKey('code') && !params.containsKey('error')) return;

      final error = params['error'];
      if (error != null) {
        completer.completeError(
          DriveAuthException(
            error == 'access_denied'
                ? 'Google Drive connection was cancelled.'
                : 'Google sign-in failed ($error).',
            cancelled: error == 'access_denied',
          ),
        );
        return;
      }
      // CSRF guard: Google echoes back the `state` we generated; anything
      // else is not our flow.
      final returnedState = params['state'];
      if (returnedState != expectedState) {
        completer.completeError(
          const DriveAuthException(
            'Sign-in response did not match this request. Please try again.',
          ),
        );
        return;
      }
      final code = params['code'];
      if (code == null || code.isEmpty) {
        completer.completeError(
          const DriveAuthException(
            'Google sign-in returned no authorization code. Please try again.',
          ),
        );
        return;
      }
      completer.complete(code);
    },
    onError: (Object e) {
      debugPrint('Drive deep-link listener error: $e');
      if (!completer.isCompleted) {
        completer.completeError(
          DriveAuthException('Could not receive the Google sign-in callback.'),
        );
      }
    },
  );

  try {
    return await completer.future.timeout(
      const Duration(minutes: 5),
      onTimeout: () => throw const DriveAuthException(
        'Timed out waiting for the Google sign-in to finish. Please try again.',
        cancelled: true,
      ),
    );
  } finally {
    await sub.cancel();
  }
}
