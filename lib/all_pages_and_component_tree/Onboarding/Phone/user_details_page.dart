import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:avdok/all_pages_and_component_tree/Onboarding/Web/user_details_comp_common_child.dart';
import '../../../Global/Components/confirmation_dialog.dart';
import '../../../services/auth_services.dart';
import '../../../services/globals.dart';
import '../Common/delete_onboarding_account.dart';
import '../Common/onboarding_page.dart';

class UserDetailsPage extends StatelessWidget {
  const UserDetailsPage({super.key});

  Future<void> _confirmSignOut(BuildContext context) async {
    await ConfirmationDialog.show(
      context: context,
      title: 'Sign Out',
      message: 'Are you sure you want to sign out?',
      confirmText: 'Sign out',
      loadingText: 'Signing out...',
      cancelText: 'Cancel',
      isDestructive: true,
      fromLogout: true,
      icon: CupertinoIcons.square_arrow_right,
      onConfirm: () async {
        final navigator = Navigator.of(context);
        await AuthService.signOut();
        Globals.userDetails = null;
        Globals.firmDetails = null;
        navigator.pushAndRemoveUntil(
          PageRouteBuilder(
            pageBuilder: (_, _, _) => const OnboardingPage(),
            transitionDuration: Duration.zero,
            reverseTransitionDuration: Duration.zero,
          ),
          (route) => false,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return PopScope(
      canPop: false,
      child: PhoneScaffold(
        backgroundColor: theme.scaffoldBackgroundColor,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          automaticallyImplyLeading: false,
          leading: IconButton(
            onPressed: () => _confirmSignOut(context),
            icon: Icon(
              CupertinoIcons.square_arrow_left,
              color: theme.colorScheme.error,
            ),
          ),
          actions: [
            if (DeleteOnboardingAccount.isAvailable)
              TextButton.icon(
                onPressed: () => DeleteOnboardingAccount.confirm(context),
                icon: const Icon(CupertinoIcons.delete, size: 16),
                label: const Text('Delete account'),
                style: TextButton.styleFrom(
                  foregroundColor: theme.colorScheme.error,
                ),
              ),
            const SizedBox(width: 8),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(
                horizontal: 24.0,
                vertical: 32.0,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 450),
                child: const Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [UserDetailsCompCommonChild()],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
