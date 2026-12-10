import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import '../../../Global/Components/confirmation_dialog.dart';
import '../../../Global/toast/toast_service.dart';
import '../../../services/auth_services.dart';
import '../../../services/globals.dart';
import '../../Onboarding/Common/onboarding_page.dart';
import 'delete_confirmation.dart';

/// Entry point for Settings -> Delete Account, for every signed-in user.
///
/// * The firm OWNER deletes the whole firm: the existing confirmation, then
///   the OTP-verified [DeleteConfirmationDialog] (`delete_firm_all`).
/// * Anyone else in the firm (employee, or admin who is not the owner) deletes
///   only their own account via the `delete_member_account` edge function: the
///   login and personal data go, the firm keeps its work records under
///   "Deleted user".
///
/// Both stores require that every user can delete their account in the app.
class AccountDeletion {
  /// Android / iOS: the App Store and Google Play require that every user
  /// can delete their own account inside the app, so members get "Delete
  /// Account" there. Elsewhere it is shown to admins only (owner, 2026-12-09).
  static bool get requiredOnThisPlatform =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  static bool get isFirmOwner {
    final user = Globals.userDetails;
    final userId = user?.userId;
    final ownerId = Globals.firmDetails?.ownerId;
    // Firm record not loaded yet: keep the previous behaviour (admins get the
    // firm-deletion flow; the server still refuses anyone who is not the owner).
    if (ownerId == null) {
      return user?.admin == true || user?.adminAdvocate == true;
    }
    return userId != null && userId.isNotEmpty && userId == ownerId;
  }

  static Future<void> start(BuildContext context) {
    return isFirmOwner
        ? _startFirmDeletion(context)
        : _startMemberDeletion(context);
  }

  static String get subtitle => isFirmOwner
      ? 'Delete account, data & subscription (no refund)'
      : 'Permanently delete your account and personal data';

  static Future<void> _startFirmDeletion(BuildContext context) {
    return ConfirmationDialog.show(
      context: context,
      title: 'Delete Account',
      message:
          'This permanently deletes your firm, every employee '
          'account, all cases, invoices, and uploaded files. '
          'Your subscription ends immediately — no refund will '
          'be issued. This action cannot be undone.',
      confirmText: 'Continue',
      isDestructive: true,
      icon: Icons.delete_forever_rounded,
      onConfirm: () => DeleteConfirmationDialog.show(context: context),
    );
  }

  static Future<void> _startMemberDeletion(BuildContext context) async {
    if (!Globals.checkInternetWithToast()) return;

    // Captured up front: the dialog's own context is gone once we navigate.
    final navigator = Navigator.of(context, rootNavigator: true);

    await ConfirmationDialog.show(
      context: context,
      title: 'Delete your account',
      message:
          'This permanently deletes your login and personal details — '
          'profile, photo, ID documents and bank details — and signs you '
          'out. Your firm keeps its work records (cases, tasks, attendance) '
          'under the name "Deleted user". This cannot be undone.',
      confirmText: 'Delete account',
      loadingText: 'Deleting your account...',
      cancelText: 'Cancel',
      isDestructive: true,
      fromLogout: true, // keeps the dialog open and shows the loader
      icon: Icons.delete_forever_rounded,
      barrierDismissible: false,
      onConfirm: () async {
        try {
          await AuthService.deleteMemberAccount();
        } catch (e) {
          // Rethrow so the dialog drops its loader and lets the user retry.
          ToastService.show(
            e is String ? e : 'Failed to delete account. Please try again.',
            type: ToastType.error,
          );
          rethrow;
        }

        navigator.pushAndRemoveUntil(
          PageRouteBuilder(
            pageBuilder: (_, _, _) => const OnboardingPage(),
            transitionDuration: Duration.zero,
            reverseTransitionDuration: Duration.zero,
          ),
          (route) => false,
        );

        ToastService.show(
          'Your account has been deleted',
          type: ToastType.success,
        );
      },
    );
  }
}
