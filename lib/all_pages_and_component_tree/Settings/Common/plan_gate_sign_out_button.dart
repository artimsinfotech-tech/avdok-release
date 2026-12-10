import 'package:material_ui/material_ui.dart';

import 'package:avdok/Global/Components/confirmation_dialog.dart';
import 'package:avdok/Global/toast/toast_service.dart';
import 'package:avdok/all_pages_and_component_tree/Onboarding/Common/onboarding_page.dart';
import 'package:avdok/services/auth_services.dart';
import 'package:avdok/services/globals.dart';

/// Opaque backdrop for the plan dialogs that block the app (expired plan /
/// ended trial, trial plan picker): nothing of the app shows behind them.
/// Fully opaque, a shade off the surface so the dialog card stands out.
Color planGateBarrierColor(BuildContext context) {
  final theme = Theme.of(context);
  final isDark = theme.brightness == Brightness.dark;
  return Color.alphaBlend(
    Colors.black.withValues(alpha: isDark ? 0.45 : 0.07),
    theme.colorScheme.surface,
  );
}

/// "Sign Out" under the plan-gate dialogs, so a user who doesn't want to
/// subscribe (or is in the wrong account) can leave instead of being stuck.
/// Same sign-out sequence as Settings.
class PlanGateSignOutButton extends StatefulWidget {
  const PlanGateSignOutButton({super.key});

  @override
  State<PlanGateSignOutButton> createState() => _PlanGateSignOutButtonState();
}

class _PlanGateSignOutButtonState extends State<PlanGateSignOutButton> {
  bool _busy = false;

  void _confirm() {
    ConfirmationDialog.show(
      context: context,
      title: 'Sign Out',
      message: 'Are you sure you want to sign out from the app?',
      confirmText: 'Sign Out',
      isDestructive: true,
      icon: Icons.logout_rounded,
      onConfirm: _signOut,
    );
  }

  Future<void> _signOut() async {
    if (_busy) return;
    if (mounted) setState(() => _busy = true);
    try {
      await AuthService.signOut();
      Globals.afterlogin.value = false;
      Globals.userDetails = null;
      Globals.firmDetails = null;
      Globals.subscriptionDetails = null;
      // Removes this dialog too, along with every page under it.
      ToastService.navigatorKey.currentState?.pushAndRemoveUntil(
        PageRouteBuilder<void>(
          pageBuilder: (_, _, _) => const OnboardingPage(),
          transitionDuration: Duration.zero,
          reverseTransitionDuration: Duration.zero,
        ),
        (_) => false,
      );
    } catch (_) {
      if (mounted) setState(() => _busy = false);
      ToastService.show(
        'Failed to sign out. Please try again.',
        type: ToastType.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: double.infinity,
      height: 44,
      child: TextButton.icon(
        onPressed: _busy ? null : _confirm,
        icon: _busy
            ? SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: colorScheme.error,
                ),
              )
            : const Icon(Icons.logout_rounded, size: 18),
        label: const Text('Sign Out'),
        style: TextButton.styleFrom(
          foregroundColor: colorScheme.error,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: Theme.of(
            context,
          ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}
