import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'drive_browser_auth_common.dart';
import 'google_auth_config.dart';

/// Web authorization: direct-to-Google PKCE flow in a popup window.
///
/// Talks straight to accounts.google.com (NOT through Supabase) so Google
/// issues an offline access grant: the long-lived Google refresh token is
/// exchanged — and permanently stored firm-level — by the
/// drive-code-exchange edge function. Afterwards every member mints fresh
/// access tokens silently on any device, exactly like desktop.
///
/// The popup lands on `/oauth_callback.html` (deployed together with the
/// Flutter build under `web/`), which forwards the authorization `code`,
/// `state` and any error back here via postMessage and closes itself.
Future<BrowserAuthResult> performAuthorization({
  required String scope,
  String? loginHint,
}) async {
  final state = randomUrlSafeToken(length: 24);
  final codeVerifier = randomUrlSafeToken(length: 64);
  final redirectUri = '${web.window.location.origin}/oauth_callback.html';

  // access_type=offline + prompt=consent is what makes Google hand out the
  // refreshable grant; select_account keeps multi-account users in control.
  final authorizeUri = Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
    'client_id': GoogleAuthConfig.webClientId,
    'redirect_uri': redirectUri,
    'response_type': 'code',
    'scope': scope,
    'access_type': 'offline',
    'prompt': 'consent select_account',
    'include_granted_scopes': 'true',
    'state': state,
    'code_challenge': pkceChallenge(codeVerifier),
    'code_challenge_method': 'S256',
    if (loginHint != null && loginHint.isNotEmpty) 'login_hint': loginHint,
  }).toString();

  // Open synchronously so browser popup blockers still treat this as part of
  // the user gesture that triggered the connect action.
  final popup = web.window.open(
    authorizeUri,
    'avdok_oauth',
    'popup=yes,width=520,height=720',
  );
  if (popup == null) {
    throw const DriveAuthException(
      'Your browser blocked the sign-in popup. Please allow popups for this '
      'site and try again.',
    );
  }

  final completer = Completer<String>();
  late final StreamSubscription<web.MessageEvent> sub;

  void fail(DriveAuthException error) {
    if (!completer.isCompleted) completer.completeError(error);
  }

  sub = web.window.onMessage.listen((event) {
    final data = event.data;
    if (data == null || !data.typeofEquals('string')) return;
    final raw = (data as JSString).toDart;
    if (!raw.contains('avdok-oauth')) return; // Foreign message - ignore.
    try {
      final message = jsonDecode(raw) as Map<String, dynamic>;
      if (message['source'] != 'avdok-oauth') return;

      final error = message['error'] as String?;
      if (error != null) {
        fail(
          DriveAuthException(
            error == 'access_denied'
                ? 'Google Drive connection was cancelled.'
                : 'Google sign-in failed ($error).',
            cancelled: error == 'access_denied',
          ),
        );
        return;
      }

      // CSRF guard: the callback must echo the state we generated.
      final returnedState = message['state'] as String?;
      if (returnedState != state) {
        fail(
          const DriveAuthException(
            'Sign-in response did not match this request. Please try again.',
          ),
        );
        return;
      }

      final code = message['code'] as String?;
      if (code == null || code.isEmpty) {
        fail(
          const DriveAuthException(
            'Google sign-in returned no authorization code. Please try again.',
          ),
        );
        return;
      }
      if (!completer.isCompleted) completer.complete(code);
    } catch (_) {
      // Malformed message - ignore.
    }
  });

  // Detect the user closing the popup without completing the flow.
  final poll = Timer.periodic(const Duration(milliseconds: 500), (_) {
    if (popup.closed && !completer.isCompleted) {
      fail(const DriveAuthException('Sign-in cancelled.', cancelled: true));
    }
  });

  try {
    final code = await completer.future.timeout(
      const Duration(minutes: 5),
      onTimeout: () => throw const DriveAuthException(
        'Timed out waiting for the Google sign-in to finish. Please try again.',
        cancelled: true,
      ),
    );
    // The client secret lives inside the drive-code-exchange edge function;
    // it swaps the code for tokens, permanently stores the refresh token
    // firm-level, and hands back just the short-lived access token.
    return await exchangeGoogleDriveCode(
      code: code,
      codeVerifier: codeVerifier,
      redirectUri: redirectUri,
    );
  } finally {
    poll.cancel();
    await sub.cancel();
    popup.close();
  }
}
