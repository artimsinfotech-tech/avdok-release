import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../Global/Components/confirmation_dialog.dart';
import '../Global/toast/toast_service.dart';
import 'e2ee/e2ee_login_kdf.dart';

/// A password re-check that did not pass: [message] is shown as is.
class PasswordCheckFailed implements Exception {
  PasswordCheckFailed(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Pausing a member (Employees → employee → User Settings → Pause User)
/// and the admin password re-check it, Resume and Terminate ask for.
///
/// A paused member is signed out of every device, cannot sign in again and
/// sees no firm data until resumed (`pause_member` edge function,
/// 20261209235500_member_pause.sql).
class MemberPause {
  MemberPause._();

  static SupabaseClient get _supa => Supabase.instance.client;

  static const _wrong = 'The password is not correct.';
  static const _locked = 'Too many wrong passwords. Try again in 15 minutes.';

  /// What the app signs in with for [password] (never the password itself,
  /// see [E2eeLoginKdf]).
  static Future<String> _loginSecret(String password) async {
    final email = _supa.auth.currentUser?.email;
    if (email == null) throw PasswordCheckFailed('Please sign in again.');
    return (await E2eeLoginKdf.derive(email, password)).loginSecret;
  }

  /// The login secret for the signed-in user's [password], for server calls
  /// that re-check it. Throws [PasswordCheckFailed] when not signed in.
  static Future<String> loginSecret(String password) => _loginSecret(password);

  /// Checks the signed-in user's [password] on the server. Five wrong tries
  /// lock it for 15 minutes. Throws [PasswordCheckFailed].
  static Future<void> checkPassword(String password) async {
    final secret = await _loginSecret(password);
    final res = await _supa
        .rpc('verify_my_password', params: {'p_login_secret': secret})
        .timeout(const Duration(seconds: 20));
    if (res == 'ok') return;
    throw PasswordCheckFailed(res == 'locked' ? _locked : _wrong);
  }

  /// Pauses ([paused] true) or resumes the member with `users.id`
  /// [memberId], after the server re-checks the admin's [password].
  /// Throws [PasswordCheckFailed] for a wrong password, a [String] for
  /// anything else.
  static Future<void> setPaused({
    required String memberId,
    required bool paused,
    required String password,
  }) async {
    final secret = await _loginSecret(password);
    Object? data;
    try {
      data =
          (await _supa.functions
                  .invoke(
                    'pause_member',
                    body: {
                      'member_id': memberId,
                      'paused': paused,
                      'login_secret': secret,
                    },
                  )
                  .timeout(const Duration(seconds: 30)))
              .data;
    } on FunctionException catch (e) {
      data = e.details;
    }
    if (data is Map && data['success'] == true) return;
    if (data is Map) {
      switch (data['code']) {
        case 'wrong_password':
          throw PasswordCheckFailed(_wrong);
        case 'locked':
          throw PasswordCheckFailed(_locked);
      }
      if (data['error'] != null) throw data['error'].toString();
    }
    throw paused
        ? 'Could not pause this user. Please try again.'
        : 'Could not resume this user. Please try again.';
  }

  /// Whether the member with `users.id` [memberId] is paused (null when it
  /// cannot be read, e.g. offline).
  static Future<bool?> isPaused(String memberId) async {
    try {
      final row = await _supa
          .from('users')
          .select('paused')
          .eq('id', memberId)
          .maybeSingle()
          .timeout(const Duration(seconds: 15));
      return row == null ? null : row['paused'] == true;
    } catch (e) {
      debugPrint('MemberPause.isPaused: $e');
      return null;
    }
  }
}

/// Keeps a paused member out of the app: their sign-in is refused (the
/// server answers `user_banned`), a session that still exists is ended when
/// it loads, and an open app signs out when the pause arrives by realtime.
/// Each time the same dialog explains why.
class PausedAccountGuard {
  PausedAccountGuard._();

  static const String title = 'Access paused';
  static const String message =
      'Your admin has paused your access to Avdok, so you cannot sign in at '
      'the moment. Please contact your admin for more information.';

  /// The sign-in error a paused login gets.
  static bool isPausedError(Object e) =>
      e is AuthException &&
      (e.code == 'user_banned' || e.message.toLowerCase().contains('banned'));

  static bool _dialogOpen = false;

  /// Whether the signed-in user's own row is paused. A failed check counts as
  /// "no" (the server keeps a paused member out of the data anyway).
  static Future<bool> isSignedInUserPaused() async {
    final uid = Supabase.instance.client.auth.currentUser?.id;
    if (uid == null) return false;
    try {
      final rows = await Supabase.instance.client
          .from('users')
          .select('paused')
          .eq('user_id', uid)
          .eq('paused', true)
          .limit(1)
          .timeout(const Duration(seconds: 10));
      return rows.isNotEmpty;
    } catch (e) {
      debugPrint('PausedAccountGuard: check failed: $e');
      return false;
    }
  }

  /// Whether a realtime `users` row says the signed-in user was just paused.
  static bool isOwnPausedRow(Map<String, dynamic> row) =>
      row['paused'] == true &&
      row['user_id'] != null &&
      row['user_id'] == Supabase.instance.client.auth.currentUser?.id;

  /// Shows the explanation (waits for the navigator at a cold start).
  static void showDialogWhenReady([int attempt = 0]) {
    if (_dialogOpen) return;
    final context = ToastService.navigatorKey.currentContext;
    if (context == null) {
      if (attempt < 40) {
        Future<void>.delayed(
          const Duration(milliseconds: 250),
          () => showDialogWhenReady(attempt + 1),
        );
      }
      return;
    }
    _dialogOpen = true;
    ConfirmationDialog.show(
      context: context,
      title: title,
      message: message,
      icon: Icons.pause_circle_outline_rounded,
      confirmText: 'OK',
      showCancelButton: false,
      barrierDismissible: false,
      onConfirm: () {},
    ).whenComplete(() => _dialogOpen = false);
  }
}
