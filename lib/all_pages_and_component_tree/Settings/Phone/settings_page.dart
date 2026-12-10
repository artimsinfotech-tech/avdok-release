import 'package:avdok/all_pages_and_component_tree/Encryption/e2ee_account_sections.dart';
import 'package:avdok/Global/widgets/app_back_button.dart';
import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'package:avdok/Global/Components/confirmation_dialog.dart';
import 'package:avdok/Global/Components/adaptive_profile_avatar.dart';
import 'package:avdok/Global/navigation/slide_page_route.dart';
import 'package:avdok/all_pages_and_component_tree/Onboarding/Common/onboarding_page.dart';
import 'package:avdok/services/auth_services.dart';
import 'package:avdok/Global/toast/toast_service.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../services/globals.dart';
import 'package:avdok/services/biometric_service.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import '../../../../main.dart';
import '../../../services/notification_settings_service.dart';
import 'subscription_phone.dart';
import '../Common/logs_section.dart';
import 'view_or_edit.dart';
import 'support_ticket_page.dart';
import '../Common/admin_change_email.dart';
import '../Common/account_deletion.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, this.focusApprovals = false});

  /// Opened from an approval notification: scroll to MEMBER APPROVALS.
  final bool focusApprovals;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool _isLoggingOut = false;
  late final Future<PackageInfo> _packageInfoFuture;

  // ── Notification preferences ───────────────────────────────────────────────
  bool _notifLoading = true;
  bool _updatingMaster = false;
  bool _appNotifEnabled = NotificationSettingsService.defaultAppNotifications;
  bool _inAppNotifEnabled =
      NotificationSettingsService.defaultInAppNotifications;

  @override
  void initState() {
    super.initState();
    _packageInfoFuture = PackageInfo.fromPlatform();
    _loadNotificationSettings();
  }

  @override
  void dispose() {
    super.dispose();
  }

  Future<void> _loadNotificationSettings() async {
    final app = await NotificationSettingsService.getAppNotificationsEnabled();
    final inApp =
        await NotificationSettingsService.getInAppNotificationsEnabled();

    if (!mounted) return;
    setState(() {
      _appNotifEnabled = app;
      _inAppNotifEnabled = app && inApp;
      _notifLoading = false;
    });
  }

  Future<void> _setAppNotifEnabled(bool value) async {
    if (_updatingMaster) return;

    // ── Turning off: mute everything downstream too ──
    if (!value) {
      final previousInApp = _inAppNotifEnabled;
      setState(() {
        _updatingMaster = true;
        _appNotifEnabled = false;
        _inAppNotifEnabled = false;
      });
      await Future.wait([
        NotificationSettingsService.setAppNotificationsEnabled(false),
        NotificationSettingsService.suspendDependentNotifications(
          inAppEnabled: previousInApp,
        ),
      ]);
      if (mounted) setState(() => _updatingMaster = false);
      return;
    }

    // ── Turning on: make sure the OS actually allows notifications ──
    setState(() => _updatingMaster = true);
    final systemEnabled =
        await NotificationSettingsService.areSystemNotificationsEnabled();

    if (systemEnabled != true &&
        NotificationSettingsService.usesRuntimePermission) {
      final result =
          await NotificationSettingsService.requestSystemNotificationPermission();

      if (result != NotificationPermissionResult.granted) {
        await NotificationSettingsService.setAppNotificationsEnabled(false);
        if (!mounted) return;
        setState(() {
          _appNotifEnabled = false;
          _updatingMaster = false;
        });

        // The OS refuses to prompt again once permission was denied, so the
        // only way back is the app's settings page. Offer to open it.
        if (result == NotificationPermissionResult.blocked && mounted) {
          await ConfirmationDialog.show(
            context: context,
            title: 'Notifications Blocked',
            message:
                'Avdok is not allowed to send notifications. Turn them on for '
                'Avdok in your device settings to receive alerts.',
            confirmText: 'Open Settings',
            icon: Icons.notifications_off_rounded,
            onConfirm: NotificationSettingsService.openAppNotificationSettings,
          );
        }
        return;
      }
    }

    await NotificationSettingsService.setAppNotificationsEnabled(true);
    final snapshot =
        await NotificationSettingsService.restoreDependentNotifications();
    if (!mounted) return;
    setState(() {
      _appNotifEnabled = true;
      _inAppNotifEnabled = snapshot.inAppEnabled;
      _updatingMaster = false;
    });
  }

  void _setInAppNotifEnabled(bool value) {
    setState(() => _inAppNotifEnabled = value);
    NotificationSettingsService.setInAppNotificationsEnabled(value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final user = Globals.userDetails;

    return PhoneScaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        leading: const AppBackButton(),
        backgroundColor: colorScheme.surface,
        elevation: 0,
        title: Align(
          alignment: Alignment.centerRight,
          child: Text(
            'Settings',
            style: textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurface,
            ),
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        // Build the whole page at once when it must scroll to a section.
        scrollCacheExtent: widget.focusApprovals
            ? const ScrollCacheExtent.pixels(100000)
            : null,
        children: [
          // PROFILE & FIRM CARDS
          if (user?.admin == true || user?.adminAdvocate == true) ...[
            _buildSectionHeader(context, 'PROFILE'),
            _buildSettingsGroup(
              context,
              children: [
                ValueListenableBuilder(
                  valueListenable: Globals.userDetailsListenable,
                  builder: (context, liveUser, _) =>
                      _buildProfileCard(context, liveUser ?? user),
                ),
                _buildDivider(context),
                _buildSettingsItem(
                  context,
                  icon: Icons.card_membership_rounded,
                  title: 'Subscription',
                  subtitle: 'Manage your plan and billing',
                  onTap: () {
                    Navigator.push(
                      context,
                      SlidePageRoute(
                        builder: (context) => const SubscriptionPhonePage(),
                      ),
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 24),
          ],

          // LOGS (admins)
          if (user?.admin == true || user?.adminAdvocate == true) ...[
            _buildSectionHeader(context, 'ACTIVITY'),
            _buildSettingsGroup(
              context,
              children: [
                _buildSettingsItem(
                  context,
                  icon: Icons.history_rounded,
                  title: 'Logs',
                  subtitle: 'See everything done in your firm, live',
                  onTap: () {
                    Navigator.push(
                      context,
                      SlidePageRoute(builder: (context) => const LogsPage()),
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 24),
          ],

          // NOTIFICATIONS
          _buildSectionHeader(context, 'NOTIFICATIONS'),
          _buildSettingsGroup(
            context,
            children: [_buildNotificationItems(context)],
          ),
          const SizedBox(height: 24),

          // APPEARANCE
          _buildSectionHeader(context, 'APPEARANCE'),
          _buildSettingsGroup(
            context,
            children: [_buildThemeSelectionItem(context)],
          ),
          const SizedBox(height: 24),

          // ACCOUNT - deleting the account and changing the email are
          // admin-only.
          _buildSectionHeader(context, 'ACCOUNT'),
          _buildSettingsGroup(
            context,
            children: [
              if (user?.admin == true || user?.adminAdvocate == true) ...[
                _buildSettingsItem(
                  context,
                  icon: Icons.email_outlined,
                  title: 'Change Email',
                  subtitle: 'Update your account email address',
                  onTap: () => AdminChangeEmailDialog.show(
                    context: context,
                    userId: user?.userId ?? '',
                    employeeName: user?.name ?? 'User',
                    currentEmail: user?.email ?? '',
                    onEmailUpdated: () {
                      // Refresh — realtime will handle the rest.
                    },
                  ),
                ),
                _buildDivider(context),
              ],
              _buildSettingsItem(
                context,
                icon: Icons.password_rounded,
                title: 'Change Password',
                subtitle:
                    'Your sign-in password, which also protects your keys',
                onTap: () => E2eeAccountActions.changePassword(context),
              ),
              // Admins only (owner decision 2026-12-10: not shown to members).
              if (user?.admin == true || user?.adminAdvocate == true) ...[
                _buildDivider(context),
                _buildSettingsItem(
                  context,
                  icon: Icons.delete_outline_rounded,
                  title: 'Delete Account',
                  subtitle: AccountDeletion.subtitle,
                  onTap: () => AccountDeletion.start(context),
                ),
              ],
            ],
          ),
          const SizedBox(height: 24),

          // ACCOUNT RECOVERY (admins) and MEMBER APPROVALS (admins, and
          // members with the Login Approval permission).
          E2eeAccountSections(
            divider: _buildDivider,
            focusApprovals: widget.focusApprovals,
          ),
          const SizedBox(height: 24),

          // SECURITY
          _buildSectionHeader(context, 'SECURITY'),
          _buildSettingsGroup(
            context,
            children: [
              ValueListenableBuilder<bool>(
                valueListenable: BiometricService.isBiometricEnabled,
                builder: (context, isEnabled, child) {
                  return _buildToggleItem(
                    context,
                    icon: Icons.fingerprint_rounded,
                    title: 'Biometric Lock',
                    subtitle: 'Secure app with FaceID/TouchID',
                    value: isEnabled,
                    onChanged: (value) async {
                      final canAuth = await BiometricService.canAuthenticate();
                      if (!canAuth) {
                        ToastService.show(
                          'Biometric authentication is not supported or enrolled on this device.',
                          type: ToastType.error,
                        );
                        return;
                      }

                      final authenticated = await BiometricService.authenticate(
                        localizedReason: value
                            ? 'Authenticate to enable biometric lock'
                            : 'Authenticate to disable biometric lock',
                      );

                      if (authenticated) {
                        await BiometricService.setBiometricEnabled(value);
                      }
                    },
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 24),

          // SUPPORT (admin only)
          if (user?.admin == true || user?.adminAdvocate == true) ...[
            _buildSectionHeader(context, 'SUPPORT'),
            _buildSettingsGroup(
              context,
              children: [
                _buildSettingsItem(
                  context,
                  icon: Icons.support_agent_outlined,
                  title: 'Support Tickets',
                  subtitle: 'Submit and track support tickets',
                  onTap: () {
                    Navigator.push(
                      context,
                      SlidePageRoute(
                        builder: (context) => const SupportTicketPage(),
                      ),
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 24),
          ],

          // APP INFO
          _buildSectionHeader(context, 'APP INFO'),
          _buildSettingsGroup(
            context,
            children: [
              _buildSettingsItem(
                context,
                icon: Icons.privacy_tip_outlined,
                title: 'Privacy Policy',
                subtitle: 'Read our privacy policy',
                onTap: () => _openUrl('https://avdok.com/privacy-policy'),
              ),
              _buildDivider(context),
              _buildSettingsItem(
                context,
                icon: Icons.description_outlined,
                title: 'Terms of Service',
                subtitle: 'Read our terms and conditions',
                onTap: () => _openUrl('https://avdok.com/terms-and-conditions'),
              ),
              _buildDivider(context),
              _buildSettingsItem(
                context,
                icon: Icons.replay_rounded,
                title: 'Refund Policy',
                subtitle: 'Read our refund and cancellation policy',
                onTap: () => _openUrl('https://avdok.com/refund-policy'),
              ),
            ],
          ),
          const SizedBox(height: 32),

          // SIGN OUT BUTTON
          InkWell(
            onTap: () {
              ConfirmationDialog.show(
                context: context,
                title: 'Sign Out',
                message: 'Are you sure you want to sign out from the app?',
                confirmText: 'Sign Out',
                isDestructive: true,
                icon: Icons.logout_rounded,
                onConfirm: () async {
                  setState(() => _isLoggingOut = true);
                  final navigator = Navigator.of(context);
                  try {
                    await AuthService.signOut();
                    Globals.userDetails = null;
                    Globals.firmDetails = null;
                    if (context.mounted) {
                      navigator.pushAndRemoveUntil(
                        MaterialPageRoute(
                          builder: (_) => const OnboardingPage(),
                        ),
                        (route) => false,
                      );
                    }
                  } catch (e) {
                    if (context.mounted) {
                      setState(() => _isLoggingOut = false);
                      ToastService.show(
                        'Failed to sign out. Please try again.',
                        type: ToastType.error,
                      );
                    }
                  }
                },
              );
            },
            mouseCursor: SystemMouseCursors.click,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 16),
              decoration: BoxDecoration(
                color: colorScheme.error.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: colorScheme.error, width: 1),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: _isLoggingOut
                    ? [
                        SizedBox(
                          height: 20,
                          width: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              colorScheme.error,
                            ),
                          ),
                        ),
                      ]
                    : [
                        Icon(
                          Icons.logout_rounded,
                          color: colorScheme.error,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Sign Out',
                          style: textTheme.titleMedium?.copyWith(
                            color: colorScheme.error,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
              ),
            ),
          ),
          const SizedBox(height: 48),

          // Footer
          FutureBuilder<PackageInfo>(
            future: _packageInfoFuture,
            builder: (context, snapshot) {
              final version = snapshot.data?.version ?? '';
              return Text(
                'Avdok v$version',
                textAlign: TextAlign.center,
                style: textTheme.labelSmall?.copyWith(
                  color: colorScheme.onSurface.withValues(alpha: 0.4),
                ),
              );
            },
          ),
          const SizedBox(height: 4),
          Text(
            'End-to-end encrypted with AES-256',
            textAlign: TextAlign.center,
            style: textTheme.labelSmall?.copyWith(
              color: colorScheme.onSurface.withValues(alpha: 0.4),
            ),
          ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  Widget _buildProfileCard(BuildContext context, dynamic user) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return InkWell(
      onTap: () {
        Navigator.push(
          context,
          SlidePageRoute(
            builder: (context) =>
                const ViewOrEditPage(type: ViewOrEditType.profile),
          ),
        );
      },
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            AdaptiveProfileAvatar(
              imageUrl: user?.userImage,
              name: user?.name ?? 'User',
              radius: 20,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Profile',
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'View or edit your profile details',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              color: colorScheme.onSurface.withValues(alpha: 0.4),
              size: 20,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionHeader(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12, left: 4),
      child: Text(
        title,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          fontWeight: FontWeight.bold,
          letterSpacing: 1.2,
          color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6),
        ),
      ),
    );
  }

  Widget _buildSettingsGroup(
    BuildContext context, {
    required List<Widget> children,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: colorScheme.outline.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: colorScheme.outline.withValues(alpha: 1),
          width: 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }

  Widget _buildSettingsItem(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    VoidCallback? onTap,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap ?? () {},
        mouseCursor: SystemMouseCursors.click,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: Icon(icon, size: 20, color: colorScheme.onSurface),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.6),
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                color: colorScheme.onSurface.withValues(alpha: 0.4),
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildToggleItem(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool>? onChanged,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Material(
      color: Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(10),
              ),
              alignment: Alignment.center,
              child: Icon(icon, size: 20, color: colorScheme.onSurface),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                ],
              ),
            ),
            CupertinoSwitch(
              value: value,
              onChanged: onChanged,
              activeTrackColor: colorScheme.tertiary,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildThemeSelectionItem(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeNotifier,
      builder: (context, currentMode, _) {
        return Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      Icons.palette_rounded,
                      size: 20,
                      color: colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'App Appearance',
                          style: textTheme.bodyLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Choose your preferred theme mode',
                          style: textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurface.withValues(alpha: 0.6),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Container(
                decoration: BoxDecoration(
                  color: colorScheme.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: colorScheme.outline.withValues(alpha: 0.5),
                  ),
                ),
                child: Row(
                  children: [
                    _buildThemeOption(
                      context,
                      mode: ThemeMode.light,
                      label: 'Light',
                      icon: Icons.light_mode_rounded,
                      isSelected: currentMode == ThemeMode.light,
                    ),
                    _buildThemeOption(
                      context,
                      mode: ThemeMode.dark,
                      label: 'Dark',
                      icon: Icons.dark_mode_rounded,
                      isSelected: currentMode == ThemeMode.dark,
                    ),
                    _buildThemeOption(
                      context,
                      mode: ThemeMode.system,
                      label: 'System',
                      icon: Icons.settings_brightness_rounded,
                      isSelected: currentMode == ThemeMode.system,
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildThemeOption(
    BuildContext context, {
    required ThemeMode mode,
    required String label,
    required IconData icon,
    required bool isSelected,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Expanded(
      child: InkWell(
        onTap: () => themeNotifier.setThemeMode(mode),
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(11),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: isSelected ? colorScheme.tertiary : Colors.transparent,
            borderRadius: BorderRadius.circular(11),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 20,
                color: isSelected
                    ? colorScheme.onTertiary
                    : colorScheme.onSurface,
              ),
              const SizedBox(height: 4),
              Text(
                label,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                  color: isSelected
                      ? colorScheme.onTertiary
                      : colorScheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDivider(BuildContext context) {
    return Divider(
      height: 1,
      thickness: 1,
      indent: 72,
      color: Theme.of(context).colorScheme.outline.withValues(alpha: 1),
    );
  }

  /// Notification cards: master toggle and in-app delivery toggle.
  /// The in-app toggle is dimmed and inert while the master is off.
  Widget _buildNotificationItems(BuildContext context) {
    if (_notifLoading) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }

    return Column(
      children: [
        _buildToggleItem(
          context,
          icon: Icons.notifications_active_rounded,
          title: 'App Notifications',
          subtitle: NotificationSettingsService.usesRuntimePermission
              ? 'Allow Avdok to send you notifications'
              : 'Enable or disable all notifications',
          value: _appNotifEnabled,
          onChanged: _updatingMaster ? null : _setAppNotifEnabled,
        ),
        _buildDivider(context),
        IgnorePointer(
          ignoring: !_appNotifEnabled,
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 180),
            opacity: _appNotifEnabled ? 1 : 0.45,
            child: Column(
              children: [
                _buildToggleItem(
                  context,
                  icon: Icons.open_in_new_rounded,
                  title: 'Show While App Is Open',
                  subtitle: 'Display in-app banner notifications',
                  value: _inAppNotifEnabled,
                  onChanged: _setInAppNotifEnabled,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _openUrl(String url) async {
    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }
}
