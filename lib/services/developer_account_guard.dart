import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../Global/Components/confirmation_dialog.dart';
import '../Global/toast/toast_service.dart';
import 'auth_services.dart';

/// Keeps Avdok developer accounts out of the app.
///
/// The developer / super-admin account is for the Artim's Infotech Workspace
/// only. If its e-mail address signs in to Avdok by any method (Google, Apple
/// or the e-mail code), the session is signed out again and a dialog explains
/// why. The check is the `is_developer_login()` database function, which
/// matches by user id and by e-mail address.
class DeveloperAccountGuard {
  DeveloperAccountGuard._();

  static const String title = 'Developer account';
  static const String message =
      'This email has been registered with Avdok as a developer admin, so you '
      'cannot log in to Avdok with this email.';

  static bool _dialogOpen = false;

  /// Whether the signed-in account is a developer account. A failed check
  /// (offline, function missing) counts as "no", so a network problem can
  /// never lock a normal user out.
  static Future<bool> isDeveloperAccount() async {
    try {
      final result = await Supabase.instance.client
          .rpc('is_developer_login')
          .timeout(const Duration(seconds: 10));
      return result == true;
    } catch (e) {
      debugPrint('DeveloperAccountGuard: check failed: $e');
      return false;
    }
  }

  /// Call right after a session appears. If it belongs to a developer account
  /// the session is ended, the dialog is shown, and this returns true: the
  /// caller must then stop and not load the account into the app.
  static Future<bool> rejectIfDeveloper() async {
    if (!await isDeveloperAccount()) return false;
    try {
      await AuthService.signOut();
    } catch (e) {
      debugPrint('DeveloperAccountGuard: sign out failed: $e');
      try {
        await Supabase.instance.client.auth.signOut(scope: SignOutScope.local);
      } catch (_) {}
    }
    _showDialogWhenReady();
    return true;
  }

  /// At a cold start (web Google redirect) the navigator does not exist yet,
  /// so wait for it.
  static void _showDialogWhenReady([int attempt = 0]) {
    if (_dialogOpen) return;
    final context = ToastService.navigatorKey.currentContext;
    if (context == null) {
      if (attempt < 40) {
        Future<void>.delayed(
          const Duration(milliseconds: 250),
          () => _showDialogWhenReady(attempt + 1),
        );
      }
      return;
    }
    _dialogOpen = true;
    ConfirmationDialog.show(
      context: context,
      title: title,
      message: message,
      icon: Icons.admin_panel_settings_rounded,
      confirmText: 'OK',
      showCancelButton: false,
      barrierDismissible: false,
      onConfirm: () {},
    ).whenComplete(() => _dialogOpen = false);
  }
}
