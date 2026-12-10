import 'package:material_ui/material_ui.dart';

import '../../../Global/Components/confirmation_dialog.dart';
import '../../../Global/toast/toast_service.dart';
import '../../../services/auth_services.dart';
import '../../../services/globals.dart';
import 'onboarding_page.dart';

/// "Delete account" for a user who is still filling in the first-login forms
/// (user details / firm details).
///
/// Shows a destructive confirmation; on confirm the dialog stays up with a
/// "Deleting…" loader while [AuthService.deleteMyAccount] runs, then the app
/// jumps to the login page with a zero-duration route.
///
/// Live firms are NOT deleted from here — that stays behind the OTP flow in
/// Settings. The server refuses anyone whose firm already exists.
class DeleteOnboardingAccount {
  /// Only offered to a user with no firm attached. An invited employee also
  /// sees the user-details form, but belongs to someone else's firm and must
  /// not be able to delete themselves from here (the server enforces this too).
  static bool get isAvailable {
    final firmId = Globals.userDetails?.firmId;
    return firmId == null || firmId.isEmpty;
  }

  static Future<void> confirm(BuildContext context) async {
    if (!Globals.checkInternetWithToast()) return;

    // Captured up front: the dialog's own context is gone once we navigate.
    final navigator = Navigator.of(context, rootNavigator: true);

    await ConfirmationDialog.show(
      context: context,
      title: 'Delete account permanently',
      message:
          'This permanently deletes your account and everything you have '
          'entered so far. You can sign up again later, but this cannot be '
          'undone.',
      confirmText: 'Delete account',
      loadingText: 'Deleting your account...',
      cancelText: 'Cancel',
      isDestructive: true,
      fromLogout: true, // keeps the dialog open and shows the loader
      icon: Icons.delete_forever_rounded,
      barrierDismissible: false,
      onConfirm: () async {
        try {
          await AuthService.deleteMyAccount();
        } catch (e) {
          // Rethrow so the dialog drops its loader and lets the user retry.
          ToastService.show(
            e is String ? e : 'Failed to delete account. Please try again.',
            type: ToastType.error,
          );
          rethrow;
        }

        // Replaces every route with no animation, which also dismisses this
        // dialog and the onboarding form.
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
