import 'e2ee/e2ee_session.dart';
import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:avdok/database/sync_to_drift_and_subscribe.dart';
import 'package:avdok/models/user_model.dart';
import 'package:avdok/models/firm_model.dart';
import 'package:avdok/services/developer_account_guard.dart';
import 'package:avdok/services/member_pause.dart';
import 'package:avdok/services/globals.dart';
import 'package:avdok/services/google_auth_config.dart';
import 'package:avdok/services/google_drive_service.dart';
import 'package:avdok/services/session_service.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'image_cache/storage_image_cache.dart';

class AuthService {
  static final SupabaseClient _client = Supabase.instance.client;

  /// `GoogleSignIn.initialize()` may only be called once per process.
  static bool _googleInitialized = false;

  /// Android and iOS have the native Google SDK (used for Google Drive only:
  /// Avdok signs in with email and password).
  static bool get usesNativeGoogleSignIn =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  /// Gets the current authenticated user
  static User? get currentUser => _client.auth.currentUser;

  /// Initializes the plugin exactly once per process. Shared with auxiliary
  /// Google integrations (e.g. Google Drive) so they never double-initialize.
  static Future<void> _ensureGoogleInitialized() async {
    if (_googleInitialized) return;
    await GoogleSignIn.instance.initialize(
      // Android resolves its own client ID from google-services.json, so
      // clientId must only be supplied on iOS.
      clientId: Platform.isIOS ? GoogleAuthConfig.iosClientId : null,
      serverClientId: GoogleAuthConfig.webClientId,
    );
    _googleInitialized = true;
  }

  /// Opens the native Google account picker independently of the login flow,
  /// for auxiliary integrations that need their own OAuth grant (e.g. the
  /// Google Drive scope).
  ///
  /// Any previously cached Google account is dropped first so the picker is
  /// always shown — this does NOT sign the user out of Supabase. Returns the
  /// chosen account, or null when dismissed / unavailable on this platform.
  static Future<GoogleSignInAccount?> pickGoogleAccount() async {
    if (!usesNativeGoogleSignIn || !GoogleAuthConfig.isConfigured) return null;
    await _ensureGoogleInitialized();
    // Always drop any cached account so the picker is shown again. Safe to
    // call even when no account is cached.
    try {
      await GoogleSignIn.instance.signOut();
    } catch (e) {
      debugPrint('Dropping cached Google account failed: $e');
    }
    try {
      return await GoogleSignIn.instance.authenticate();
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) return null;
      rethrow;
    }
  }

  /// Loads the signed-in user's profile (creating it on first sign-in) and the
  /// firm it belongs to into [Globals]. Returns null when there is no session.
  ///
  /// Shared by the sign-in screen and the cold-start bootstrap in `main()`
  /// so the two paths cannot drift apart.
  static Future<UserModel?> loadSessionIntoGlobals() async {
    final authUser = currentUser;
    if (authUser == null) return null;

    // A developer account may not use the app: this signs it out, shows the
    // explanation dialog, and every caller treats the null as "no session".
    if (await DeveloperAccountGuard.rejectIfDeveloper()) return null;

    // A member an admin paused: same, with the "access paused" dialog. (Their
    // sign-in is refused; this catches a session from before the pause.)
    if (await PausedAccountGuard.isSignedInUserPaused()) {
      try {
        await signOut();
      } catch (e) {
        debugPrint('Sign out of a paused account failed: $e');
        try {
          await _client.auth.signOut(scope: SignOutScope.local);
        } catch (_) {}
      }
      PausedAccountGuard.showDialogWhenReady();
      return null;
    }

    UserModel? profile = await getUserProfile(authUser.id);
    profile ??= await createUserProfile(
      userId: authUser.id,
      email: authUser.email ?? '',
    );
    Globals.userDetails = profile;

    // The local database is kept across sign-ins of the same user and firm;
    // anyone else's data is wiped here, before any screen can show it.
    await SyncToDriftAndSubscribe.prepareLocalDataFor(
      authUser.id,
      profile.firmId,
    );

    // Name this device in the Settings → Active sessions list. Not awaited.
    unawaited(SessionService.registerCurrentDevice());

    final firmId = profile.firmId;
    if (profile.firmCreated && firmId != null && firmId.isNotEmpty) {
      // A missing firm row must not block sign-in — the sync pass refreshes
      // firm details again anyway.
      try {
        final firmData = await _client
            .from('firms')
            .select()
            .eq('id', firmId)
            .maybeSingle();
        if (firmData != null) {
          Globals.firmDetails = FirmModel.fromJson(firmData);
          Globals.firmConfirmedByServer.value = true;
        }
      } catch (e) {
        debugPrint('loadSessionIntoGlobals: firm fetch failed: $e');
      }
    }

    return profile;
  }

  /// Fetches the user profile from the 'users' table
  static Future<UserModel?> getUserProfile(String userId) async {
    final data = await _client
        .from('users')
        .select()
        .eq('user_id', userId)
        .maybeSingle();

    if (data == null) return null;
    return UserModel.fromJson(data);
  }

  /// Creates a new user profile in the 'users' table
  static Future<UserModel> createUserProfile({
    required String userId,
    required String email,
  }) async {
    final data = await _client
        .from('users')
        .insert({
          'user_id': userId,
          'email': email,
          'user': true,
          'admin': true,
          'admin_advocate': true,
        })
        .select()
        .single();

    return UserModel.fromJson(data);
  }

  /// Signs out the current user
  static Future<void> signOut() async {
    DashboardCache.clear();
    if (usesNativeGoogleSignIn && _googleInitialized) {
      // Clear the cached Google account so the picker shows again next time.
      try {
        await GoogleSignIn.instance.signOut();
      } catch (e) {
        debugPrint('Google sign out failed: $e');
      }
    }
    // Close the realtime subscription while the session is still valid.
    GoogleDriveService.instance.stopRealtime();
    // Cached images of private files must not outlive the session.
    await DefaultCacheManager().emptyCache();
    await StorageImageCache.clear();
    // Unlocked encryption keys must not outlive the session either.
    await E2eeSession.signOut();
    await _client.auth.signOut();
  }

  /// Permanently deletes the signed-in user while they are still onboarding
  /// (before a firm exists). The `delete_my_account` edge function identifies
  /// the caller from the session JWT, removes their files, profile row and
  /// auth record, and refuses anyone who already has a firm.
  ///
  /// On success the local session is cleared. Throws a [String] message that
  /// is safe to show the user if the server rejects or fails.
  static Future<void> deleteMyAccount() =>
      _deleteAccountViaFunction('delete_my_account');

  /// Permanently deletes the signed-in firm MEMBER (an employee, or an admin
  /// who does not own the firm). The `delete_member_account` edge function
  /// removes their login and personal data and anonymises their row, so the
  /// firm keeps its records under "Deleted user". Refuses the firm owner,
  /// whose deletion goes through Settings -> Delete Account.
  ///
  /// Same contract as [deleteMyAccount].
  static Future<void> deleteMemberAccount() =>
      _deleteAccountViaFunction('delete_member_account');

  /// Sign in with Apple grants must be revoked when the account is deleted
  /// (App Store guideline 5.1.1(v)). Call this right before any account
  /// deletion. No-op unless this is the iOS app and the account signed in with
  /// Apple.
  ///
  /// Asks Apple for a fresh authorization code (the Apple sheet appears) and
  /// has the `apple_revoke_token` edge function exchange and revoke it.
  /// Throws a [String] if the user dismisses the Apple sheet, so the deletion
  /// can be abandoned; any other failure is logged and does not block the
  /// deletion.
  static Future<void> revokeAppleAccessIfNeeded() async {
    if (kIsWeb || !Platform.isIOS) return;
    final hasApple =
        _client.auth.currentUser?.identities?.any(
          (identity) => identity.provider == 'apple',
        ) ??
        false;
    if (!hasApple) return;

    final AuthorizationCredentialAppleID credential;
    try {
      credential = await SignInWithApple.getAppleIDCredential(scopes: []);
    } on SignInWithAppleAuthorizationException catch (e) {
      if (e.code == AuthorizationErrorCode.canceled) {
        throw 'Confirm with Apple to finish deleting your account.';
      }
      debugPrint('Apple revoke: authorization failed: $e');
      return;
    } catch (e) {
      debugPrint('Apple revoke: authorization failed: $e');
      return;
    }

    try {
      await _client.functions.invoke(
        'apple_revoke_token',
        body: {'authorization_code': credential.authorizationCode},
      );
    } catch (e) {
      debugPrint('Apple revoke: edge function failed: $e');
    }
  }

  static Future<void> _deleteAccountViaFunction(String functionName) async {
    await revokeAppleAccessIfNeeded();

    try {
      final response = await _client.functions.invoke(functionName);
      final data = response.data;
      if (data is Map && data['success'] == false) {
        throw (data['error'] ?? 'Failed to delete account').toString();
      }
    } on FunctionException catch (e) {
      debugPrint('$functionName failed: ${e.details}');
      final details = e.details;
      throw details is Map && details['error'] != null
          ? details['error'].toString()
          : 'Failed to delete account. Please try again.';
    }

    // The auth user no longer exists server-side, so this session is dead.
    // Signing out a deleted user can fail; fall back to dropping the local
    // session so the app never resumes on a ghost login.
    try {
      await signOut();
    } catch (e) {
      debugPrint('Sign out after deletion failed: $e');
      try {
        await _client.auth.signOut(scope: SignOutScope.local);
      } catch (_) {}
    }
    Globals.userDetails = null;
    Globals.firmDetails = null;
    Globals.subscriptionDetails = null;
  }
}
