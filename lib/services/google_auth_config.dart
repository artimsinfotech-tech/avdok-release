import 'package:flutter/foundation.dart' show kIsWeb;

/// Google OAuth client IDs used for "Sign in with Google".
///
/// Create these in the Google Cloud console (APIs & Services -> Credentials)
/// under the SAME project that backs this app's Firebase config, then register
/// every one of them in the Supabase dashboard under
/// Authentication -> Providers -> Google -> "Client IDs" (comma separated,
/// web client ID first).
///
/// Which client type each platform needs:
///  * Web / Windows -> "Web application" client  (uses [webClientId])
///  * Android        -> "Android" client (package name + SHA-1). Its ID is read
///                      from android/app/google-services.json at runtime, so it
///                      is not repeated here — but [webClientId] IS required on
///                      Android as the `serverClientId`.
///  * iOS / macOS    -> "iOS" client (bundle ID com.avdok.artimsinfotech)
///                      (uses [iosClientId] / [macosClientId])
class GoogleAuthConfig {
  const GoogleAuthConfig._();

  /// "Web application" OAuth client ID.
  ///
  /// Used as the `serverClientId` for the native flows (so the ID token is
  /// minted for our backend) and as the browser client on Web and Windows.
  static const String webClientId =
      '__QODART_SECRET_831aeb41ab2fe195__';

  /// "iOS" OAuth client ID for bundle ID `com.avdok.artimsinfotech`.
  /// macOS shares this client because it uses the same bundle ID.
  static const String iosClientId =
      '__QODART_SECRET_40cd199519c1dd34__';

  /// Custom URL scheme the desktop apps receive the OAuth callback on.
  ///
  /// macOS registers this declaratively in macos/Runner/Info.plist
  /// (CFBundleURLTypes). Windows has no manifest equivalent, so
  /// windows/runner/main.cpp writes it to
  /// HKCU\Software\Classes\com.avdok.artimsinfotech on every launch and forwards
  /// the callback into the already-running instance.
  ///
  /// Keep in sync with `kUrlScheme` in windows/runner/main.cpp and `DEEP_LINK`
  /// in web/authsucess/index.html.
  static const String desktopDeepLink =
      'com.avdok.artimsinfotech://login-callback/';

  /// Where Supabase sends the browser after Google sign-in on macOS/Windows.
  ///
  /// This is a plain static page (web/authsucess/index.html) whose only job is
  /// to forward the callback on to [desktopDeepLink]. The extra hop exists so
  /// the user gets a real "you're signed in" page instead of the browser
  /// silently firing a custom scheme at them.
  ///
  /// The session still lands in the app rather than the browser: the page
  /// forwards the PKCE `code` untouched, and only the flow that STARTED it
  /// holds the code verifier needed to exchange it. The bridge page must
  /// therefore never try to create a session itself.
  ///
  /// Used by the main sign-in flow. The Google Drive connect flow uses
  /// [desktopDriveRedirectUrl] instead, so each flow gets its own branded
  /// confirmation page in the browser.
  ///
  /// Must be added to Supabase -> Authentication -> URL Configuration ->
  /// Redirect URLs. The existing `https://app.avdok.com/` entry does NOT cover
  /// this path — Supabase matches these as globs in which `/` is a separator —
  /// so this URL needs its own entry.
  static const String desktopRedirectUrl = 'https://app.avdok.com/authsucess';

  /// Port of the short-lived loopback server that receives the Google sign-in
  /// callback on macOS/Windows. It is fixed because Supabase only redirects to
  /// URLs in its allow list.
  static const int desktopLoopbackPort = 38791;

  static const String desktopLoopbackCallbackPath = '/auth/callback';

  /// Where Supabase sends the browser after Google sign-in on macOS/Windows.
  ///
  /// A plain `http://127.0.0.1` redirect is an ordinary page load, so the
  /// browser never shows the "Open Avdok?" prompt that a custom scheme
  /// triggers. The app listens on this address only while a sign-in is in
  /// progress, then sends the browser on to [desktopRedirectUrl] with a
  /// `status` so the user still lands on a branded page.
  ///
  /// [desktopRedirectUrl] and [desktopDeepLink] remain the fallback when the
  /// port is already taken.
  ///
  /// Must be listed in Supabase -> Authentication -> URL Configuration ->
  /// Redirect URLs exactly as written.
  static const String desktopLoopbackRedirectUrl =
      'http://127.0.0.1:$desktopLoopbackPort$desktopLoopbackCallbackPath';

  /// Where Supabase sends the browser after the Google **Drive** grant on
  /// macOS/Windows (web/drive_connected/index.html).
  ///
  /// Behaves exactly like [desktopRedirectUrl] — forwards the PKCE `code`
  /// untouched to [desktopDeepLink] — but shows a Drive-specific confirmation:
  /// "Your Google Drive is connected to your Avdok account."
  ///
  /// Must ALSO have its own entry in Supabase -> Authentication -> URL
  /// Configuration -> Redirect URLs; the authsucess entry does not cover it.
  static const String desktopDriveRedirectUrl =
      'https://app.avdok.com/drive_connected';

  /// On Web, come back to whatever origin the app is currently served from.
  ///
  /// Returning null here would make Supabase fall back to the dashboard's
  /// **Site URL** (https://app.avdok.com/), so signing in from a local dev
  /// server would complete the OAuth round trip and then land on production — a
  /// different origin, with its own localStorage, so the session would be
  /// invisible to the tab you were testing in.
  ///
  /// The trailing slash is deliberate. Supabase matches Redirect URLs as globs
  /// in which `/` is a separator, so a bare `https://app.avdok.com` does NOT
  /// match an allow-list entry of `https://app.avdok.com/` or
  /// `https://app.avdok.com/**` — the literal `/` in the pattern has nothing to
  /// match against. Emitting the slash matches both forms.
  ///
  /// Every origin used here must be in the Supabase Redirect URLs allow list.
  static String? get webRedirectUrl => kIsWeb ? '${Uri.base.origin}/' : null;

  /// True once the placeholders above have been replaced with real IDs.
  static bool get isConfigured =>
      !webClientId.startsWith('TODO') && !iosClientId.startsWith('TODO');
}
